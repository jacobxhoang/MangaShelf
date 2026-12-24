//
//  YearRecapView.swift
//  Yomu
//
//  A year of reading at a glance: time read by month, the days and streaks behind it,
//  and the titles opened most that year.
//

import SwiftUI
import UIKit

struct YearRecapView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    @State private var selectedYear = Calendar.current.component(.year, from: Date())

    private let calendar = Calendar.current

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.section) {
                yearPicker

                if hasReading {
                    summaryCard
                    chartCard(monthlySeconds)
                    if !mostRead.isEmpty {
                        mostReadCard(mostRead)
                    }
                } else {
                    emptyState
                }
            }
            .padding(Space.edge)
            .frame(maxWidth: 640)
            .frame(maxWidth: .infinity)
        }
        .background(ScreenBackground())
        .navigationTitle("Year in Reading")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: years) { _, list in
            if !list.contains(selectedYear), let first = list.first {
                selectedYear = first
            }
        }
    }

    // MARK: - Year

    private var currentYear: Int { calendar.component(.year, from: Date()) }
    private var currentMonth: Int { calendar.component(.month, from: Date()) }

    private var years: [Int] {
        var found: Set<Int> = [currentYear]
        for key in store.readingTime.days.keys {
            if let year = Int(key.prefix(4)), year <= currentYear {
                found.insert(year)
            }
        }
        return found.sorted(by: >)
    }

    private var yearPicker: some View {
        HStack(alignment: .center) {
            Menu {
                ForEach(years, id: \.self) { year in
                    Button {
                        selectedYear = year
                    } label: {
                        if year == selectedYear {
                            Label(String(year), systemImage: "checkmark")
                        } else {
                            Text(String(year))
                        }
                    }
                }
            } label: {
                HStack(alignment: .firstTextBaseline, spacing: Space.tight) {
                    Text(String(selectedYear))
                        .font(.system(size: 38, weight: .bold, design: .serif))
                        .monospacedDigit()
                        .foregroundStyle(Palette.ink)
                    Image(systemName: "chevron.down")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(Palette.accent)
                }
                .contentShape(Rectangle())
            }
            .accessibilityLabel("Year")
            .accessibilityValue(String(selectedYear))

            Spacer(minLength: 0)

            IconBadge(systemName: "trophy", size: 42)
        }
    }

    // MARK: - What the year holds

    private var yearDays: [String: Double] {
        let prefix = String(format: "%04d-", selectedYear)
        return store.readingTime.days.filter { $0.key.hasPrefix(prefix) }
    }

    private var totalSeconds: Double {
        yearDays.values.reduce(0, +)
    }

    private var daysRead: Int {
        yearDays.values.filter { $0 >= 60 }.count
    }

    private var longestStreak: Int {
        var dates: [Date] = []
        for (key, seconds) in yearDays where seconds >= 60 {
            if let date = ReadingTime.date(from: key) {
                dates.append(calendar.startOfDay(for: date))
            }
        }
        dates.sort()

        var best = 0
        var run = 0
        var previous: Date?
        for date in dates {
            if let last = previous {
                let gap = calendar.dateComponents([.day], from: last, to: date).day ?? 0
                if gap == 0 { continue }
                run = gap == 1 ? run + 1 : 1
            } else {
                run = 1
            }
            best = max(best, run)
            previous = date
        }
        return best
    }

    private var historyEntries: [HistoryEntry] {
        store.history.filter { calendar.component(.year, from: $0.date) == selectedYear }
    }

    private var chaptersOpened: Int {
        historyEntries.count
    }

    private var hasReading: Bool {
        totalSeconds > 0 || chaptersOpened > 0
    }

    private var monthlySeconds: [Double] {
        var values = [Double](repeating: 0, count: 12)
        for (key, seconds) in yearDays {
            let parts = key.split(separator: "-")
            guard parts.count == 3,
                  let month = Int(parts[1]),
                  (1...12).contains(month)
            else { continue }
            values[month - 1] += seconds
        }
        return values
    }

    private struct TitleCount: Identifiable {
        let manga: Manga
        let count: Int

        var id: String { manga.id }
    }

    private var mostRead: [TitleCount] {
        var counts: [String: TitleCount] = [:]
        for entry in historyEntries {
            if let existing = counts[entry.manga.id] {
                counts[entry.manga.id] = TitleCount(manga: existing.manga, count: existing.count + 1)
            } else {
                counts[entry.manga.id] = TitleCount(manga: entry.manga, count: 1)
            }
        }
        return counts.values
            .sorted { left, right in
                left.count == right.count
                    ? left.manga.title.localizedStandardCompare(right.manga.title) == .orderedAscending
                    : left.count > right.count
            }
            .prefix(5)
            .map { $0 }
    }

    // MARK: - Cards

    private var summaryCard: some View {
        Panel(padding: 18) {
            VStack(alignment: .leading, spacing: Space.edge) {
                VStack(alignment: .leading, spacing: 3) {
                    Eyebrow("Time read")
                    Text(ReadingTime.formatted(totalSeconds))
                        .font(.system(size: 40, weight: .bold, design: .serif))
                        .monospacedDigit()
                        .foregroundStyle(Palette.ink)
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                }

                HStack(spacing: Space.snug) {
                    StatTile(value: "\(daysRead)", label: "Days read")
                    StatTile(value: "\(longestStreak)", label: "Longest streak")
                    StatTile(value: "\(chaptersOpened)", label: "Chapters opened")
                }
            }
        }
    }

    private func chartCard(_ values: [Double]) -> some View {
        let peak = values.max() ?? 0
        return Panel(padding: 18) {
            VStack(alignment: .leading, spacing: Space.snug) {
                Text("Time read by month")
                    .font(TypeScale.cardTitle)
                    .foregroundStyle(Palette.ink)

                HStack(alignment: .bottom, spacing: 6) {
                    ForEach(values.indices, id: \.self) { index in
                        monthColumn(index: index, value: values[index], peak: peak)
                    }
                }
            }
        }
    }

    private func monthColumn(index: Int, value: Double, peak: Double) -> some View {
        let highlighted = selectedYear == currentYear && index == currentMonth - 1
        let height = Self.barHeight(value: value, peak: peak)
        return VStack(spacing: 6) {
            VStack(spacing: 0) {
                Spacer(minLength: 0)
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(highlighted ? Palette.amber : Palette.amber.opacity(0.35))
                    .frame(height: height)
            }
            .frame(height: 110)

            Text(Self.monthInitials[index])
                .font(.caption2.weight(highlighted ? .bold : .regular))
                .foregroundStyle(highlighted ? Palette.accent : Palette.muted)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(Self.monthNames[index]), \(ReadingTime.formatted(value))")
    }

    private static func barHeight(value: Double, peak: Double) -> CGFloat {
        let maximum: CGFloat = 110
        guard peak > 0, value > 0 else { return 4 }
        return max(CGFloat(value / peak) * maximum, 4)
    }

    private static let monthNames: [String] = {
        let formatter = DateFormatter()
        formatter.locale = .current
        let names = formatter.monthSymbols ?? []
        return names.count == 12
            ? names
            : ["January", "February", "March", "April", "May", "June",
               "July", "August", "September", "October", "November", "December"]
    }()

    private static let monthInitials: [String] = monthNames.map { String($0.prefix(1)) }

    private func mostReadCard(_ items: [TitleCount]) -> some View {
        Panel(padding: 18) {
            VStack(alignment: .leading, spacing: Space.snug) {
                Text("Most read this year")
                    .font(TypeScale.cardTitle)
                    .foregroundStyle(Palette.ink)

                VStack(spacing: 0) {
                    ForEach(items.indices, id: \.self) { index in
                        mostReadRow(items[index])
                        if index < items.count - 1 { RowDivider(inset: 52) }
                    }
                }
            }
        }
    }

    private func mostReadRow(_ item: TitleCount) -> some View {
        NavigationLink {
            MangaDetailView(manga: item.manga)
        } label: {
            HStack(spacing: Space.snug) {
                MangaCover(manga: item.manga, source: store.source(id: item.manga.sourceID))
                    .frame(width: 40)

                VStack(alignment: .leading, spacing: 2) {
                    Text(item.manga.title)
                        .font(.system(size: 15, weight: .semibold, design: .serif))
                        .foregroundStyle(Palette.ink)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    Text(item.count == 1 ? "1 chapter opened" : "\(item.count) chapters opened")
                        .font(.caption)
                        .foregroundStyle(Palette.muted)
                }

                Spacer(minLength: Space.tight)

                RowChevron()
            }
            .padding(.vertical, 8)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressedButtonStyle())
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(item.manga.title), \(item.count) chapters opened")
    }

    private var emptyState: some View {
        Panel(padding: 4) {
            EmptyStateView(
                icon: "book.closed",
                title: "No reading in \(String(selectedYear))",
                message: "Start a chapter and the time you read, your monthly chart and your most-read titles for the year show up here. Your daily reading time stays in Statistics.",
                actionTitle: "Back to Statistics",
                action: { dismiss() }
            )
        }
    }
}

#Preview {
    NavigationStack {
        YearRecapView()
            .environment(AppStore())
    }
}
