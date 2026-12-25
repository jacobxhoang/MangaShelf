//
//  Layout.swift
//  Yomu
//
//  The spacing scale and the cover grid every screen composes from: tight
//  steps inside a group, generous steps between groups, and one grid for
//  covers so the library and every source read the same.
//

import SwiftUI

enum Space {
    /// Between an icon and the text it labels.
    static let inline: CGFloat = 6
    /// Inside a cell: a cover and the text under it.
    static let tight: CGFloat = 8
    /// Between list rows, and a heading and its content.
    static let snug: CGFloat = 12
    /// A screen's edge inset.
    static let edge: CGFloat = 16
    /// Between sections that are not related.
    static let section: CGFloat = 24
}

enum Grid {
    /// The narrowest a cover cell may be: three fit across an iPhone.
    static let cell: CGFloat = 100
    /// The widest a cover cell grows to on a large screen.
    static let cellMax: CGFloat = 180

    static let columns = [
        GridItem(
            .adaptive(minimum: cell, maximum: cellMax),
            spacing: Space.snug,
            alignment: .top
        )
    ]

    /// Columns for a source's listing, where the title sits on the cover instead of under it:
    /// the same covers, spaced tighter the way Aidoku lays its listings out.
    static let sourceColumns = [
        GridItem(
            .adaptive(minimum: cell, maximum: cellMax),
            spacing: Space.tight,
            alignment: .top
        )
    ]

    static let rowSpacing: CGFloat = Space.section
    static let inset: CGFloat = Space.edge
}

/// The cover grid the library and every source share: covers at a steady
/// size, a tight gap between them, and room under the last row.
struct MangaGrid<Content: View, Footer: View>: View {
    let columns: [GridItem]
    let rowSpacing: CGFloat
    let content: () -> Content
    let footer: () -> Footer

    init(
        columns: [GridItem] = Grid.columns,
        rowSpacing: CGFloat = Grid.rowSpacing,
        @ViewBuilder content: @escaping () -> Content,
        @ViewBuilder footer: @escaping () -> Footer
    ) {
        self.columns = columns
        self.rowSpacing = rowSpacing
        self.content = content
        self.footer = footer
    }

    var body: some View {
        ScrollView {
            LazyVGrid(columns: columns, alignment: .leading, spacing: rowSpacing) {
                content()
            }
            .padding(.horizontal, Grid.inset)
            .padding(.top, Space.tight)
            .padding(.bottom, Space.section)

            if Footer.self != EmptyView.self {
                footer()
                    .padding(.horizontal, Grid.inset)
                    .padding(.bottom, Space.section)
            }
        }
    }
}

extension MangaGrid where Footer == EmptyView {
    init(columns: [GridItem] = Grid.columns, @ViewBuilder content: @escaping () -> Content) {
        self.init(columns: columns, content: content, footer: { EmptyView() })
    }
}
