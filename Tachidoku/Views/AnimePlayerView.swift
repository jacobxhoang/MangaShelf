//
//  AnimePlayerView.swift
//  Yomu
//
//  An anime episode playing in the app: the streams an Aniyomi extension found,
//  picked by server and quality, played with AVPlayer.
//

import AVFoundation
import Observation
import SwiftUI
import UIKit

// MARK: - Playback

/// The AVPlayer and what it is doing, kept apart from the view so the controls redraw
/// as the stream loads, plays, waits or fails.
@Observable
final class AnimePlayback {
    let player = AVPlayer()

    private(set) var stream: VideoStream?
    var error: String?
    private(set) var isReady = false
    private(set) var isPlaying = false
    private(set) var isWaiting = false
    private(set) var currentTime: Double = 0
    private(set) var duration: Double = 0
    private(set) var didEnd = false

    @ObservationIgnored private var statusObservation: NSKeyValueObservation?
    @ObservationIgnored private var timeControlObservation: NSKeyValueObservation?
    @ObservationIgnored private var timeObserver: Any?
    @ObservationIgnored private var endObserver: NSObjectProtocol?
    @ObservationIgnored private var generation = 0

    init() {
        player.actionAtItemEnd = .pause
        timeObserver = player.addPeriodicTimeObserver(
            forInterval: CMTime(seconds: 0.5, preferredTimescale: 600),
            queue: .main
        ) { [weak self] time in
            guard let self else { return }
            let seconds = time.seconds
            if seconds.isFinite { self.currentTime = max(seconds, 0) }
            if let item = self.player.currentItem {
                let total = item.duration.seconds
                if total.isFinite, total > 0 { self.duration = total }
            }
        }
        timeControlObservation = player.observe(\.timeControlStatus, options: [.new]) { [weak self] player, _ in
            let status = player.timeControlStatus
            DispatchQueue.main.async {
                guard let self else { return }
                self.isPlaying = status == .playing
                self.isWaiting = status == .waitingToPlayAtSpecifiedRate
            }
        }
        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: nil,
            queue: .main
        ) { [weak self] note in
            guard let self, let item = note.object as? AVPlayerItem, item === self.player.currentItem else {
                return
            }
            self.isPlaying = false
            self.didEnd = true
            if self.duration > 0 { self.currentTime = self.duration }
        }
    }

    /// Starts a stream. Its headers go to AVPlayer with the request, as the extension expects.
    func load(_ video: VideoStream) {
        generation += 1
        let token = generation
        statusObservation?.invalidate()
        statusObservation = nil
        error = nil
        isReady = false
        currentTime = 0
        duration = 0
        didEnd = false
        stream = video

        guard let url = URL(string: video.url),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https"
        else {
            error = "This stream has no playable video address."
            return
        }

        var options: [String: Any] = [:]
        if !video.headers.isEmpty {
            options["AVURLAssetHTTPHeaderFieldsKey"] = video.headers
        }
        let asset = AVURLAsset(url: url, options: options)
        let item = AVPlayerItem(asset: asset)
        statusObservation = item.observe(\.status, options: [.initial, .new]) { [weak self] item, _ in
            let status = item.status
            let message = item.error?.localizedDescription
            DispatchQueue.main.async {
                guard let self, self.generation == token else { return }
                switch status {
                case .readyToPlay:
                    self.isReady = true
                    if self.player.timeControlStatus != .playing, self.player.rate == 0 {
                        self.player.play()
                    }
                case .failed:
                    self.error = message ?? "This video could not be played."
                default:
                    break
                }
            }
        }
        player.replaceCurrentItem(with: item)
        player.play()
    }

    /// Stops whatever is playing and clears it, keeping the observers for the next stream.
    func stop() {
        generation += 1
        statusObservation?.invalidate()
        statusObservation = nil
        player.pause()
        player.replaceCurrentItem(with: nil)
        stream = nil
        error = nil
        isReady = false
        isPlaying = false
        isWaiting = false
        currentTime = 0
        duration = 0
        didEnd = false
    }

    /// Lets go of the player's observers when the player screen goes away.
    func shutdown() {
        stop()
        if let timeObserver {
            player.removeTimeObserver(timeObserver)
            self.timeObserver = nil
        }
        timeControlObservation?.invalidate()
        timeControlObservation = nil
        if let endObserver {
            NotificationCenter.default.removeObserver(endObserver)
            self.endObserver = nil
        }
    }

    func togglePlay() {
        guard player.currentItem != nil else { return }
        if player.timeControlStatus == .playing {
            player.pause()
        } else {
            if duration > 0, currentTime >= duration - 0.25 { seek(to: 0) }
            player.play()
        }
    }

    func seek(to seconds: Double) {
        guard player.currentItem != nil else { return }
        var target = max(seconds, 0)
        if duration > 0 { target = min(target, duration) }
        currentTime = target
        player.seek(to: CMTime(seconds: target, preferredTimescale: 600))
    }

    func skip(by seconds: Double) {
        seek(to: currentTime + seconds)
    }
}

