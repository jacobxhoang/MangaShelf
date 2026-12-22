//
//  Components.swift
//  MangaShelf
//

import SwiftUI
import UIKit

struct MangaCover: View {
    let manga: Manga
    var source: MangaSource?

    @State private var image: UIImage?

    var body: some View {
        RoundedRectangle(cornerRadius: 12, style: .continuous)
            .fill(Color.secondary.opacity(0.12))
            .aspectRatio(2.0 / 3.0, contentMode: .fit)
            .overlay {
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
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

    var body: some View {
        VStack(alignment: .leading, spacing: Space.inline) {
            MangaCover(manga: manga, source: source)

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
