//
//  Components.swift
//  Yomu
//

import SwiftUI
import UIKit

struct MangaCover: View {
    let manga: Manga
    var source: MangaSource?
    var cornerRadius: CGFloat = 12

    @State private var image: UIImage?

    var body: some View {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            .fill(Color.secondary.opacity(0.12))
            .aspectRatio(2.0 / 3.0, contentMode: .fit)
            .overlay {
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(Color.black.opacity(0.08), lineWidth: 0.5)
            }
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
        VStack(alignment: .leading, spacing: Space.inline) {
            MangaCover(manga: manga, source: source)
                .overlay(alignment: .bottom) {
                    if let progress, progress > 0.001, progress < 0.999 {
                        CoverProgressBar(progress: progress)
                    }
                }

            Text(manga.title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.primary)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)

            if let subtitle {
                Text(subtitle)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
    }
}

/// A cover in a source's listing, laid out the way Aidoku shows them: the title sits on the
/// cover over a dark gradient at the bottom, with tight corners and a hairline border.
struct SourceCoverCell: View {
    let manga: Manga
    var source: MangaSource?

    private static let gradient = Gradient(
        colors: (0...24).map { offset -> Color in
            let ratio = CGFloat(offset) / 24
            return Color.black.opacity(0.7 * pow(ratio, CGFloat(3)))
        }
    )

    var body: some View {
        MangaCover(manga: manga, source: source, cornerRadius: 5)
            .overlay {
                LinearGradient(gradient: Self.gradient, startPoint: .top, endPoint: .bottom)
            }
            .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .strokeBorder(Color(uiColor: .quaternarySystemFill), lineWidth: 1)
            }
            .overlay(alignment: .bottomLeading) {
                Text(manga.title)
                    .foregroundStyle(.white)
                    .font(.system(size: 15, weight: .medium))
                    .multilineTextAlignment(.leading)
                    .lineLimit(2)
                    .padding(8)
            }
    }
}

/// One listing pill of a source's switch, as Aidoku draws them: Liquid Glass, tinted with the
/// accent color and white text when chosen.
private struct ListingPill: View {
    let title: String
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .padding(.horizontal, 13)
                .padding(.vertical, 8)
                .font(.footnote.weight(.medium))
                .foregroundStyle(selected ? Color.white : Color.primary)
                .glassEffect(selected ? .regular.tint(Color.accentColor) : .regular)
        }
        .accessibilityAddTraits(selected ? [.isSelected] : [])
    }
}

/// The control row above a source's catalogue: the row of Liquid Glass listing pills Aidoku
/// uses, with the filter pill at the right end when the source offers filters.
struct SourceListingBar: View {
    @Binding var mode: BrowseMode
    var showsListings = true
    var filterActive = false
    var onFilter: (() -> Void)?

    var body: some View {
        HStack(spacing: 6) {
            if showsListings {
                ForEach(BrowseMode.allCases) { option in
                    ListingPill(title: option.title, selected: mode == option) {
                        mode = option
                    }
                }
            }

            Spacer(minLength: 0)

            if let onFilter {
                Button(action: onFilter) {
                    Image(systemName: filterActive
                          ? "line.3.horizontal.decrease.circle.fill"
                          : "line.3.horizontal.decrease.circle")
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(filterActive ? Color.white : Color.primary)
                        .padding(.horizontal, 13)
                        .padding(.vertical, 8)
                        .glassEffect(filterActive ? .regular.tint(Color.accentColor) : .regular)
                }
                .accessibilityLabel(filterActive ? "Filters, applied" : "Filters")
            }
        }
        .padding(.horizontal, Space.edge)
        .padding(.top, Space.tight)
        .padding(.bottom, 16)
    }
}

/// The search field a source's catalogue expands into the navigation bar in place of the toolbar
/// buttons: a glass capsule with a magnifier and a clear button, focused as soon as it appears
/// so the keyboard comes up.
struct SourceSearchField: View {
    @Binding var text: String
    let prompt: String
    var onSubmit: () -> Void = {}

    @FocusState private var isFocused: Bool

    var body: some View {
        HStack(spacing: Space.inline) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)

            TextField(prompt, text: $text)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
                .focused($isFocused)
                .onSubmit(onSubmit)

            if !text.isEmpty {
                Button {
                    text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear search")
            }
        }
        .padding(.leading, 16)
        .padding(.trailing, text.isEmpty ? 16 : 4)
        .frame(minHeight: 44)
        .frame(maxWidth: .infinity)
        .glassEffect(.regular, in: Capsule())
        .onAppear {
            // Opened from the toolbar icon: bring the keyboard up for it.
            Task { @MainActor in
                isFocused = true
            }
        }
    }
}

/// The search bar a source's catalogue shows in place of the navigation bar while searching:
/// a full-width glass field with an X button to close it, as Aidoku's search does.
struct SourceSearchBar: View {
    @Binding var text: String
    let prompt: String
    var onSubmit: () -> Void = {}
    let onClose: () -> Void

    var body: some View {
        HStack(spacing: Space.tight) {
            SourceSearchField(text: $text, prompt: prompt, onSubmit: onSubmit)

            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.body.weight(.semibold))
                    .frame(width: 44, height: 44)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .glassEffect(.regular.interactive(), in: Circle())
            .accessibilityLabel("Close search")
        }
        .padding(.horizontal, Space.edge)
        .padding(.vertical, Space.tight)
        .background(Color(uiColor: .systemBackground).ignoresSafeArea(edges: .top))
    }
}

/// A thin reading progress bar over the bottom of a cover.
private struct CoverProgressBar: View {
    let progress: Double

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.black.opacity(0.35))
                Capsule()
                    .fill(Color.white)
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

    private var corner: CGFloat { size >= 34 ? 9 : 8 }

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                Image(systemName: "shippingbox")
                    .font(size >= 34 ? .title3 : .footnote)
                    .foregroundStyle(.tint)
            }
        }
        .frame(width: size, height: size)
        .background(Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: corner, style: .continuous))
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
                .foregroundStyle(.secondary)
                .accessibilityLabel("Queued to download")
        case .downloading:
            ProgressView()
                .controlSize(.mini)
                .accessibilityLabel("Downloading")
        case .downloaded:
            Image(systemName: "arrow.down.circle.fill")
                .foregroundStyle(.tint)
                .accessibilityLabel("Downloaded")
        case .failed(_):
            Image(systemName: "exclamationmark.triangle")
                .foregroundStyle(.red)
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
                    .fill(Color.secondary.opacity(0.12))
                    .aspectRatio(2.0 / 3.0, contentMode: .fit)
            }
        }
        .opacity(dimmed ? 0.5 : 1)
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
                    Circle()
                        .fill(Color.secondary.opacity(0.12))
                        .frame(width: 30, height: 30)

                    VStack(alignment: .leading, spacing: 6) {
                        Capsule()
                            .fill(Color.secondary.opacity(0.12))
                            .frame(width: 180, height: 12)
                        Capsule()
                            .fill(Color.secondary.opacity(0.1))
                            .frame(width: 110, height: 10)
                    }

                    Spacer(minLength: 0)
                }
                .padding(.vertical, 12)

                if index < count - 1 {
                    Divider()
                }
            }
        }
        .opacity(dimmed ? 0.5 : 1)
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
