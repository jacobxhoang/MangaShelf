//
//  SourceFilter.swift
//  MangaShelf
//
//  One of a source's search filters, the same shape Mihon's Filter list has:
//  a header, a choice, a text field, a checkbox, a three-way toggle or a sort.
//  The app shows them, the user picks values, and the list goes back to the
//  source with the search.
//

import Foundation

struct SourceFilter: Codable, Hashable, Sendable {
    /// header, separator, select, text, checkbox, tristate, sort or group.
    var type: String
    var name: String
    var values: [String] = []
    /// The chosen entry of `values` (a tristate uses 0 ignored, 1 included, 2 excluded).
    var index: Int? = nil
    var text: String? = nil
    /// A checkbox's state; for a sort, whether it is ascending.
    var checked: Bool? = nil
    var children: [SourceFilter] = []

    /// Rows that show something but take no input.
    var isDecoration: Bool { type == "header" || type == "separator" }

    /// A filter the user can change, so a source with only headers shows no filter button.
    var isEditable: Bool { !isDecoration }

    private enum CodingKeys: String, CodingKey {
        case type, name, values, index, text, checked, children
    }

    init(type: String, name: String, values: [String] = [], index: Int? = nil,
         text: String? = nil, checked: Bool? = nil, children: [SourceFilter] = []) {
        self.type = type
        self.name = name
        self.values = values
        self.index = index
        self.text = text
        self.checked = checked
        self.children = children
    }

    /// Read key by key: a filter list arrives from a source that leaves out whatever is at its
    /// default, so every key but the name may be missing.
    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        type = try container.decodeIfPresent(String.self, forKey: .type) ?? "header"
        name = try container.decodeIfPresent(String.self, forKey: .name) ?? ""
        values = try container.decodeIfPresent([String].self, forKey: .values) ?? []
        index = try container.decodeIfPresent(Int.self, forKey: .index)
        text = try container.decodeIfPresent(String.self, forKey: .text)
        checked = try container.decodeIfPresent(Bool.self, forKey: .checked)
        children = try container.decodeIfPresent([SourceFilter].self, forKey: .children) ?? []
    }
}

extension Array where Element == SourceFilter {
    /// Whether anything in the list can be changed, groups included.
    var hasEditableFilters: Bool {
        contains { filter in
            filter.isEditable || filter.children.hasEditableFilters
        }
    }
}