// MARK: - The player screen

struct AnimePlayerView: View {
    let manga: Manga
    let episode: Chapter

    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    @State private var playback = AnimePlayback()
    @State private var hosters: [VideoHoster] = []
    @State private var selectedHoster: VideoHoster?
    @State private var selectedStream: VideoStream?
    @State private var isLoading = true
    @State private var loadingHosterID: String?
    @State private var errorMessage: String?
    @State private var didMarkWatched = false
    @State private var controlsVisible = true
    @State private var hideTask: Task<Void, Never>?
    @State private var isScrubbing = false
    @State private var scrubTime: Double = 0
    @State private var currentEpisode: Chapter?
    @State private var playlist: [Chapter] = []
    @State private var selectedSubtitle: VideoTrack?
    @State private var subtitleCues: [SubtitleCue] = []

    private var source: (any MangaSource)? { store.source(id: manga.sourceID) }

    /// The episode playing: the one this screen opened with, or the next one chosen at its end.
    private var activeEpisode: Chapter { currentEpisode ?? episode }

    private var orderedEpisodes: [Chapter] {
        playlist.isEmpty ? [activeEpisode] : playlist
    }

    private var nextEpisode: Chapter? {
        let list = orderedEpisodes
        if let index = list.firstIndex(where: { $0.url == activeEpisode.url }) {
            return index + 1 < list.count ? list[index + 1] : nil
        }
        return list.first(where: { $0.number > activeEpisode.number })
    }

    private var activeSubtitleText: String? {
        let time = playback.currentTime
        return subtitleCues.first(where: { time >= $0.start && time <= $0.end })?.text
    }

    /// An opening, ending or recap the playhead is inside, with the label the skip button shows.
    private struct SkipRange: Equatable {
        let timestamp: VideoTimestamp
        let title: String
    }

    private var activeSkipRange: SkipRange? {
        guard let stream = selectedStream, playback.isReady, playback.error == nil else { return nil }
        let time = playback.currentTime
        for timestamp in stream.timestamps where time >= timestamp.start && time < timestamp.end {
            if let title = Self.skipTitle(for: timestamp.type) {
                return SkipRange(timestamp: timestamp, title: title)
            }
        }
        return nil
    }

    private static func skipTitle(for type: String) -> String? {
        switch type.lowercased() {
        case "opening", "mixedop": return "Skip intro"
        case "ending": return "Skip outro"
        case "recap": return "Skip recap"
        default: return nil
        }
    }

