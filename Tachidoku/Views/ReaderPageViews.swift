//
//  ReaderPageViews.swift
//  Yomu
//
//  The pages a chapter is drawn with: a paged spread with zoom and panning, and
//  one webtoon page. Both carry VoiceOver labels and actions so pages can be read
//  and turned without touch gestures.
//

import SwiftUI
import UIKit

/// One spread: a page, or two side by side, with pinch to zoom, panning while
/// zoomed and a double tap between fit and 2×.
struct PagedSpreadView: View {
    let manga: Manga
    let chapter: Chapter
    let pages: [PageRef]
    let reversed: Bool
    let background: Color
    /// What sits on the page: the spinner has to contrast with the background.
    let ink: Color
    let liveTextEnabled: Bool
    let onTap: (CGFloat) -> Void
    let onZoom: (Bool) -> Void
    let onAspect: (String, CGFloat) -> Void
    let pageLabel: String
    let onToggleChrome: () -> Void
    let onPreviousPage: () -> Void
    let onNextPage: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var images: [UIImage] = []
    @State private var zoom: CGFloat = 1
    @State private var baseZoom: CGFloat = 1
    @State private var offset: CGSize = .zero
    @State private var baseOffset: CGSize = .zero
    @State private var pendingTap: Task<Void, Never>?
    @State private var lastTapDate = Date.distantPast

    init(
        manga: Manga,
        chapter: Chapter,
        pages: [PageRef],
        reversed: Bool,
        background: Color,
        ink: Color,
        liveTextEnabled: Bool,
        onTap: @escaping (CGFloat) -> Void,
        onZoom: @escaping (Bool) -> Void,
        onAspect: @escaping (String, CGFloat) -> Void,
        pageLabel: String,
        onToggleChrome: @escaping () -> Void,
        onPreviousPage: @escaping () -> Void,
        onNextPage: @escaping () -> Void
    ) {
        self.manga = manga
        self.chapter = chapter
        self.pages = pages
        self.reversed = reversed
        self.background = background
        self.ink = ink
        self.liveTextEnabled = liveTextEnabled
        self.onTap = onTap
        self.onZoom = onZoom
        self.onAspect = onAspect
        self.pageLabel = pageLabel
        self.onToggleChrome = onToggleChrome
        self.onPreviousPage = onPreviousPage
        self.onNextPage = onNextPage

        // A spread both pages of which are prefetched is drawn on the first frame.
        let cached = pages.map { ImageStore.shared.cachedPageImage(for: $0, manga: manga, chapter: chapter) }
        _images = State(initialValue: cached.allSatisfy { $0 != nil } ? cached.compactMap { $0 } : [])
    }

