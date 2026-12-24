//
//  ReaderChaptersSheet.swift
//  Yomu
//
//  The chapter list, opened from the reader: every chapter of the title, the one
//  being read marked, and a tap to move to another without closing the page.
//

import SwiftUI

struct ReaderChaptersSheet: View {
    let manga: Manga

    /// The title's chapters as the reader has them: its source's list, or the ones kept offline.
    let chapters: [Chapter]

    /// The chapter being read, the only one the list marks as the place to come back to.
    let current: Chapter

    /// Called with the chapter picked: the reader opens it in place of the one on screen.
    let onSelect: (Chapter) -> Void

    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    @State private var query = ""
    @State private var order: ChapterOrder = .newest

    private var visible: [Chapter] {
        Self.arranged(chapters, order: order, query: query)
    }

    /// The chapters the sheet lists: a query narrows them, and the order decides which end of
    /// the list comes first. Kept out of the view so the rule can be checked without a screen.
    static func arranged(_ chapters: [Chapter], order: ChapterOrder, query: String) -> [Chapter] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let matched = trimmed.isEmpty ? chapters : chapters.filter {
            $0.name.localizedCaseInsensitiveContains(trimmed)
                || $0.numberText.localizedCaseInsensitiveContains(trimmed)
        }

        return matched.sorted { left, right in
            // A source that numbers every chapter the same (-1) is ordered by when they came.
            guard abs(left.number - right.number) > 0.0001 else {
                return left.dateUpload > right.dateUpload
            }
            return order == .newest ? left.number > right.number : left.number < right.number
        }
    }

    var body: some View {
        NavigationStack {
            Group {
                if chapters.isEmpty {
                    ScrollView {
                        EmptyStateView(
                            icon: "list.bullet",
                            title: "No chapters yet",
                            message: "This source did not send a chapter list. The title page asks for it again."
                        )
                        .padding(.top, 60)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    list
                }
            }
            .background(ScreenBackground())
            .navigationTitle("Chapters")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $query, prompt: "Search chapters")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Menu {
                        Picker("Order", selection: $order) {
                            ForEach(ChapterOrder.allCases) { option in
                                Label(option.title, systemImage: option.symbol).tag(option)
                            }
                        }
                    } label: {
                        Label("Order", systemImage: "arrow.up.arrow.down")
                    }
                }

                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }

    private var list: some View {
        ScrollViewReader { proxy in
            List {
                Section {
                    ForEach(visible) { chapter in
                        Button {
                            onSelect(chapter)
                            dismiss()
                        } label: {
                            row(chapter)
                        }
                        .buttonStyle(PressedButtonStyle())
                        .listRowBackground(Palette.surface)
                        .listRowSeparatorTint(Palette.hairline)
                        .id(chapter.id)
                        .contextMenu {
                            actions(for: chapter)
                        }
                    }
                } header: {
                    Text(readText)
                        .font(TypeScale.eyebrow)
                        .tracking(1.2)
                        .foregroundStyle(Palette.muted)
                        .textCase(nil)
                } footer: {
                    if visible.isEmpty {
                        Text("No chapter matches that search.")
                            .foregroundStyle(Palette.subtle)
                    }
                }
            }
            .listStyle(.insetGrouped)
            .paperListBackground()
            .onAppear {
                // The list opens where the reader is, not at whichever end the order puts first.
                proxy.scrollTo(current.id, anchor: .center)
            }
        }
    }

    private func row(_ chapter: Chapter) -> some View {
        let isCurrent = chapter.id == current.id
        let isRead = store.isRead(chapter)
        let badgeFill: Color = isCurrent ? Palette.amber : (isRead ? Palette.amber.opacity(0.18) : Palette.paper)
        let badgeInk: Color = isCurrent ? Palette.onAmber : (isRead ? Palette.accent : Palette.muted)

        return HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(badgeFill)
                if !isCurrent && !isRead {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Palette.hairline, lineWidth: 0.8)
                }
                Text(chapter.numberText)
                    .font(.caption2.weight(.bold))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .foregroundStyle(badgeInk)
            }
            .frame(width: 34, height: 34)

            VStack(alignment: .leading, spacing: 2) {
                Text(chapter.name)
                    .font(.system(size: 14.5, weight: isCurrent ? .bold : (isRead ? .regular : .semibold), design: .serif))
                    .foregroundStyle(isCurrent ? Palette.accent : (isRead ? Palette.muted : Palette.ink))
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)

                Text(detail(chapter))
                    .font(.caption2)
                    .foregroundStyle(Palette.subtle)
                    .lineLimit(1)
            }

            Spacer(minLength: 0)

            if isCurrent {
                Image(systemName: "book.fill")
                    .font(.footnote)
                    .foregroundStyle(Palette.accent)
            }

            if let state = store.downloads.state(of: chapter) {
                DownloadBadge(state: state)
            }
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilityLabel(chapter, isCurrent: isCurrent, isRead: isRead))
    }

    @ViewBuilder
    private func actions(for chapter: Chapter) -> some View {
        if store.isRead(chapter) {
            Button("Mark unread", systemImage: "circle") {
                store.markUnread(chapter)
            }
        } else {
            Button("Mark read", systemImage: "checkmark.circle") {
                store.markRead(chapter, manga: manga)
            }
        }

        if store.downloads.state(of: chapter) == .downloaded {
            Button("Remove download", systemImage: "trash", role: .destructive) {
                store.downloads.remove(key: chapter.id)
            }
        } else if store.downloads.canDownload(chapter) {
            Button("Download chapter", systemImage: "arrow.down.circle") {
                store.downloads.enqueue(chapter, manga: manga)
            }
        }
    }

    /// The date, and the scanlation group when the chapter names one.
    private func detail(_ chapter: Chapter) -> String {
        let date = chapter.dateUpload.formatted(date: .abbreviated, time: .omitted)
        guard let scanlator = chapter.scanlator, !scanlator.isEmpty else { return date }
        return "\(date) · \(scanlator)"
    }

    private func accessibilityLabel(_ chapter: Chapter, isCurrent: Bool, isRead: Bool) -> String {
        var pieces = [chapter.name]
        if isCurrent { pieces.append("reading now") }
        if isRead { pieces.append("read") }
        return pieces.joined(separator: ", ")
    }

    private var readText: String {
        let read = chapters.reduce(0) { $0 + (store.isRead($1) ? 1 : 0) }
        let count = chapters.count == 1 ? "1 chapter" : "\(chapters.count) chapters"
        return read == 0 ? count : "\(read) of \(count) read"
    }
}
