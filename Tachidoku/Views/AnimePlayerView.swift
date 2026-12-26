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
            Task { @MainActor [weak self] in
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
            Task { @MainActor [weak self] in
                guard let self, self.generation == token else { return }
                switch status {
                case .readyToPlay:
                    self.isReady = true
                    if self.player.timeControlStatus != .playing, self.player.rate == 0 {
                        self.player.play()
                    }
                case .failed:
                    self.error = UserFacingError.sanitize(
                        message ?? "",
                        fallback: "This video could not be played. Try another server."
                    )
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
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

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
    /// Bumped when the episode's streams are asked for again, so an answer for the episode
    /// left behind does not land over the one now open.
    @State private var streamGeneration = 0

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
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Video player")
                    .accessibilityHint("Shows or hides playback controls")
                    .accessibilityAddTraits(.isButton)
                    .accessibilityAction { toggleControls() }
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
                    .padding(.bottom, controlsVisible ? 176 : 64)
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
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: controlsVisible)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: activeSkipRange != nil)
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
                withAnimation(reduceMotion ? nil : .default) { controlsVisible = true }
            }
        }
        .onChange(of: playback.isPlaying) { _, playing in
            if playing {
                scheduleHide()
            } else {
                hideTask?.cancel()
                withAnimation(reduceMotion ? nil : .default) { controlsVisible = true }
            }
        }
        .onChange(of: playback.isWaiting) { _, waiting in
            if waiting {
                hideTask?.cancel()
                withAnimation(reduceMotion ? nil : .default) { controlsVisible = true }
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
        HStack(spacing: 10) {
            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.title3.weight(.medium))
                    .frame(width: 44, height: 44)
                    .contentShape(.circle)
            }
            .buttonStyle(.plain)
            .glassEffect(.regular.interactive(), in: .circle)
            .foregroundStyle(.primary)
            .accessibilityLabel("Close player")

            Spacer(minLength: 8)

            VStack(spacing: 2) {
                Text(activeEpisode.name)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                    .minimumScaleFactor(0.9)
                    .shadow(color: .black.opacity(0.45), radius: 3)
                Text(manga.title)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .shadow(color: .black.opacity(0.45), radius: 3)
            }
            .frame(maxWidth: .infinity)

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
                    let uniqueTracks = tracks.reduce(into: [VideoTrack]()) { result, track in
                        if !result.contains(track) { result.append(track) }
                    }
                    ForEach(uniqueTracks, id: \.self) { track in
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
                        .tint(.primary)
                } else {
                    Image(systemName: "slider.horizontal.3")
                        .font(.title3.weight(.medium))
                }
            }
            .frame(width: 44, height: 44)
            .contentShape(.circle)
            .glassEffect(.regular.interactive(), in: .circle)
            .foregroundStyle(.primary)
        }
        .accessibilityLabel("Choose server and quality")
    }

    private var transportBar: some View {
        VStack(spacing: 12) {
            GlassEffectContainer(spacing: 14) {
                HStack(spacing: 20) {
                    Button {
                        playback.skip(by: -10)
                    } label: {
                        Image(systemName: "gobackward.10")
                            .font(.title3)
                            .frame(width: 44, height: 44)
                            .contentShape(.circle)
                    }
                    .buttonStyle(.plain)
                    .glassEffect(.regular.interactive(), in: .circle)
                    .accessibilityLabel("Back 10 seconds")

                    Button {
                        playback.togglePlay()
                    } label: {
                        Image(systemName: playback.isPlaying ? "pause.fill" : "play.fill")
                            .font(.title2)
                            .frame(width: 54, height: 54)
                            .contentShape(.circle)
                    }
                    .buttonStyle(.plain)
                    .glassEffect(.regular.interactive(), in: .circle)
                    .accessibilityLabel(playback.isPlaying ? "Pause" : "Play")

                    Button {
                        playback.skip(by: 10)
                    } label: {
                        Image(systemName: "goforward.10")
                            .font(.title3)
                            .frame(width: 44, height: 44)
                            .contentShape(.circle)
                    }
                    .buttonStyle(.plain)
                    .glassEffect(.regular.interactive(), in: .circle)
                    .accessibilityLabel("Forward 10 seconds")
                }
                .foregroundStyle(.primary)
            }

            VStack(spacing: 4) {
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
                .tint(.white)
                .disabled(playback.duration <= 0)
                .padding(.horizontal, 14)
                .padding(.top, 10)

                HStack {
                    Text(Self.timeText(isScrubbing ? scrubTime : playback.currentTime))
                        .font(.caption)
                        .monospacedDigit()
                        .foregroundStyle(.primary)
                    Spacer()
                    Text(Self.timeText(playback.duration))
                        .font(.caption)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 16)
                .padding(.top, 2)
                .padding(.bottom, 10)
            }
            .glassEffect(.regular, in: .capsule)
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 10)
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
                .tint(.white)
            Text("Finding streams…")
                .font(.subheadline)
                .foregroundStyle(.white.opacity(0.8))
        }
    }

    private func loadFailure(_ message: String) -> some View {
        VStack(spacing: 14) {
            Image(systemName: "exclamationmark.triangle")
                .font(.largeTitle)
                .foregroundStyle(.white.opacity(0.85))
            Text(message)
                .font(.subheadline)
                .foregroundStyle(.white.opacity(0.8))
                .multilineTextAlignment(.center)
                .lineLimit(6)
                .textSelection(.enabled)
            HStack(spacing: 12) {
                Button("Try again") {
                    Task { await loadHosters() }
                }
                .buttonStyle(.borderedProminent)

                Button("Close") {
                    dismiss()
                }
                .buttonStyle(.bordered)
                .tint(.white)
            }
        }
        .padding(24)
    }

    private func playbackFailure(_ message: String) -> some View {
        VStack(spacing: 14) {
            Image(systemName: "exclamationmark.triangle")
                .font(.largeTitle)
                .foregroundStyle(.white.opacity(0.85))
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
                    .buttonStyle(.borderedProminent)
                }
                if hosters.count > 1 {
                    Button("Choose server") {
                        withAnimation(reduceMotion ? nil : .default) { controlsVisible = true }
                    }
                    .buttonStyle(.bordered)
                    .tint(.white)
                }
            }
        }
        .padding(24)
        .background(.black.opacity(0.75), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .padding(24)
    }

    // MARK: - Loading streams

    private func loadHosters() async {
        streamGeneration += 1
        let generation = streamGeneration
        isLoading = true
        errorMessage = nil
        hosters = []
        selectedHoster = nil
        selectedStream = nil
        selectedSubtitle = nil
        subtitleCues = []
        didMarkWatched = false
        playback.stop()
        defer { if generation == streamGeneration { isLoading = false } }

        guard let source else {
            errorMessage = "The extension that provided this source is not installed anymore."
            return
        }

        do {
            let found = try await source.hosters(for: activeEpisode, in: manga)
            guard generation == streamGeneration, !Task.isCancelled else { return }
            hosters = found
            guard !found.isEmpty else {
                errorMessage = "No streams were found for this episode."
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
            guard generation == streamGeneration else { return }
            errorMessage = UserFacingError.message(
                for: error,
                fallback: "Couldn't load this episode's streams. Check your connection and try again."
            )
        }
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

        let generation = streamGeneration
        loadingHosterID = hoster.id
        let hadStream = selectedStream != nil
        if !hadStream { isLoading = true }
        defer {
            if loadingHosterID == hoster.id { loadingHosterID = nil }
            if !hadStream, generation == streamGeneration { isLoading = false }
        }

        do {
            let resolved = try await source.resolve(hoster: hoster, in: manga)
            // Another episode or another server was picked while this one was loading.
            guard generation == streamGeneration, loadingHosterID == hoster.id else { return }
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
            guard generation == streamGeneration, loadingHosterID == hoster.id else { return }
            errorMessage = UserFacingError.message(
                for: error,
                fallback: "Couldn't load this episode's streams. Check your connection and try again."
            )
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
        withAnimation(reduceMotion ? nil : .default) { controlsVisible = true }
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
        withAnimation(reduceMotion ? nil : .default) { controlsVisible = true }
    }

    private var episodeEndedCard: some View {
        VStack(spacing: 12) {
            if let next = nextEpisode {
                Text("Up next")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Text(next.name)
                    .font(.headline)
                    .foregroundStyle(.primary)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                Button {
                    playNext(next)
                } label: {
                    Label("Play next episode", systemImage: "forward.end.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
            } else {
                Text("Episode finished")
                    .font(.headline)
                    .foregroundStyle(.primary)
            }
            Button {
                playback.seek(to: 0)
                playback.togglePlay()
            } label: {
                Text("Replay")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .tint(.white)
        }
        .padding(18)
        .frame(maxWidth: 300)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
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
            withAnimation(reduceMotion ? nil : .default) { controlsVisible = true }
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
                    .foregroundStyle(.secondary)
            }
            .foregroundStyle(.primary)
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: .capsule)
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