    var body: some View {
        GeometryReader { geometry in
            ZStack {
                background

                if images.isEmpty {
                    ProgressView()
                        .tint(ink)
                } else {
                    pannable(size: geometry.size)
                }
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
            .contentShape(Rectangle())
            .simultaneousGesture(
                SpatialTapGesture()
                    .onEnded { value in
                        handleTap(at: value.location, in: geometry.size)
                    }
            )
            .simultaneousGesture(
                MagnifyGesture()
                    .onChanged { value in
                        zoom = min(max(baseZoom * value.magnification, 1), 4)
                    }
                    .onEnded { _ in
                        baseZoom = zoom
                        if zoom <= 1.01 {
                            zoom = 1
                            offset = .zero
                            baseOffset = .zero
                        } else {
                            let clamped = clamp(offset, in: geometry.size, scale: zoom)
                            offset = clamped
                            baseOffset = clamped
                        }
                        onZoom(zoom > 1.01)
                    }
            )
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(pageLabel)
        .accessibilityHint("Use the actions to turn the page or show reader controls")
        .accessibilityAction { onToggleChrome() }
        .accessibilityAction(named: Text("Next page")) { onNextPage() }
        .accessibilityAction(named: Text("Previous page")) { onPreviousPage() }
        .accessibilityAction(named: Text("Show reader controls")) { onToggleChrome() }
        .task(id: pages.map(\.id).joined(separator: "|")) {
            zoom = 1
            baseZoom = 1
            offset = .zero
            baseOffset = .zero
            onZoom(false)

            // Both pages of a spread load at once, so the spread shows when the slower one is in.
            var loaded: [UIImage?] = pages.map {
                ImageStore.shared.cachedPageImage(for: $0, manga: manga, chapter: chapter)
            }
            if loaded.contains(where: { $0 == nil }) {
                await withTaskGroup(of: (Int, UIImage).self) { group in
                    for (position, page) in pages.enumerated() where loaded[position] == nil {
                        group.addTask {
                            (position, await ImageStore.shared.pageImage(for: page, manga: manga, chapter: chapter))
                        }
                    }
                    for await (position, image) in group {
                        loaded[position] = image
                    }
                }
            }
            let images = loaded.compactMap { $0 }
            self.images = images

            for (page, image) in zip(pages, images) {
                let size = image.size
                onAspect(page.id, size.height > 0 ? size.width / size.height : 1)
            }
        }
    }

    @ViewBuilder
    private func pannable(size: CGSize) -> some View {
        let content = spread
            .frame(width: size.width, height: size.height)
            .scaleEffect(zoom)
            .offset(offset)
            .contentShape(Rectangle())

        if zoom > 1 {
            content.gesture(dragGesture(in: size))
        } else {
            content
        }
    }

    @ViewBuilder
    private var spread: some View {
        if pages.count == 2, images.count == 2 {
            HStack(spacing: 0) {
                if reversed {
                    pageImage(images[1])
                    pageImage(images[0])
                } else {
                    pageImage(images[0])
                    pageImage(images[1])
                }
            }
        } else if let image = images.first {
            pageImage(image)
        }
    }

    private func pageImage(_ image: UIImage) -> some View {
        LiveTextPageImage(image: image, liveTextEnabled: liveTextEnabled)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func dragGesture(in size: CGSize) -> some Gesture {
        DragGesture()
            .onChanged { value in
                offset = CGSize(
                    width: baseOffset.width + value.translation.width,
                    height: baseOffset.height + value.translation.height
                )
            }
            .onEnded { _ in
                let clamped = clamp(offset, in: size, scale: zoom)
                offset = clamped
                baseOffset = clamped
            }
    }

    private func clamp(_ offset: CGSize, in size: CGSize, scale: CGFloat) -> CGSize {
        let maxX = max((scale - 1) * size.width / 2, 0)
        let maxY = max((scale - 1) * size.height / 2, 0)
        return CGSize(
            width: min(max(offset.width, -maxX), maxX),
            height: min(max(offset.height, -maxY), maxY)
        )
    }

    private func handleTap(at location: CGPoint, in size: CGSize) {
        let now = Date()
        if now.timeIntervalSince(lastTapDate) < 0.3 {
            lastTapDate = .distantPast
            pendingTap?.cancel()
            pendingTap = nil
            toggleZoom()
            return
        }

        lastTapDate = now
        pendingTap?.cancel()
        pendingTap = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(280))
            guard !Task.isCancelled else { return }
            let fraction = min(max(location.x / max(size.width, 1), 0), 1)
            onTap(fraction)
        }
    }

    private func toggleZoom() {
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) {
            zoom = zoom > 1 ? 1 : 2
            offset = .zero
            baseOffset = .zero
        }
        baseZoom = zoom
        onZoom(zoom > 1)
    }
}

struct WebtoonPageView: View {
    let manga: Manga
    let chapter: Chapter
    let page: PageRef
    let ink: Color
    let liveTextEnabled: Bool
    let onTap: () -> Void

    @State private var image: UIImage?

    init(
        manga: Manga,
        chapter: Chapter,
        page: PageRef,
        ink: Color,
        liveTextEnabled: Bool,
        onTap: @escaping () -> Void
    ) {
        self.manga = manga
        self.chapter = chapter
        self.page = page
        self.ink = ink
        self.liveTextEnabled = liveTextEnabled
        self.onTap = onTap
        // A page prefetched is drawn on the first frame, with no placeholder before it.
        _image = State(initialValue: ImageStore.shared.cachedPageImage(for: page, manga: manga, chapter: chapter))
    }

    var body: some View {
        Group {
            if let image {
                LiveTextPageImage(image: image, liveTextEnabled: liveTextEnabled)
                    .aspectRatio(image.size.width / max(image.size.height, 1), contentMode: .fit)
                    .frame(maxWidth: .infinity)
            } else {
                Rectangle()
                    .fill(ink.opacity(0.10))
                    .frame(height: 420)
                    .overlay {
                        ProgressView()
                            .tint(ink.opacity(0.6))
                    }
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { onTap() }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Page \(page.index + 1)")
        .accessibilityAddTraits(.isButton)
        .accessibilityHint("Shows or hides reader controls")
        .accessibilityAction { onTap() }
        .task(id: page.id) {
            if let cached = ImageStore.shared.cachedPageImage(for: page, manga: manga, chapter: chapter) {
                image = cached
                return
            }
            image = await ImageStore.shared.pageImage(for: page, manga: manga, chapter: chapter)
        }
    }
}
