//
//  ExtensionLanguage.swift
//  Tachidoku
//
//  The language tags Mihon extension indexes carry: one code like "en", a
//  multi-language marker like "all", or several codes at once.
//

import Foundation

enum ExtensionLanguage {
    /// Which languages a repository list shows.
    enum Filter: Hashable {
        /// The device's own language, alongside extensions made for every language.
        case preferred
        case all
        case language(String)
    }

    /// The base language of a tag: "en" from "en-GB", "zh" from "zh-Hans-CN".
    static func baseCode(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return trimmed
            .split(whereSeparator: { $0 == "-" || $0 == "_" })
            .first
            .map(String.init) ?? ""
    }

    /// The device's default language code, from the system's preferred list.
    static func defaultCode(preferred: [String] = Locale.preferredLanguages) -> String {
        for tag in preferred {
            let code = baseCode(tag)
            if !code.isEmpty, code != "all", code != "multi" {
                return code
            }
        }
        return "en"
    }

    private static let cacheLock = NSLock()
    private static var tokenCache: [String: [String]] = [:]

    /// The codes an index's language field names, normalized and in order. A repository lists
    /// thousands of extensions under a handful of language tags, so the split is kept.
    static func tokens(_ language: String) -> [String] {
        cacheLock.lock()
        if let cached = tokenCache[language] {
            cacheLock.unlock()
            return cached
        }
        cacheLock.unlock()

        let computed = language
            .split(whereSeparator: { ",;/|+".contains($0) || $0 == " " || $0 == "\t" })
            .map { baseCode(String($0)) }
            .filter { !$0.isEmpty }

        cacheLock.lock()
        tokenCache[language] = computed
        cacheLock.unlock()
        return computed
    }

    private static func isMulti(_ code: String) -> Bool {
        code == "all" || code == "multi" || code == "multilingual"
    }

    /// Whether the extension covers more than one language: "all", "multi",
    /// or several codes named together.
    static func isMultiLanguage(_ language: String) -> Bool {
        let codes = tokens(language)
        guard let first = codes.first else { return false }
        if codes.count > 1 { return true }
        return isMulti(first)
    }

    /// The single language an extension is made for, or nothing when it is
    /// multi-language or leaves the field blank.
    static func specificCodes(_ language: String) -> [String] {
        let codes = tokens(language)
        guard codes.count == 1, let only = codes.first, !isMulti(only) else { return [] }
        return codes
    }

    /// Whether an extension with this language field belongs in a list for `code`.
    static func matches(_ language: String, code: String) -> Bool {
        let codes = tokens(language)
        // An index that names no language is never hidden by the filter.
        guard !codes.isEmpty else { return true }
        if codes.count > 1 { return true }
        let only = codes[0]
        if isMulti(only) { return true }
        return only == baseCode(code)
    }

    /// A language code as a readable name, in the device's language.
    static func name(_ code: String) -> String {
        let base = baseCode(code)
        guard !base.isEmpty else { return "" }
        if let name = Locale.current.localizedString(forLanguageCode: base), !name.isEmpty {
            return name.prefix(1).uppercased() + name.dropFirst()
        }
        return base.uppercased()
    }
}
