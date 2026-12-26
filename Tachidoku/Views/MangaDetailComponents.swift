//
//  MangaDetailComponents.swift
//  Yomu
//
//  The small pieces around the title page: the header's label pills and action
//  buttons, the in-app browser, the tracking sheet and the measuring keys for the
//  summary.
//

import SafariServices
import SwiftUI

/// The seasons list on an anime title's page: loading, error with retry, or the season rows.
struct MangaSeasonsSection: View {
    let seasons: [Manga]
    let isLoading: Bool
    let isLoadingSeasons: Bool
    let error: String?
    let source: (any MangaSource)?
    let onRetry: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: Space.snug) {
                Text(seasons.isEmpty ? "Seasons" : (seasons.count == 1 ? "1 season" : "\(seasons.count) seasons"))
                    .font(.headline)

                Spacer()

                if isLoadingSeasons && !seasons.isEmpty {
                    ProgressView()
                }
            }
            .padding(.horizontal, Space.edge)
            .padding(.bottom, 10)

            if let error {
                VStack(alignment: .leading, spacing: 8) {
                    Label {
                        Text("Seasons could not be loaded")
                            .foregroundStyle(.primary)
                    } icon: {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.red)
                    }
                    .font(.subheadline.weight(.medium))
                    Text(error)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    Button("Try again") {
                        onRetry()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .frame(minHeight: 44)
                }
                .padding(.horizontal, Space.edge)
                .padding(.vertical, 12)
            } else if isLoadingSeasons && seasons.isEmpty {
                ChapterPlaceholders(count: 4)
                    .padding(.horizontal, Space.edge)
                    .padding(.top, 4)
            } else if !isLoading && seasons.isEmpty {
                Text("This source returned no seasons.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, Space.edge)
                    .padding(.vertical, 16)
            } else {
                Divider()
                    .padding(.horizontal, Space.edge)
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(seasons) { season in
                        NavigationLink {
                            MangaDetailView(manga: season)
                        } label: {
                            seasonRow(season)
                        }
                        .buttonStyle(PressedButtonStyle())

                        if season.id != seasons.last?.id {
                            Divider()
                                .padding(.horizontal, Space.edge)
                        }
                    }
                }
            }
        }
    }

    private func seasonRow(_ season: Manga) -> some View {
        HStack(spacing: 12) {
            MangaCover(manga: season, source: source, cornerRadius: 4)
                .frame(width: 40)

            VStack(alignment: .leading, spacing: 8 / 3) {
                Text(season.title)
                    .font(.callout)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                if let number = season.seasonNumber,
                   !season.title.localizedCaseInsensitiveContains("season") {
                    Text(seasonText(number))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, Space.edge)
        .padding(.vertical, 8)
        .contentShape(Rectangle())
    }

    private func seasonText(_ number: Double) -> String {
        if abs(number.rounded() - number) < 0.001 { return "Season \(Int(number.rounded()))" }
        return "Season \(number.formatted(.number.precision(.fractionLength(1))))"
    }
}

struct FullSummaryHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

struct LimitedSummaryHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

/// A small label in the details header: the status, the kind, the source.
struct DetailLabelPill: View {
    let text: String
    var background = Color(uiColor: .tertiarySystemFill)

    var body: some View {
        Text(text)
            .lineLimit(1)
            .foregroundStyle(.primary)
            .font(.footnote.weight(.medium))
            .padding(.vertical, 5)
            .padding(.horizontal, 10)
            .background(background)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

/// The 46 by 46 action buttons of the details header: filled with the accent when selected,
/// a soft grey otherwise.
struct DetailActionButtonStyle: ButtonStyle {
    var selected = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(selected ? Color.white : Color.accentColor)
            .opacity(configuration.isPressed ? 0.45 : 1)
            .font(.callout.weight(.bold))
            .frame(width: 46, height: 46)
            .background(selected ? Color.accentColor : Color(uiColor: .secondarySystemFill))
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .contentShape(Rectangle())
    }
}

/// The page source in the system's browser, kept inside the app.
struct SafariView: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> SFSafariViewController {
        SFSafariViewController(url: url)
    }

    func updateUIViewController(_ controller: SFSafariViewController, context: Context) {}
}

/// Progress on MyAnimeList and AniList for a title, opened from the tracker button of its page.
struct MangaTrackingSheet: View {
    let manga: Manga

    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var linkingService: TrackerService?

    var body: some View {
        NavigationStack {
            List {
                ForEach(TrackerService.allCases) { service in
                    let link = store.trackerLink(for: manga, service: service)
                    HStack(spacing: 12) {
                        Image(systemName: service.symbol)
                            .foregroundStyle(.tint)
                            .frame(width: 24)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(service.title)
                            Text(link?.summary ?? (store.trackers.isSignedIn(service) ? "Not linked" : "Sign in to track progress"))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                        }
                        Spacer(minLength: 8)
                        Button(link == nil ? "Link" : "Manage") {
                            linkingService = service
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.regular)
                        .frame(minHeight: 44)
                    }
                    .frame(minHeight: 44)
                }
            }
            .navigationTitle("Tracking")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .sheet(item: $linkingService) { service in
                TrackerLinkView(manga: manga, service: service)
            }
        }
        .presentationDetents([.medium])
    }
}
