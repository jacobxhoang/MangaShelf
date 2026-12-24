//
//  Components.swift
//  Yomu
//

import SwiftUI
import UIKit

struct MangaCover: View {
    let manga: Manga
    var source: MangaSource?

    @State private var image: UIImage?

    var body: some View {
        RoundedRectangle(cornerRadius: 12, style: .continuous)
            .fill(Palette.surfaceRaised)
            .aspectRatio(2.0 / 3.0, contentMode: .fit)
            .overlay {
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                        .transition(.opacity)
                } else {
                    Image(systemName: "book.closed")
                        .font(.title3)
                        .foregroundStyle(Palette.subtle.opacity(0.55))
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Palette.ink.opacity(0.10), lineWidth: 0.6)
            }
            .shadow(color: Color.black.opacity(0.14), radius: 7, x: 0, y: 3)
            .accessibilityHidden(true)
            .task(id: coverKey) {
                image = await ImageStore.shared.coverImage(for: manga, source: source)
            }
    }

    /// Loads again when the source hands over a better cover: the details call usually has one
    /// where the listing had none.
    private var coverKey: String {
        "\(manga.id)|\(manga.thumbnailURL?.absoluteString ?? "-")"
    }
}

struct MangaGridCell: View {
    let manga: Manga
    var source: MangaSource?
    var subtitle: String?
    /// How far into the title reading has got, from 0 to 1, drawn along the bottom of the cover.
    var progress: Double? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            MangaCover(manga: manga, source: source)
                .overlay(alignment: .bottom) {
                    if let progress, progress > 0.001, progress < 0.999 {
                        CoverProgressBar(progress: progress)
                    }
                }

            Text(manga.title)
                .font(.system(size: 13.5, weight: .semibold, design: .serif))
                .foregroundStyle(Palette.ink)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)

            if let subtitle, !subtitle.isEmpty {
                Text(subtitle)
                    .font(.caption2)
                    .foregroundStyle(Palette.muted)
                    .lineLimit(1)
            }
        }
    }
}

/// A thin reading progress bar over the bottom of a cover.
private struct CoverProgressBar: View {
    let progress: Double

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.black.opacity(0.45))
                Capsule()
                    .fill(Palette.amber)
                    .frame(width: max(geometry.size.width * progress, 4))
            }
        }
        .frame(height: 3)
        .padding(.horizontal, 6)
        .padding(.bottom, 6)
        .accessibilityHidden(true)
    }
}

/// A repository's extension icon: the picture the repository publishes when it has one, and the
/// package box when it doesn't (or while it loads).
struct ExtensionIcon: View {
    let url: URL?
    var size: CGFloat = 38

    @State private var image: UIImage?
    @State private var loadedURL: URL?

    private var corner: CGFloat { size >= 34 ? 11 : 9 }

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                Image(systemName: "shippingbox")
                    .font(size >= 34 ? .title3 : .footnote)
                    .foregroundStyle(Palette.accent)
            }
        }
        .frame(width: size, height: size)
        .background(Palette.surfaceRaised, in: RoundedRectangle(cornerRadius: corner, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: corner, style: .continuous)
                .strokeBorder(Palette.hairline, lineWidth: 0.7)
        }
        .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
        .task(id: url) {
            if loadedURL == url, image != nil { return }
            image = nil
            loadedURL = url
            guard let url else { return }
            let loaded = await ImageStore.shared.extensionIcon(for: url)
            guard !Task.isCancelled, loadedURL == url else { return }
            image = loaded
        }
        .accessibilityHidden(true)
    }
}

/// A chapter's download state as the small mark a list puts beside it: waiting its turn,
/// downloading now, kept on the device, or failed.
struct DownloadBadge: View {
    let state: DownloadStore.State

    var body: some View {
        switch state {
        case .queued:
            Image(systemName: "clock")
                .foregroundStyle(Palette.muted)
                .accessibilityLabel("Queued to download")
        case .downloading:
            ProgressView()
                .controlSize(.mini)
                .tint(Palette.accent)
                .accessibilityLabel("Downloading")
        case .downloaded:
            Image(systemName: "arrow.down.circle.fill")
                .foregroundStyle(Palette.accent)
                .accessibilityLabel("Downloaded")
        case .failed(_):
            Image(systemName: "exclamationmark.triangle")
                .foregroundStyle(Palette.warning)
                .accessibilityLabel("Download failed")
        }
    }
}

/// A button with no chrome that still dims and eases in while pressed: a plain button gives no
/// feedback at all, and a tap should answer within the moment it lands.
struct PressedButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.65 : 1)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.98 : 1)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

/// Cover-shaped placeholders while a catalogue loads: the space a cover will take is held from
/// the start, so nothing jumps when the titles arrive.
struct CoverPlaceholders: View {
    var count = 9

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var dimmed = false

    var body: some View {
        MangaGrid {
            ForEach(0..<count, id: \.self) { _ in
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Palette.surface)
                    .aspectRatio(2.0 / 3.0, contentMode: .fit)
                    .overlay {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(Palette.hairline.opacity(0.8), lineWidth: 0.8)
                    }
            }
        }
        .opacity(dimmed ? 0.45 : 1)
        .animation(
            reduceMotion ? nil : .easeInOut(duration: 0.9).repeatForever(autoreverses: true),
            value: dimmed
        )
        .onAppear {
            if !reduceMotion { dimmed = true }
        }
        .accessibilityHidden(true)
    }
}

/// Chapter-shaped placeholder rows while a title's chapter list loads.
struct ChapterPlaceholders: View {
    var count = 6

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var dimmed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(0..<count, id: \.self) { index in
                HStack(spacing: 12) {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(Palette.surfaceRaised)
                        .frame(width: 32, height: 32)
                        .overlay {
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .strokeBorder(Palette.hairline.opacity(0.8), lineWidth: 0.7)
                        }

                    VStack(alignment: .leading, spacing: 6) {
                        Capsule()
                            .fill(Palette.paperShade)
                            .frame(width: 180, height: 12)
                        Capsule()
                            .fill(Palette.paperShade)
                            .frame(width: 110, height: 9)
                    }

                    Spacer(minLength: 0)
                }
                .padding(.vertical, 11)

                if index < count - 1 {
                    RowDivider(inset: 44)
                }
            }
        }
        .opacity(dimmed ? 0.45 : 1)
        .animation(
            reduceMotion ? nil : .easeInOut(duration: 0.9).repeatForever(autoreverses: true),
            value: dimmed
        )
        .onAppear {
            if !reduceMotion { dimmed = true }
        }
        .accessibilityHidden(true)
    }
}
