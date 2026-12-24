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
        .background(Color(uiColor: .systemGroupedBackground).ignoresSafeArea())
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
                        .font(.system(size: 34, weight: .bold, design: .rounded))
                        .monospacedDigit()
                    Image(systemName: "chevron.down")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
                .foregroundStyle(.primary)
                .contentShape(Rectangle())
            }
            .accessibilityLabel("Year")
            .accessibilityValue(String(selectedYear))

            Spacer(minLength: 0)

            Image(systemName: "trophy")
                .font(.title2)
                .foregroundStyle(Color.accentColor)
                .accessibilityHidden(true)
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

    private var cardBackground: some View {
        RoundedRectangle(cornerRadius: 20, style: .continuous)
            .fill(Color(uiColor: .secondarySystemGroupedBackground))
    }

    private var summaryCard: some View {
        VStack(alignment: .leading, spacing: Space.edge) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Time read")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                Text(ReadingTime.formatted(totalSeconds))
                    .font(.system(size: 38, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
            }

            HStack(spacing: Space.snug) {
                statTile(value: "\(daysRead)", label: "Days read")
                statTile(value: "\(longestStreak)", label: "Longest streak")
                statTile(value: "\(chaptersOpened)", label: "Chapters opened")
            }
        }
        .padding(Space.edge)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(cardBackground)
    }

    private func statTile(value: String, label: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value)
                .font(.title3.weight(.semibold))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            Text(label)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .minimumScaleFactor(0.8)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(Space.snug)
        .background(
            Color(uiColor: .tertiarySystemGroupedBackground),
            in: RoundedRectangle(cornerRadius: 14, style: .continuous)
        )
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(label): \(value)")
    }

    private func chartCard(_ values: [Double]) -> some View {
        let peak = values.max() ?? 0
        return VStack(alignment: .leading, spacing: Space.snug) {
            Text("Time read by month")
                .font(.headline)

            HStack(alignment: .bottom, spacing: 6) {
                ForEach(values.indices, id: \.self) { index in
                    monthColumn(index: index, value: values[index], peak: peak)
                }
            }
        }
        .padding(Space.edge)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(cardBackground)
    }

    private func monthColumn(index: Int, value: Double, peak: Double) -> some View {
        let highlighted = selectedYear == currentYear && index == currentMonth - 1
        let height = Self.barHeight(value: value, peak: peak)
        return VStack(spacing: 6) {
            VStack(spacing: 0) {
                Spacer(minLength: 0)
                RoundedRectangle(cornerRadius: 3, style: .continuous)
                    .fill(highlighted ? Color.accentColor : Color.accentColor.opacity(0.35))
                    .frame(height: height)
            }
            .frame(height: 110)

            Text(Self.monthInitials[index])
                .font(.caption2.weight(highlighted ? .semibold : .regular))
                .foregroundStyle(highlighted ? Color.accentColor : Color.secondary)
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
        VStack(alignment: .leading, spacing: Space.snug) {
            Text("Most read this year")
                .font(.headline)

            VStack(spacing: 0) {
                ForEach(items.indices, id: \.self) { index in
                    mostReadRow(items[index])
                    if index < items.count - 1 { Divider() }
                }
            }
        }
        .padding(Space.edge)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(cardBackground)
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
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.primary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    Text(item.count == 1 ? "1 chapter opened" : "\(item.count) chapters opened")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer(minLength: Space.tight)

                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
            .padding(.vertical, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressedButtonStyle())
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(item.manga.title), \(item.count) chapters opened")
    }

    private var emptyState: some View {
        VStack(spacing: Space.snug) {
            Image(systemName: "book.closed")
                .font(.system(size: 34, weight: .semibold))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)

            Text("No reading in \(String(selectedYear))")
                .font(.headline)

            Text("Start a chapter and the time you read, your monthly chart and your most-read titles for the year show up here. Your daily reading time stays in Statistics.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)

            Button("Back to Statistics") {
                dismiss()
            }
            .buttonStyle(.bordered)
            .padding(.top, Space.tight)
        }
        .frame(maxWidth: .infinity)
        .padding(Space.section)
        .background(cardBackground)
    }
}

#Preview {
    NavigationStack {
        YearRecapView()
            .environment(AppStore())
    }
}