    private func secondsLeft(in range: SkipRange) -> Int {
        max(Int((range.timestamp.end - playback.currentTime).rounded(.up)), 0)
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            if selectedStream != nil {
                PlayerLayerView(player: playback.player)
                    .ignoresSafeArea()
                    .contentShape(Rectangle())
                    .onTapGesture { toggleControls() }
            }

            if let message = playback.error {
                playbackFailure(message)
            } else if isLoading {
                loadingState
            } else if let errorMessage, selectedStream == nil {
                loadFailure(errorMessage)
            }

            if selectedStream != nil, playback.error == nil, (!playback.isReady || playback.isWaiting) {
                ProgressView()
                    .controlSize(.large)
                    .tint(.white)
                    .allowsHitTesting(false)
            }

            if playback.didEnd, playback.error == nil, selectedStream != nil {
                episodeEndedCard
            }

            if let subtitle = activeSubtitleText {
                Text(subtitle)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .padding(.horizontal, 24)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                    .padding(.bottom, controlsVisible ? 190 : 70)
                    .allowsHitTesting(false)
            }

            VStack(spacing: 0) {
                if controlsVisible || selectedStream == nil {
                    topBar
                        .transition(.opacity)
                }
                Spacer(minLength: 0)
                if selectedStream != nil, controlsVisible {
                    transportBar
                        .transition(.opacity)
                }
            }
        }
        .overlay(alignment: .bottomTrailing) {
            if let skip = activeSkipRange {
                skipButton(skip)
                    .padding(.trailing, 16)
                    .padding(.bottom, controlsVisible ? 132 : 28)
                    .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.2), value: controlsVisible)
        .animation(.easeInOut(duration: 0.2), value: activeSkipRange != nil)
        .statusBarHidden(true)
        .preferredColorScheme(.dark)
        .task(id: activeEpisode.id) { await loadHosters() }
        .task { await loadPlaylist() }
        .onAppear(perform: startPlaybackSession)
        .onDisappear(perform: endPlaybackSession)
        .onChange(of: playback.isReady) { _, ready in
            if ready {
                if !didMarkWatched {
                    didMarkWatched = true
                    store.updateProgress(manga: manga, chapter: activeEpisode, page: 0, total: 1)
                    store.recordHistory(manga: manga, chapter: activeEpisode, page: 0, total: 1)
                }
                scheduleHide()
            }
        }
        .onChange(of: playback.didEnd) { _, ended in
            if ended {
                hideTask?.cancel()
                withAnimation { controlsVisible = true }
            }
        }
        .onChange(of: playback.isPlaying) { _, playing in
            if playing {
                scheduleHide()
            } else {
                hideTask?.cancel()
                withAnimation { controlsVisible = true }
            }
        }
        .onChange(of: playback.isWaiting) { _, waiting in
            if waiting {
                hideTask?.cancel()
                withAnimation { controlsVisible = true }
            }
        }
        .alert(
            "Could not load server",
            isPresented: Binding(
                get: { errorMessage != nil && selectedStream != nil },
                set: { newValue in if !newValue { errorMessage = nil } }
            )
        ) {
            Button("OK", role: .cancel) { errorMessage = nil }
        } message: {
            Text(errorMessage ?? "")
        }
    }

    // MARK: - Controls

    private var topBar: some View {
        HStack(alignment: .center, spacing: 12) {
            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.body.weight(.semibold))
                    .frame(width: 40, height: 40)
                    .background(.black.opacity(0.45), in: Circle())
            }
            .foregroundStyle(.white)
            .accessibilityLabel("Close player")

            VStack(alignment: .leading, spacing: 2) {
                Text(activeEpisode.name)
                    .font(.system(size: 15, weight: .semibold, design: .serif))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .shadow(color: .black.opacity(0.7), radius: 3)
                Text(manga.title)
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.8))
                    .lineLimit(1)
                    .shadow(color: .black.opacity(0.7), radius: 3)
            }

            Spacer(minLength: 8)

            if !hosters.isEmpty {
                streamMenu
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .padding(.bottom, 10)
    }

    private var streamMenu: some View {
        Menu {
            Section("Server") {
                ForEach(hosters) { hoster in
                    Button {
                        Task { await choose(hoster) }
                    } label: {
                        if selectedHoster?.id == hoster.id {
                            Label(hoster.name, systemImage: "checkmark")
                        } else {
                            Text(hoster.name)
                        }
                    }
                    .disabled(hoster.videos.isEmpty && (hoster.lazyKey ?? "").isEmpty)
                }
            }

            if let videos = selectedHoster?.videos, !videos.isEmpty {
                Section("Quality") {
                    ForEach(videos) { video in
                        Button {
                            select(video)
                        } label: {
                            if selectedStream?.id == video.id {
                                Label(video.qualityLabel, systemImage: "checkmark")
                            } else {
                                Text(video.qualityLabel)
                            }
                        }
                    }
                }
            }

            if let tracks = selectedStream?.subtitles, !tracks.isEmpty {
                Section("Subtitles") {
                    Button {
                        selectSubtitle(nil)
                    } label: {
                        if selectedSubtitle == nil {
                            Label("Off", systemImage: "checkmark")
                        } else {
                            Text("Off")
                        }
                    }
                    ForEach(Array(tracks.enumerated()), id: \.offset) { _, track in
                        Button {
                            selectSubtitle(track)
                        } label: {
                            let label = subtitleLabel(track)
                            if selectedSubtitle?.url == track.url, selectedSubtitle?.lang == track.lang {
                                Label(label, systemImage: "checkmark")
                            } else {
                                Text(label)
                            }
                        }
                    }
                }
            }
        } label: {
            Group {
                if loadingHosterID != nil {
                    ProgressView()
                        .controlSize(.small)
                        .tint(.white)
                } else {
                    Image(systemName: "slider.horizontal.3")
                        .font(.body.weight(.semibold))
                }
            }
            .frame(width: 40, height: 40)
            .background(.black.opacity(0.45), in: Circle())
            .foregroundStyle(.white)
        }
        .accessibilityLabel("Choose server and quality")
    }

    private var transportBar: some View {
        VStack(spacing: 10) {
            HStack(spacing: 18) {
                Button {
                    playback.skip(by: -10)
                } label: {
                    Image(systemName: "gobackward.10")
                        .font(.title3)
                        .frame(width: 44, height: 44)
                }
                .accessibilityLabel("Back 10 seconds")

                Button {
                    playback.togglePlay()
                } label: {
                    Image(systemName: playback.isPlaying ? "pause.fill" : "play.fill")
                        .font(.title2.weight(.semibold))
                        .foregroundStyle(Palette.onAmber)
                        .frame(width: 54, height: 54)
                        .background(Palette.amber, in: Circle())
                }
                .accessibilityLabel(playback.isPlaying ? "Pause" : "Play")

                Button {
                    playback.skip(by: 10)
                } label: {
                    Image(systemName: "goforward.10")
                        .font(.title3)
                        .frame(width: 44, height: 44)
                }
                .accessibilityLabel("Forward 10 seconds")
            }
            .foregroundStyle(.white)

            HStack(spacing: 10) {
                Text(Self.timeText(isScrubbing ? scrubTime : playback.currentTime))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.white.opacity(0.8))
                    .frame(width: 44, alignment: .trailing)
                Slider(
                    value: scrubBinding,
                    in: 0...max(playback.duration, 0.1),
                    onEditingChanged: { editing in
                        if editing {
                            scrubTime = playback.currentTime
                            isScrubbing = true
                            hideTask?.cancel()
                        } else {
                            isScrubbing = false
                            playback.seek(to: scrubTime)
                            scheduleHide()
                        }
                    }
                )
                .tint(Palette.amber)
                .disabled(playback.duration <= 0)
                Text(Self.timeText(playback.duration))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.white.opacity(0.8))
                    .frame(width: 44, alignment: .leading)
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 14)
        .padding(.bottom, 10)
        .background(Color.black.opacity(0.55))
    }

    private var scrubBinding: Binding<Double> {
        Binding(
            get: {
                let upper = max(playback.duration, 0.1)
                let value = isScrubbing ? scrubTime : playback.currentTime
                return min(max(value, 0), upper)
            },
            set: { scrubTime = $0 }
        )
    }

    private var loadingState: some View {
        VStack(spacing: 12) {
            ProgressView()
                .controlSize(.large)
                .tint(Palette.amber)
            Text("Finding streams…")
                .font(.system(size: 16, weight: .semibold, design: .serif))
                .foregroundStyle(.white.opacity(0.85))
        }
    }

    private func loadFailure(_ message: String) -> some View {
        VStack(spacing: 14) {
            Image(systemName: "exclamationmark.triangle")
                .font(.largeTitle)
                .foregroundStyle(Palette.amber)
            Text(message)
                .font(.subheadline)
                .foregroundStyle(.white.opacity(0.85))
                .multilineTextAlignment(.center)
                .lineLimit(6)
                .textSelection(.enabled)
            HStack(spacing: 12) {
                Button("Try again") {
                    Task { await loadHosters() }
                }
                .buttonStyle(PrimaryButtonStyle())

                Button("Close") {
                    dismiss()
                }
                .buttonStyle(SecondaryButtonStyle())
            }
        }
        .padding(24)
        .background(.black.opacity(0.75), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .padding(24)
    }

    private func playbackFailure(_ message: String) -> some View {
        VStack(spacing: 14) {
            Image(systemName: "exclamationmark.triangle")
                .font(.largeTitle)
                .foregroundStyle(Palette.amber)
            Text(message)
                .font(.subheadline)
                .foregroundStyle(.white.opacity(0.85))
                .multilineTextAlignment(.center)
                .lineLimit(6)
            HStack(spacing: 12) {
                if selectedStream != nil {
                    Button("Try again") {
                        if let selectedStream { playback.load(selectedStream) }
                    }
                    .buttonStyle(PrimaryButtonStyle())
                }
                if hosters.count > 1 {
                    Button("Choose server") {
                        withAnimation { controlsVisible = true }
                    }
                    .buttonStyle(SecondaryButtonStyle())
                }
            }
        }
        .padding(24)
        .background(.black.opacity(0.75), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .padding(24)
    }

    // MARK: - Loading streams

    private func loadHosters() async {
        isLoading = true
        errorMessage = nil
        hosters = []
        selectedHoster = nil
        selectedStream = nil
        selectedSubtitle = nil
        subtitleCues = []
        didMarkWatched = false
        playback.stop()

        guard let source else {
            errorMessage = "The extension that provided this source is not installed anymore."
            isLoading = false
            return
        }

        do {
            let found = try await source.hosters(for: activeEpisode, in: manga)
            hosters = found
            guard !found.isEmpty else {
                errorMessage = "No streams were found for this episode."
                isLoading = false
                return
            }

            if let playable = found.first(where: { !$0.videos.isEmpty }) {
                select(playable)
            } else if let lazy = found.first(where: { ($0.lazyKey ?? "").isEmpty == false }) {
                await choose(lazy)
            } else {
                errorMessage = found.compactMap(\.error).first ?? "No streams were found for this episode."
            }
        } catch {
            errorMessage = error.localizedDescription
        }
        isLoading = false
    }

    private func choose(_ hoster: VideoHoster) async {
        if !hoster.videos.isEmpty {
            select(hoster)
            return
        }
        guard let lazyKey = hoster.lazyKey, !lazyKey.isEmpty else {
            errorMessage = hoster.error ?? "This server returned no streams."
            return
        }
        guard let source else { return }

        loadingHosterID = hoster.id
        let hadStream = selectedStream != nil
        if !hadStream { isLoading = true }
        defer {
            loadingHosterID = nil
            if !hadStream { isLoading = false }
        }

        do {
            let resolved = try await source.resolve(hoster: hoster, in: manga)
            if let index = hosters.firstIndex(where: { $0.id == hoster.id }) {
                hosters[index] = resolved
            } else {
                hosters.append(resolved)
            }
            if resolved.videos.isEmpty {
                errorMessage = resolved.error ?? "This server returned no streams."
            } else {
                select(resolved)
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func select(_ hoster: VideoHoster) {
        guard let video = hoster.videos.first(where: \.preferred) ?? hoster.videos.first else {
            errorMessage = hoster.error ?? "This server returned no streams."
            return
        }
        selectedHoster = hoster
        select(video)
    }

    private func select(_ video: VideoStream) {
        selectedStream = video
        selectedSubtitle = nil
        subtitleCues = []
        errorMessage = nil
        withAnimation { controlsVisible = true }
        playback.load(video)
    }

    private func subtitleLabel(_ track: VideoTrack) -> String {
        let lang = track.lang.trimmingCharacters(in: .whitespacesAndNewlines)
        return lang.isEmpty ? "Subtitle" : lang.uppercased()
    }

    private func selectSubtitle(_ track: VideoTrack?) {
        selectedSubtitle = track
        subtitleCues = []
        guard let track, let url = URL(string: track.url) else { return }
        let headers = selectedStream?.headers ?? [:]
        Task {
            var request = URLRequest(url: url)
            for (key, value) in headers {
                request.setValue(value, forHTTPHeaderField: key)
            }
            guard let (data, _) = try? await URLSession.shared.data(for: request) else { return }
            let cues = Subtitles.cues(in: data)
            guard selectedSubtitle?.url == track.url, selectedSubtitle?.lang == track.lang else { return }
            subtitleCues = cues
        }
    }

    private func loadPlaylist() async {
        guard playlist.isEmpty else { return }
        let cached = await store.chaptersCache.entry(for: manga.id)?.chapters ?? []
        playlist = cached.sorted { $0.number < $1.number }
    }

    private func playNext(_ next: Chapter) {
        currentEpisode = next
        didMarkWatched = false
        withAnimation { controlsVisible = true }
    }

    private var episodeEndedCard: some View {
        VStack(spacing: 12) {
            if let next = nextEpisode {
                Text("Up next")
                    .font(TypeScale.eyebrow)
                    .tracking(1.2)
                    .textCase(.uppercase)
                    .foregroundStyle(Palette.amber)
                Text(next.name)
                    .font(.system(size: 19, weight: .bold, design: .serif))
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                Button {
                    playNext(next)
                } label: {
                    Label("Play next episode", systemImage: "forward.end.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(PrimaryButtonStyle())
            } else {
                Text("Episode finished")
                    .font(.system(size: 19, weight: .bold, design: .serif))
                    .foregroundStyle(.white)
            }
            Button {
                playback.seek(to: 0)
                playback.togglePlay()
            } label: {
                Text("Replay")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(SecondaryButtonStyle())
        }
        .padding(18)
        .frame(maxWidth: 300)
        .background(.black.opacity(0.78), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .padding(24)
    }

    // MARK: - Session

    private func startPlaybackSession() {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .moviePlayback)
        try? session.setActive(true)
        if store.settings.keepScreenOn {
            UIApplication.shared.isIdleTimerDisabled = true
        }
    }

    private func endPlaybackSession() {
        hideTask?.cancel()
        playback.shutdown()
        if store.settings.keepScreenOn {
            UIApplication.shared.isIdleTimerDisabled = false
        }
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    private func toggleControls() {
        if controlsVisible {
            withAnimation { controlsVisible = false }
        } else {
            withAnimation { controlsVisible = true }
            scheduleHide()
        }
    }

    private func skipActive(_ range: SkipRange) {
        playback.seek(to: range.timestamp.end)
        if controlsVisible { scheduleHide() }
    }

    private func skipButton(_ skip: SkipRange) -> some View {
        Button {
            skipActive(skip)
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "forward.end.fill")
                    .font(.caption.weight(.semibold))
                Text(skip.title)
                    .font(.subheadline.weight(.semibold))
                Text("\(secondsLeft(in: skip))s")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(Palette.onAmber.opacity(0.7))
            }
            .foregroundStyle(Palette.onAmber)
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(Palette.amber, in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(skip.title), \(secondsLeft(in: skip)) seconds left")
    }

    private func scheduleHide() {
        hideTask?.cancel()
        hideTask = nil
        guard playback.isPlaying, !isScrubbing else { return }
        hideTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled else { return }
            withAnimation { controlsVisible = false }
        }
    }

    private static func timeText(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds > 0 else { return "0:00" }
        let total = Int(seconds.rounded(.down))
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let secs = total % 60
        if hours > 0 { return String(format: "%d:%02d:%02d", hours, minutes, secs) }
        return String(format: "%d:%02d", minutes, secs)
    }
}

// MARK: - The video surface

private struct PlayerLayerView: UIViewRepresentable {
    let player: AVPlayer

    func makeUIView(context: Context) -> PlayerLayerContainer {
        let view = PlayerLayerContainer()
        view.backgroundColor = .black
        view.playerLayer.player = player
        view.playerLayer.videoGravity = .resizeAspect
        return view
    }

    func updateUIView(_ view: PlayerLayerContainer, context: Context) {
        if view.playerLayer.player !== player {
            view.playerLayer.player = player
        }
    }
}

private final class PlayerLayerContainer: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }
    var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
}
