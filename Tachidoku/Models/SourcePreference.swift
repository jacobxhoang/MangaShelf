//
//  SourcePreference.swift
//  Tachidoku
//
//  One of a source's settings: Mihon's ConfigurableSource and Aniyomi's ConfigurableAnimeSource
//  preference screens, as the host describes each entry (PreferenceDto).
//

import Foundation

struct SourcePreference: Codable, Hashable, Sendable, Identifiable {
    /// list, multiSelect, switch, checkbox or text.
    let type: String
    let key: String
    let title: String
    let summary: String?
    let enabled: Bool?
    let entries: [String]
    let entryValues: [String]
    let value: String?
    let checked: Bool?
    let values: [String]

    var id: String { key }
    var isEnabled: Bool { enabled ?? true }

    private enum CodingKeys: String, CodingKey {
        case type, key, title, summary, enabled, entries, entryValues, value, checked, values
    }

    init(
        type: String,
        key: String,
        title: String,
        summary: String? = nil,
        enabled: Bool? = nil,
        entries: [String] = [],
        entryValues: [String] = [],
        value: String? = nil,
        checked: Bool? = nil,
        values: [String] = []
    ) {
        self.type = type
        self.key = key
        self.title = title
        self.summary = summary
        self.enabled = enabled
        self.entries = entries
        self.entryValues = entryValues
        self.value = value
        self.checked = checked
        self.values = values
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        key = try container.decode(String.self, forKey: .key)
        type = try container.decodeIfPresent(String.self, forKey: .type) ?? "text"
        title = try container.decodeIfPresent(String.self, forKey: .title) ?? key
        summary = try container.decodeIfPresent(String.self, forKey: .summary)
        enabled = try container.decodeIfPresent(Bool.self, forKey: .enabled)
        entries = try container.decodeIfPresent([String].self, forKey: .entries) ?? []
        entryValues = try container.decodeIfPresent([String].self, forKey: .entryValues) ?? []
        value = try container.decodeIfPresent(String.self, forKey: .value)
        checked = try container.decodeIfPresent(Bool.self, forKey: .checked)
        values = try container.decodeIfPresent([String].self, forKey: .values) ?? []
    }

    /// The entry values of a list setting, paired with their labels. A setting that leaves its
    /// values out uses its labels as values.
    var options: [(label: String, value: String)] {
        entries.enumerated().map { index, label in
            (label, entryValues.indices.contains(index) ? entryValues[index] : label)
        }
    }

    /// The choice a list setting shows, defaulting to the first entry.
    var selectedValue: String {
        if let value { return value }
        return options.first?.value ?? ""
    }
}
