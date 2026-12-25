//
//  StandInsJsoup.swift
//  Yomu
//
//  jsoup as an extension calls it: the HTML is parsed into a tree here, and
//  the selectors an extension writes are answered against that tree.
//

import Foundation

// MARK: - The tree

final class HtmlNode {
    let tag: String
    var attributes: [(String, String)] = []
    var children: [HtmlNode] = []
    weak var parent: HtmlNode?
    var textValue: String?
    var isData = false
    var baseUri: String?

    init(tag: String, text: String? = nil) {
        self.tag = tag
        textValue = text
    }
    var documentBase: String {
        var node: HtmlNode? = self
        while let current = node {
            if let baseUri = current.baseUri { return baseUri }
            node = current.parent
        }
        return ""
    }

    func attribute(_ name: String) -> String? {
        attributes.first { $0.0.caseInsensitiveCompare(name) == .orderedSame }?.1
    }

    var elementChildren: [HtmlNode] {
        children.filter { $0.textValue == nil }
    }

    /// A copy of this node and everything under it, for `Element.clone()`.
    func copied() -> HtmlNode {
        let node = HtmlNode(tag: tag, text: textValue)
        node.attributes = attributes
        node.isData = isData
        node.baseUri = baseUri
        node.children = children.map { child in
            let copy = child.copied()
            copy.parent = node
            return copy
        }
        return node
    }

    /// The text of this node and everything under it, whitespace collapsed.
    var text: String {
        var pieces: [String] = []
        collectText(into: &pieces)
        let joined = pieces.joined(separator: " ")
        let collapsed = joined.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        return collapsed
    }

    var ownText: String {
        children.compactMap { child in
            guard let value = child.textValue, !child.isData else { return nil }
            return value
        }
        .joined(separator: " ")
        .split(whereSeparator: { $0.isWhitespace })
        .joined(separator: " ")
    }

    private func collectText(into pieces: inout [String]) {
        if let value = textValue {
            if !isData { pieces.append(value) }
            return
        }
        for child in children {
            child.collectText(into: &pieces)
        }
    }

    var outerHTML: String {
        if let value = textValue {
            return value
        }
        var text = "<\(tag)"
        for (name, value) in attributes {
            text += " \(name)=\"\(value)\""
        }
        text += ">"
        for child in children {
            text += child.outerHTML
        }
        if tag != "#document" {
            text += "</\(tag)>"
        }
        return text
    }

    var innerHTML: String {
        children.map(\.outerHTML).joined()
    }
}

// MARK: - Parsing

enum HtmlParser {
    private static let voidTags: Set<String> = [
        "area", "base", "br", "col", "embed", "hr", "img", "input",
        "link", "meta", "param", "source", "track", "wbr",
    ]

    private static let rawTags: Set<String> = ["script", "style"]

    static func parse(_ html: String) -> HtmlNode {
        let root = HtmlNode(tag: "#document")
        var stack: [HtmlNode] = [root]
        var index = html.startIndex
        var rawTag: String?

        while index < html.endIndex {
            if let tag = rawTag,
               let end = html.range(of: "</\(tag)", options: .caseInsensitive, range: index..<html.endIndex) {
                let data = String(html[index..<end.lowerBound])
                if !data.isEmpty {
                    let node = HtmlNode(tag: "#text", text: decodeEntities(data))
                    node.isData = true
                    node.parent = stack.last
                    stack.last?.children.append(node)
                }
                index = end.lowerBound
                rawTag = nil
                continue
            }

            let character = html[index]
            if character == "<" {
                guard let close = html[index...].firstIndex(of: ">") else { break }
                let body = String(html[html.index(after: index)..<close])
                index = html.index(after: close)

                if body.hasPrefix("!") || body.hasPrefix("?") {
                    continue
                }

                if body.hasPrefix("/") {
                    let name = body.dropFirst().trimmingCharacters(in: .whitespaces).lowercased()
                    if let position = stack.lastIndex(where: { $0.tag == name }) , position > 0 {
                        stack.removeSubrange(position...)
                    }
                    continue
                }

                var text = body
                let selfClosing = text.hasSuffix("/")
                if selfClosing { text.removeLast() }

                let name = text.prefix { !$0.isWhitespace }.lowercased()
                if name.isEmpty { continue }
                let attributes = parseAttributes(String(text.dropFirst(name.count)))

                // A table's rows sit in an implicit tbody, as jsoup builds them:
                // the markup leaves it out, the tree keeps it.
                if name == "tr", stack.last?.tag == "table" {
                    let tbody = HtmlNode(tag: "tbody")
                    tbody.parent = stack.last
                    stack.last?.children.append(tbody)
                    stack.append(tbody)
                }

                let node = HtmlNode(tag: name)
                node.attributes = attributes
                node.parent = stack.last
                stack.last?.children.append(node)

                if !selfClosing && !voidTags.contains(name) {
                    stack.append(node)
                    if rawTags.contains(name) { rawTag = name }
                }
            } else {
                let next = html[index...].firstIndex(of: "<") ?? html.endIndex
                let text = String(html[index..<next])
                if !text.isEmpty {
                    let node = HtmlNode(tag: "#text", text: decodeEntities(text))
                    node.parent = stack.last
                    stack.last?.children.append(node)
                }
                index = next
            }
        }

        return root
    }

    private static func parseAttributes(_ text: String) -> [(String, String)] {
        var attributes: [(String, String)] = []
        var index = text.startIndex

        while index < text.endIndex {
            while index < text.endIndex, text[index].isWhitespace { index = text.index(after: index) }
            guard index < text.endIndex else { break }

            let nameStart = index
            while index < text.endIndex, !text[index].isWhitespace, text[index] != "=" {
                index = text.index(after: index)
            }
            let name = String(text[nameStart..<index]).lowercased()

            while index < text.endIndex, text[index].isWhitespace { index = text.index(after: index) }
            if index < text.endIndex, text[index] == "=" {
                index = text.index(after: index)
                while index < text.endIndex, text[index].isWhitespace { index = text.index(after: index) }

                var value = ""
                if index < text.endIndex, text[index] == "\"" || text[index] == "'" {
                    let quote = text[index]
                    index = text.index(after: index)
                    let valueStart = index
                    while index < text.endIndex, text[index] != quote { index = text.index(after: index) }
                    value = String(text[valueStart..<index])
                    if index < text.endIndex { index = text.index(after: index) }
                } else {
                    let valueStart = index
                    while index < text.endIndex, !text[index].isWhitespace { index = text.index(after: index) }
                    value = String(text[valueStart..<index])
                }

                if !name.isEmpty { attributes.append((name, decodeEntities(value))) }
            } else if !name.isEmpty {
                attributes.append((name, ""))
            }
        }

        return attributes
    }

    static func decodeEntities(_ text: String) -> String {
        guard text.contains("&") else { return text }
        var result = ""
        var index = text.startIndex

        while index < text.endIndex {
            if text[index] == "&", let end = text[index...].firstIndex(of: ";"), text.distance(from: index, to: end) <= 10 {
                let entity = String(text[text.index(after: index)..<end])
                if let decoded = decode(entity) {
                    result += decoded
                    index = text.index(after: end)
                    continue
                }
            }
            result.append(text[index])
            index = text.index(after: index)
        }

        return result
    }

    private static func decode(_ entity: String) -> String? {
        switch entity.lowercased() {
        case "amp": return "&"
        case "lt": return "<"
        case "gt": return ">"
        case "quot": return "\""
        case "apos": return "'"
        case "nbsp": return "\u{00A0}"
        case "hellip": return "…"
        case "mdash": return "—"
        case "ndash": return "–"
        default:
            if entity.hasPrefix("#x") || entity.hasPrefix("#X") {
                guard let value = UInt32(entity.dropFirst(2), radix: 16),
                      let scalar = Unicode.Scalar(value)
                else { return nil }
                return String(scalar)
            }
            if entity.hasPrefix("#"), let value = UInt32(entity.dropFirst()), let scalar = Unicode.Scalar(value) {
                return String(scalar)
            }
            return nil
        }
    }
}

// MARK: - Selectors

/// A jsoup Evaluator an extension built itself: only the tag test, which is
/// what a `Evaluator.Tag` asks.
final class NativeEvaluator {
    let tag: String

    init(tag: String) {
        self.tag = tag
    }
}

enum CssSelector {
    struct Step {
        let compound: String
        let combinator: Character
    }

    static func groups(_ selector: String) -> [[Step]] {
        splitTopLevel(selector, on: ",").map { steps($0) }
    }

    private static func steps(_ selector: String) -> [Step] {
        var steps: [Step] = []
        var index = selector.startIndex
        var combinator: Character = " "

        while index < selector.endIndex {
            while index < selector.endIndex, selector[index].isWhitespace { index = selector.index(after: index) }
            guard index < selector.endIndex else { break }

            if selector[index] == ">" || selector[index] == "+" || selector[index] == "~" {
                combinator = selector[index]
                index = selector.index(after: index)
                continue
            }

            let start = index
            var depth = 0
            while index < selector.endIndex {
                let character = selector[index]
                if character == "[" || character == "(" { depth += 1 }
                if character == "]" || character == ")" { depth -= 1 }
                if depth == 0, character.isWhitespace || character == ">" || character == "+" || character == "~" {
                    break
                }
                index = selector.index(after: index)
            }

            let compound = String(selector[start..<index])
            if !compound.isEmpty {
                steps.append(Step(compound: compound, combinator: steps.isEmpty ? " " : combinator))
                combinator = " "
            }
        }

        return steps
    }

    private static func splitTopLevel(_ text: String, on separator: Character) -> [String] {
        var pieces: [String] = []
        var current = ""
        var depth = 0

        for character in text {
            if character == "[" || character == "(" { depth += 1 }
            if character == "]" || character == ")" { depth -= 1 }
            if character == separator, depth == 0 {
                pieces.append(current)
                current = ""
            } else {
                current.append(character)
            }
        }
        pieces.append(current)
        return pieces.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    }

    static func select(_ root: HtmlNode, _ selector: String) -> [HtmlNode] {
        let groups = groups(selector)
        var results: [HtmlNode] = []
        var seen = Set<ObjectIdentifier>()

        walk(root) { node in
            guard node.textValue == nil else { return }
            for group in groups where matches(node: node, steps: group, index: group.count - 1) {
                if seen.insert(ObjectIdentifier(node)).inserted {
                    results.append(node)
                }
                break
            }
        }

        return results
    }

    static func first(_ root: HtmlNode, _ selector: String) -> HtmlNode? {
        select(root, selector).first
    }

    /// Whether this element itself — not its children — is picked by the selector.
    static func matches(_ node: HtmlNode, _ selector: String) -> Bool {
        let groups = groups(selector)
        return groups.contains { group in
            matches(node: node, steps: group, index: group.count - 1)
        }
    }

    private static func walk(_ node: HtmlNode, _ body: (HtmlNode) -> Void) {
        for child in node.children {
            body(child)
            walk(child, body)
        }
    }

    private static func matches(node: HtmlNode, steps: [Step], index: Int) -> Bool {
        guard index >= 0, node.textValue == nil else { return false }
        guard matches(compound: steps[index].compound, node: node) else { return false }
        if index == 0 { return true }

        switch steps[index].combinator {
        case ">":
            guard let parent = node.parent else { return false }
            return matches(node: parent, steps: steps, index: index - 1)
        case "+":
            guard let sibling = previousElement(of: node) else { return false }
            return matches(node: sibling, steps: steps, index: index - 1)
        case "~":
            var sibling = previousElement(of: node)
            while let current = sibling {
                if matches(node: current, steps: steps, index: index - 1) { return true }
                sibling = previousElement(of: current)
            }
            return false
        default:
            var ancestor = node.parent
            while let current = ancestor {
                if matches(node: current, steps: steps, index: index - 1) { return true }
                ancestor = current.parent
            }
            return false
        }
    }

    private static func previousElement(of node: HtmlNode) -> HtmlNode? {
        guard let parent = node.parent,
              let position = parent.children.firstIndex(where: { $0 === node }),
              position > 0
        else { return nil }
        var index = position - 1
        while index >= 0 {
            if parent.children[index].textValue == nil { return parent.children[index] }
            if index == 0 { return nil }
            index -= 1
        }
        return nil
    }

    /// Where a name in a compound selector ends: a separator that is not escaped
    /// by a backslash ends it, so a class name with a dot (`top-1\.5`) stays whole.
    private static func nameEnd(
        in text: String,
        from start: String.Index,
        stoppingAt separators: [Character]
    ) -> String.Index {
        var index = start
        while index < text.endIndex {
            let character = text[index]
            if character == "\\" {
                index = text.index(after: index)
                if index < text.endIndex { index = text.index(after: index) }
                continue
            }
            if separators.contains(character) { break }
            index = text.index(after: index)
        }
        return index
    }

    /// A class, id or tag name as CSS writes it: a backslash escapes the next
    /// character (`top-1\.5`), or its hex code point, as jsoup reads it.
    private static func unescaped(_ text: String) -> String {
        guard text.contains("\\") else { return text }
        var result = ""
        var index = text.startIndex
        while index < text.endIndex {
            let character = text[index]
            if character != "\\" {
                result.append(character)
                index = text.index(after: index)
                continue
            }
            let escaped = text.index(after: index)
            guard escaped < text.endIndex else { break }
            if text[escaped].isHexDigit {
                var end = escaped
                var hex = ""
                while end < text.endIndex, hex.count < 6, text[end].isHexDigit {
                    hex.append(text[end])
                    end = text.index(after: end)
                }
                if end < text.endIndex, text[end] == " " { end = text.index(after: end) }
                if let value = UInt32(hex, radix: 16), let scalar = UnicodeScalar(value) {
                    result.append(Character(scalar))
                }
                index = end
            } else {
                result.append(text[escaped])
                index = text.index(after: escaped)
            }
        }
        return result
    }

    private static func matches(compound: String, node: HtmlNode) -> Bool {
        var text = compound
        var index = text.startIndex

        while index < text.endIndex {
            let character = text[index]

            if character == "*" {
                index = text.index(after: index)
                continue
            }

            if character == "." {
                let start = text.index(after: index)
                let end = nameEnd(in: text, from: start, stoppingAt: [".", "#", "[", ":"])
                let name = unescaped(String(text[start..<end]))
                let classes = (node.attribute("class") ?? "").split(separator: " ").map(String.init)
                if !classes.contains(name) { return false }
                index = end
                continue
            }

            if character == "#" {
                let start = text.index(after: index)
                let end = nameEnd(in: text, from: start, stoppingAt: [".", "#", "[", ":"])
                if node.attribute("id") != unescaped(String(text[start..<end])) { return false }
                index = end
                continue
            }

            if character == "[" {
                guard let close = text[index...].firstIndex(of: "]") else { return false }
                let body = String(text[text.index(after: index)..<close])
                if !matches(attribute: body, node: node) { return false }
                index = text.index(after: close)
                continue
            }

            if character == ":" {
                let start = text.index(after: index)
                var end = start
                while end < text.endIndex,
                      text[end] != ":", text[end] != ".", text[end] != "#",
                      text[end] != "[", text[end] != "(" {
                    end = text.index(after: end)
                }
                let name = String(text[start..<end]).lowercased()
                var argument: String?
                var next = end
                if next < text.endIndex, text[next] == "(" {
                    var depth = 0
                    let argumentStart = text.index(after: next)
                    var cursor = next
                    while cursor < text.endIndex {
                        if text[cursor] == "(" { depth += 1 }
                        if text[cursor] == ")" { depth -= 1 }
                        if depth == 0 { break }
                        cursor = text.index(after: cursor)
                    }
                    argument = String(text[argumentStart..<cursor])
                    next = cursor < text.endIndex ? text.index(after: cursor) : cursor
                }
                if !matches(pseudo: name, argument: argument, node: node) { return false }
                index = next
                continue
            }

            // A tag name.
            let start = index
            index = nameEnd(in: text, from: index, stoppingAt: [".", "#", "[", ":"])
            let name = unescaped(String(text[start..<index])).lowercased()
            if !name.isEmpty, node.tag != name { return false }
        }

        return true
    }

    private static func matches(attribute: String, node: HtmlNode) -> Bool {
        let operators = ["^=", "$=", "*=", "~=", "!=", "="]
        for symbol in operators {
            if let range = attribute.range(of: symbol) {
                let name = String(attribute[..<range.lowerBound]).trimmingCharacters(in: .whitespaces)
                var value = String(attribute[range.upperBound...]).trimmingCharacters(in: .whitespaces)
                // A trailing `i` asks for a case-insensitive match, as jsoup reads it.
                var insensitive = false
                if value.hasSuffix(" i") || value.hasSuffix(" I") {
                    insensitive = true
                    value = String(value.dropLast(2)).trimmingCharacters(in: .whitespaces)
                }
                if value.count >= 2,
                   (value.hasPrefix("\"") && value.hasSuffix("\"")) || (value.hasPrefix("'") && value.hasSuffix("'")) {
                    value = String(value.dropFirst().dropLast())
                }
                guard let actual = node.attribute(name) else { return symbol == "!=" }
                let lhs = insensitive ? actual.lowercased() : actual
                let rhs = insensitive ? value.lowercased() : value
                switch symbol {
                case "=": return lhs == rhs
                case "!=": return lhs != rhs
                case "^=": return lhs.hasPrefix(rhs)
                case "$=": return lhs.hasSuffix(rhs)
                case "*=": return lhs.contains(rhs)
                default:
                    // jsoup reads ~= as a regular expression, not CSS's word match.
                    // Extensions rely on that to find e.g. "scroll" inside a script blob.
                    guard let expression = try? NSRegularExpression(pattern: value) else {
                        return actual.contains(value)
                    }
                    let range = NSRange(actual.startIndex..<actual.endIndex, in: actual)
                    return expression.firstMatch(in: actual, range: range) != nil
                }
            }
        }
        return node.attribute(attribute.trimmingCharacters(in: .whitespaces)) != nil
    }

    private static func matches(pseudo name: String, argument: String?, node: HtmlNode) -> Bool {
        switch name {
        case "not":
            guard let argument else { return true }
            return !matches(compound: argument.trimmingCharacters(in: .whitespaces), node: node)
        case "contains":
            guard let argument else { return false }
            return node.text.localizedCaseInsensitiveContains(argument)
        case "containsown":
            guard let argument else { return false }
            return node.ownText.localizedCaseInsensitiveContains(argument)
        case "first-child":
            return node.parent?.elementChildren.first === node
        case "last-child":
            return node.parent?.elementChildren.last === node
        case "only-child":
            guard let children = node.parent?.elementChildren else { return true }
            return children.count == 1
        case "nth-child":
            guard let argument, let parent = node.parent else { return false }
            let children = parent.elementChildren
            guard let position = children.firstIndex(where: { $0 === node }) else { return false }
            return matchesNth(argument, position + 1)
        case "has":
            guard let argument else { return false }
            let wanted = argument.trimmingCharacters(in: .whitespaces)
            // `:has(> child)` asks about the children themselves, not the whole subtree.
            if wanted.hasPrefix(">") {
                let rest = String(wanted.dropFirst()).trimmingCharacters(in: .whitespaces)
                for child in node.elementChildren {
                    if matches(compound: rest, node: child) || !select(child, rest).isEmpty { return true }
                }
                return false
            }
            return !select(node, wanted).isEmpty
        case "empty":
            return node.children.isEmpty
        case "checked":
            return node.attribute("checked") != nil
        case "disabled":
            return node.attribute("disabled") != nil
        case "eq":
            guard let argument, let index = Int(argument) else { return false }
            return node.parent?.elementChildren.enumerated().contains { $0.offset == index && $0.element === node } ?? false
        case "matches", "matchesown", "matcheswholetext", "matcheswholeowntext":
            guard let argument else { return false }
            let own = name.hasSuffix("owntext") || name == "matchesown"
            let text = own ? node.ownText : node.text
            guard let expression = try? NSRegularExpression(pattern: argument) else { return false }
            let range = NSRange(text.startIndex..<text.endIndex, in: text)
            guard let match = expression.firstMatch(in: text, range: range) else { return false }
            if name.hasPrefix("matcheswhole") { return match.range == range }
            return true
        default:
            return true
        }
    }

    private static func matchesNth(_ argument: String, _ position: Int) -> Bool {
        let text = argument.trimmingCharacters(in: .whitespaces).lowercased()
        if text == "odd" { return position % 2 == 1 }
        if text == "even" { return position % 2 == 0 }
        if let value = Int(text) { return value == position }
        if text.hasPrefix("n+"), let offset = Int(text.dropFirst(2)) { return position >= offset }
        if text.hasPrefix("-n+"), let offset = Int(text.dropFirst(3)) { return position <= offset }
        return false
    }
}

// MARK: - jsoup

extension VirtualMachine {
    func installJsoupStandIns() {        register("org.jsoup.Jsoup.parse(Ljava/io/InputStream;Ljava/lang/String;Ljava/lang/String;)Lorg/jsoup/nodes/Document;") { vm, args in
            let source = vm.stream(args, 0, "Jsoup.parse")
            let text = String(decoding: source.remaining, as: UTF8.self)
            let base = vm.string(at: vm.handle(args, 2)) ?? ""
            return .object(vm.documentHandle(HtmlParser.parse(text), baseUri: base))
        }
        register("org.jsoup.Jsoup.parse(Ljava/lang/String;)Lorg/jsoup/nodes/Document;") { vm, args in
            .object(vm.documentHandle(HtmlParser.parse(vm.text(args, 0)), baseUri: ""))
        }
        register("org.jsoup.Jsoup.parse(Ljava/lang/String;Ljava/lang/String;)Lorg/jsoup/nodes/Document;") { vm, args in
            let base = vm.string(at: vm.handle(args, 1)) ?? ""
            return .object(vm.documentHandle(HtmlParser.parse(vm.text(args, 0)), baseUri: base))
        }
        register("org.jsoup.Jsoup.parseBodyFragment(Ljava/lang/String;)Lorg/jsoup/nodes/Document;") { vm, args in
            let html = "<html><body>" + vm.text(args, 0) + "</body></html>"
            return .object(vm.documentHandle(HtmlParser.parse(html), baseUri: ""))
        }
        register("org.jsoup.Jsoup.parseBodyFragment(Ljava/lang/String;Ljava/lang/String;)Lorg/jsoup/nodes/Document;") { vm, args in
            let html = "<html><body>" + vm.text(args, 0) + "</body></html>"
            let base = vm.string(at: vm.handle(args, 1)) ?? ""
            return .object(vm.documentHandle(HtmlParser.parse(html), baseUri: base))
        }
        register("org.jsoup.nodes.TextNode.<init>(Ljava/lang/String;)V") { vm, args in
            guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("TextNode.<init>") }
            vm.foreign[vm.handle(args, 0)] = HtmlNode(tag: "#text", text: vm.text(args, 1))
            return .void
        }
        register("org.jsoup.helper.Validate.notEmpty(Ljava/lang/String;)V") { vm, args in
            guard let text = vm.string(at: vm.handle(args, 0)), !text.isEmpty else {
                throw InterpreterError.javaException("IllegalArgumentException: must not be empty")
            }
            return .void
        }
        register("org.jsoup.select.Evaluator$Tag.<init>(Ljava/lang/String;)V") { vm, args in
            guard vm.handle(args, 0) != 0 else {
                throw InterpreterError.nullReference("Evaluator.Tag.<init>")
            }
            vm.foreign[vm.handle(args, 0)] = NativeEvaluator(tag: vm.text(args, 1))
            return .void
        }

        for owner in ["org.jsoup.nodes.Element", "org.jsoup.nodes.Document"] {
            register("\(owner).attr(Ljava/lang/String;)Ljava/lang/String;") { vm, args in
                let node = try vm.node(args, 0, "Element.attr")
                let name = vm.text(args, 1)
                if name.hasPrefix("abs:") {
                    guard let value = node.attribute(String(name.dropFirst(4))), !value.isEmpty else {
                        return .object(vm.stringHandle(""))
                    }
                    return .object(vm.stringHandle(vm.resolved(value, base: node.documentBase)))
                }
                guard let value = node.attribute(name) else { return .object(vm.stringHandle("")) }
                return .object(vm.stringHandle(value))
            }
            register("\(owner).text()Ljava/lang/String;") { vm, args in
                .object(vm.stringHandle(try vm.node(args, 0, "Element.text").text))
            }
            register("\(owner).ownText()Ljava/lang/String;") { vm, args in
                .object(vm.stringHandle(try vm.node(args, 0, "Element.ownText").ownText))
            }
            register("\(owner).select(Ljava/lang/String;)Lorg/jsoup/select/Elements;") { vm, args in
                let node = try vm.node(args, 0, "Element.select")
                let matches = CssSelector.select(node, vm.text(args, 1))
                return .object(vm.listHandle(
                    matches.map { vm.allocateForeign("org.jsoup.nodes.Element", $0) },
                    className: "org.jsoup.select.Elements"
                ))
            }
            register("\(owner).selectFirst(Ljava/lang/String;)Lorg/jsoup/nodes/Element;") { vm, args in
                let node = try vm.node(args, 0, "Element.selectFirst")
                guard let match = CssSelector.first(node, vm.text(args, 1)) else { return .object(0) }
                return .object(vm.allocateForeign("org.jsoup.nodes.Element", match))
            }
            register("\(owner).parent()Lorg/jsoup/nodes/Element;") { vm, args in
                let node = try vm.node(args, 0, "Element.parent")
                guard let parent = node.parent, parent.tag != "#document" else { return .object(0) }
                return .object(vm.allocateForeign("org.jsoup.nodes.Element", parent))
            }
            register("\(owner).clone()Lorg/jsoup/nodes/Element;") { vm, args in
                let node = try vm.node(args, 0, "Element.clone")
                return .object(vm.allocateForeign("org.jsoup.nodes.Element", node.copied()))
            }
            register("\(owner).closest(Ljava/lang/String;)Lorg/jsoup/nodes/Element;") { vm, args in
                let node = try vm.node(args, 0, "Element.closest")
                let selector = vm.text(args, 1)
                // The nearest ancestor, this element first, that the selector picks.
                var current: HtmlNode? = node
                while let candidate = current {
                    if candidate.textValue == nil, CssSelector.matches(candidate, selector) {
                        return .object(vm.allocateForeign("org.jsoup.nodes.Element", candidate))
                    }
                    current = candidate.parent
                }
                return .object(0)
            }
            register("\(owner).html()Ljava/lang/String;") { vm, args in
                .object(vm.stringHandle(try vm.node(args, 0, "Element.html").innerHTML))
            }
            register("\(owner).outerHtml()Ljava/lang/String;") { vm, args in
                .object(vm.stringHandle(try vm.node(args, 0, "Element.outerHtml").outerHTML))
            }
            register("\(owner).tagName()Ljava/lang/String;") { vm, args in
                .object(vm.stringHandle(try vm.node(args, 0, "Element.tagName").tag))
            }
            register("\(owner).className()Ljava/lang/String;") { vm, args in
                let node = try vm.node(args, 0, "Element.className")
                return .object(vm.stringHandle(node.attribute("class") ?? ""))
            }
            register("\(owner).classNames()Ljava/util/Set;") { vm, args in
                let node = try vm.node(args, 0, "Element.classNames")
                let classes = (node.attribute("class") ?? "").split(separator: " ").map { vm.stringHandle(String($0)) }
                return .object(vm.listHandle(classes, className: "java.util.LinkedHashSet"))
            }
            register("\(owner).hasClass(Ljava/lang/String;)Z") { vm, args in
                let node = try vm.node(args, 0, "Element.hasClass")
                let classes = (node.attribute("class") ?? "").split(separator: " ").map(String.init)
                return .int(classes.contains(vm.text(args, 1)) ? 1 : 0)
            }
            register("\(owner).id()Ljava/lang/String;") { vm, args in
                let node = try vm.node(args, 0, "Element.id")
                return .object(vm.stringHandle(node.attribute("id") ?? ""))
            }
            register("\(owner).children()Lorg/jsoup/select/Elements;") { vm, args in
                let node = try vm.node(args, 0, "Element.children")
                return .object(vm.listHandle(
                    node.elementChildren.map { vm.allocateForeign("org.jsoup.nodes.Element", $0) },
                    className: "org.jsoup.select.Elements"
                ))
            }
            register("\(owner).childrenSize()I") { vm, args in
                .int(Int32(try vm.node(args, 0, "Element.childrenSize").elementChildren.count))
            }
            register("\(owner).textNodes()Ljava/util/List;") { vm, args in
                let node = try vm.node(args, 0, "Element.textNodes")
                let texts = node.children
                    .filter { $0.textValue != nil }
                    .map { vm.allocateForeign("org.jsoup.nodes.TextNode", $0) }
                return .object(vm.listHandle(texts))
            }
            register("\(owner).is(Lorg/jsoup/select/Evaluator;)Z") { vm, args in
                let node = try vm.node(args, 0, "Element.is")
                guard let evaluator = vm.payload(at: vm.handle(args, 1), as: NativeEvaluator.self) else { return .int(0) }
                return .int(node.tag.lowercased() == evaluator.tag.lowercased() ? 1 : 0)
            }
            register("\(owner).child(I)Lorg/jsoup/nodes/Element;") { vm, args in
                let children = try vm.node(args, 0, "Element.child").elementChildren
                let index = Int(vm.int(args, 1))
                guard children.indices.contains(index) else { return .object(0) }
                return .object(vm.allocateForeign("org.jsoup.nodes.Element", children[index]))
            }
            register("\(owner).absUrl(Ljava/lang/String;)Ljava/lang/String;") { vm, args in
                let node = try vm.node(args, 0, "Element.absUrl")
                guard let value = node.attribute(vm.text(args, 1)), !value.isEmpty else {
                    return .object(vm.stringHandle(""))
                }
                if value.hasPrefix("http://") || value.hasPrefix("https://") {
                    return .object(vm.stringHandle(value))
                }
                return .object(vm.stringHandle(vm.resolved(value, base: node.documentBase)))
            }
            register("\(owner).val()Ljava/lang/String;") { vm, args in
                let node = try vm.node(args, 0, "Element.val")
                return .object(vm.stringHandle(node.attribute("value") ?? ""))
            }
            register("\(owner).hasAttr(Ljava/lang/String;)Z") { vm, args in
                let node = try vm.node(args, 0, "Element.hasAttr")
                return .int(node.attribute(vm.text(args, 1)) != nil ? 1 : 0)
            }
            register("\(owner).attr(Ljava/lang/String;Ljava/lang/String;)Lorg/jsoup/nodes/Element;") { vm, args in
                let node = try vm.node(args, 0, "Element.attr")
                let name = vm.text(args, 1)
                node.attributes.removeAll { $0.0.caseInsensitiveCompare(name) == .orderedSame }
                node.attributes.append((name, vm.text(args, 2)))
                return .object(vm.handle(args, 0))
            }
            register("\(owner).removeAttr(Ljava/lang/String;)Lorg/jsoup/nodes/Element;") { vm, args in
                let node = try vm.node(args, 0, "Element.removeAttr")
                let name = vm.text(args, 1)
                node.attributes.removeAll { $0.0.caseInsensitiveCompare(name) == .orderedSame }
                return .object(vm.handle(args, 0))
            }
            register("\(owner).append(Ljava/lang/String;)Lorg/jsoup/nodes/Element;") { vm, args in
                let node = try vm.node(args, 0, "Element.append")
                let text = vm.text(args, 1)
                node.children.append(HtmlNode(tag: "#text", text: text))
                return .object(vm.handle(args, 0))
            }
            register("\(owner).appendChild(Lorg/jsoup/nodes/Node;)Lorg/jsoup/nodes/Element;") { vm, args in
                let node = try vm.node(args, 0, "Element.appendChild")
                if let child = vm.payload(at: vm.handle(args, 1), as: HtmlNode.self) {
                    node.children.append(child)
                }
                return .object(vm.handle(args, 0))
            }
            register("\(owner).siblingIndex()I") { vm, args in
                let node = try vm.node(args, 0, "Element.siblingIndex")
                guard let parent = node.parent,
                      let position = parent.children.firstIndex(where: { $0 === node })
                else { return .int(0) }
                return .int(Int32(position))
            }
            register("\(owner).elementSiblingIndex()I") { vm, args in
                let node = try vm.node(args, 0, "Element.elementSiblingIndex")
                guard let parent = node.parent,
                      let position = parent.elementChildren.firstIndex(where: { $0 === node })
                else { return .int(0) }
                return .int(Int32(position))
            }
            register("\(owner).data()Ljava/lang/String;") { vm, args in
                let node = try vm.node(args, 0, "Element.data")
                let data = node.children.compactMap { $0.textValue }.joined()
                if !data.isEmpty { return .object(vm.stringHandle(data)) }
                return .object(vm.stringHandle(node.text))
            }
            register("\(owner).getElementsByClass(Ljava/lang/String;)Lorg/jsoup/select/Elements;") { vm, args in
                let node = try vm.node(args, 0, "Element.getElementsByClass")
                let wanted = vm.text(args, 1)
                let matches = vm.descendants(of: node).filter { candidate in
                    (candidate.attribute("class") ?? "")
                        .split(whereSeparator: { $0.isWhitespace })
                        .contains(Substring(wanted))
                }
                return .object(vm.listHandle(
                    matches.map { vm.allocateForeign("org.jsoup.nodes.Element", $0) },
                    className: "org.jsoup.select.Elements"
                ))
            }
            register("\(owner).getElementsByTag(Ljava/lang/String;)Lorg/jsoup/select/Elements;") { vm, args in
                let node = try vm.node(args, 0, "Element.getElementsByTag")
                let wanted = vm.text(args, 1).lowercased()
                let matches = vm.descendants(of: node).filter { $0.tag.lowercased() == wanted }
                return .object(vm.listHandle(
                    matches.map { vm.allocateForeign("org.jsoup.nodes.Element", $0) },
                    className: "org.jsoup.select.Elements"
                ))
            }
            register("\(owner).getAllElements()Lorg/jsoup/select/Elements;") { vm, args in
                let node = try vm.node(args, 0, "Element.getAllElements")
                let matches = vm.descendants(of: node)
                return .object(vm.listHandle(
                    matches.map { vm.allocateForeign("org.jsoup.nodes.Element", $0) },
                    className: "org.jsoup.select.Elements"
                ))
            }
            register("\(owner).getElementById(Ljava/lang/String;)Lorg/jsoup/nodes/Element;") { vm, args in
                let node = try vm.node(args, 0, "Element.getElementById")
                let wanted = vm.text(args, 1)
                guard let match = vm.descendants(of: node).first(where: { $0.attribute("id") == wanted }) else {
                    return .object(0)
                }
                return .object(vm.allocateForeign("org.jsoup.nodes.Element", match))
            }
            for method in ["getElementsByAttribute", "getElementsByAttributeValue", "getElementsByAttributeValueContaining", "getElementsByAttributeValueStarting", "getElementsByAttributeValueEnding"] {
                let descriptors: [(String, Int)] = method == "getElementsByAttribute"
                    ? [("(Ljava/lang/String;)Lorg/jsoup/select/Elements;", 1)]
                    : [("(Ljava/lang/String;Ljava/lang/String;)Lorg/jsoup/select/Elements;", 2)]
                for (descriptor, arity) in descriptors {
                    register("\(owner).\(method)\(descriptor)") { vm, args in
                        let node = try vm.node(args, 0, "Element.\(method)")
                        let attributeName = vm.text(args, 1)
                        let wanted = arity > 1 ? vm.text(args, 2) : nil
                        let matches = vm.descendants(of: node).filter { candidate in
                            guard let value = candidate.attribute(attributeName) else { return false }
                            guard let wanted else { return true }
                            if method.hasSuffix("Containing") { return value.localizedCaseInsensitiveContains(wanted) }
                            if method.hasSuffix("Starting") { return value.lowercased().hasPrefix(wanted.lowercased()) }
                            if method.hasSuffix("Ending") { return value.lowercased().hasSuffix(wanted.lowercased()) }
                            return value.caseInsensitiveCompare(wanted) == .orderedSame
                        }
                        return .object(vm.listHandle(
                            matches.map { vm.allocateForeign("org.jsoup.nodes.Element", $0) },
                            className: "org.jsoup.select.Elements"
                        ))
                    }
                }
            }
            register("\(owner).firstElementChild()Lorg/jsoup/nodes/Element;") { vm, args in
                let children = try vm.node(args, 0, "Element.firstElementChild").elementChildren
                guard let first = children.first else { return .object(0) }
                return .object(vm.allocateForeign("org.jsoup.nodes.Element", first))
            }
            register("\(owner).lastElementChild()Lorg/jsoup/nodes/Element;") { vm, args in
                let children = try vm.node(args, 0, "Element.lastElementChild").elementChildren
                guard let last = children.last else { return .object(0) }
                return .object(vm.allocateForeign("org.jsoup.nodes.Element", last))
            }
            register("\(owner).previousElementSibling()Lorg/jsoup/nodes/Element;") { vm, args in
                let node = try vm.node(args, 0, "Element.previousElementSibling")
                guard let parent = node.parent,
                      let position = parent.children.firstIndex(where: { $0 === node }),
                      position > 0
                else { return .object(0) }
                for candidate in parent.children[..<position].reversed() where candidate.textValue == nil {
                    return .object(vm.allocateForeign("org.jsoup.nodes.Element", candidate))
                }
                return .object(0)
            }
            register("\(owner).nextElementSibling()Lorg/jsoup/nodes/Element;") { vm, args in
                let node = try vm.node(args, 0, "Element.nextElementSibling")
                guard let parent = node.parent,
                      let position = parent.children.firstIndex(where: { $0 === node })
                else { return .object(0) }
                for candidate in parent.children[(position + 1)...] where candidate.textValue == nil {
                    return .object(vm.allocateForeign("org.jsoup.nodes.Element", candidate))
                }
                return .object(0)
            }
        }

        // Nodes: the children a walker reads one by one, text nodes included.
        for owner in ["org.jsoup.nodes.Node", "org.jsoup.nodes.TextNode", "org.jsoup.nodes.Element"] {
            register("\(owner).childNodes()Ljava/util/List;") { vm, args in
                let node = try vm.node(args, 0, "Node.childNodes")
                let handles = node.children.map { child in
                    vm.allocateForeign(child.textValue != nil ? "org.jsoup.nodes.TextNode" : "org.jsoup.nodes.Element", child)
                }
                return .object(vm.listHandle(handles))
            }
            register("\(owner).childNodeSize()I") { vm, args in
                .int(Int32(try vm.node(args, 0, "Node.childNodeSize").children.count))
            }
            register("\(owner).childNode(I)Lorg/jsoup/nodes/Node;") { vm, args in
                let children = try vm.node(args, 0, "Node.childNode").children
                let index = Int(vm.int(args, 1))
                guard children.indices.contains(index) else { return .object(0) }
                let child = children[index]
                return .object(vm.allocateForeign(child.textValue != nil ? "org.jsoup.nodes.TextNode" : "org.jsoup.nodes.Element", child))
            }
            register("\(owner).nodeName()Ljava/lang/String;") { vm, args in
                let node = try vm.node(args, 0, "Node.nodeName")
                return .object(vm.stringHandle(node.textValue != nil ? "#text" : node.tag))
            }
            register("\(owner).outerHtml()Ljava/lang/String;") { vm, args in
                .object(vm.stringHandle(try vm.node(args, 0, "Node.outerHtml").outerHTML))
            }
            register("\(owner).text()Ljava/lang/String;") { vm, args in
                .object(vm.stringHandle(try vm.node(args, 0, "Node.text").text))
            }
            register("\(owner).getWholeText()Ljava/lang/String;") { vm, args in
                let node = try vm.node(args, 0, "Node.getWholeText")
                return .object(vm.stringHandle(node.textValue ?? node.text))
            }
            register("\(owner).isBlank()Z") { vm, args in
                .int(try vm.node(args, 0, "Node.isBlank").textValue?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == true ? 1 : 0)
            }
            register("\(owner).nextSibling()Lorg/jsoup/nodes/Node;") { vm, args in
                let node = try vm.node(args, 0, "Node.nextSibling")
                guard let parent = node.parent,
                      let position = parent.children.firstIndex(where: { $0 === node }),
                      position + 1 < parent.children.count
                else { return .object(0) }
                return .object(vm.allocateForeign("org.jsoup.nodes.Node", parent.children[position + 1]))
            }
            register("\(owner).previousSibling()Lorg/jsoup/nodes/Node;") { vm, args in
                let node = try vm.node(args, 0, "Node.previousSibling")
                guard let parent = node.parent,
                      let position = parent.children.firstIndex(where: { $0 === node }),
                      position > 0
                else { return .object(0) }
                return .object(vm.allocateForeign("org.jsoup.nodes.Node", parent.children[position - 1]))
            }
            register("\(owner).parent()Lorg/jsoup/nodes/Node;") { vm, args in
                let node = try vm.node(args, 0, "Node.parent")
                guard let parent = node.parent, parent.tag != "#document" else { return .object(0) }
                return .object(vm.allocateForeign("org.jsoup.nodes.Element", parent))
            }
        }

        // Elements: the list jsoup hands back, with the text and HTML of all it holds.
        let elements = "org.jsoup.select.Elements"
        register("\(elements).text()Ljava/lang/String;") { vm, args in
            let list = try vm.list(args, 0, "Elements.text")
            let text = list.items.compactMap { vm.payload(at: $0, as: HtmlNode.self)?.text }.joined(separator: " ")
            return .object(vm.stringHandle(text))
        }
        register("\(elements).html()Ljava/lang/String;") { vm, args in
            let list = try vm.list(args, 0, "Elements.html")
            let text = list.items.compactMap { vm.payload(at: $0, as: HtmlNode.self)?.innerHTML }.joined()
            return .object(vm.stringHandle(text))
        }
        register("\(elements).outerHtml()Ljava/lang/String;") { vm, args in
            let list = try vm.list(args, 0, "Elements.outerHtml")
            let text = list.items.compactMap { vm.payload(at: $0, as: HtmlNode.self)?.outerHTML }.joined()
            return .object(vm.stringHandle(text))
        }
        register("\(elements).eachText()Ljava/util/List;") { vm, args in
            let list = try vm.list(args, 0, "Elements.eachText")
            let texts = list.items.compactMap { vm.payload(at: $0, as: HtmlNode.self)?.text }
            return .object(vm.listHandle(texts.map { vm.stringHandle($0) }))
        }
        register("\(elements).hasText()Z") { vm, args in
            let list = try vm.list(args, 0, "Elements.hasText")
            let hasText = list.items.contains { item in
                guard let node = vm.payload(at: item, as: HtmlNode.self) else { return false }
                return !node.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            }
            return .int(hasText ? 1 : 0)
        }
        register("\(elements).addClass(Ljava/lang/String;)Lorg/jsoup/select/Elements;") { vm, args in
            let list = try vm.list(args, 0, "Elements.addClass")
            let added = vm.text(args, 1)
            for item in list.items {
                guard let node = vm.payload(at: item, as: HtmlNode.self) else { continue }
                var classes = (node.attribute("class") ?? "").split(separator: " ").map(String.init)
                if !classes.contains(added) { classes.append(added) }
                node.attributes.removeAll { $0.0.caseInsensitiveCompare("class") == .orderedSame }
                node.attributes.append(("class", classes.joined(separator: " ")))
            }
            return .object(vm.handle(args, 0))
        }
        register("\(elements).attr(Ljava/lang/String;)Ljava/lang/String;") { vm, args in
            let list = try vm.list(args, 0, "Elements.attr")
            let name = vm.text(args, 1)
            // "abs:href" asks for the address made absolute against the page it
            // was found on, as Element.attr does for a single element.
            let absolute = name.hasPrefix("abs:")
            let attribute = absolute ? String(name.dropFirst(4)) : name
            let value = list.items.compactMap { item -> String? in
                guard let node = vm.payload(at: item, as: HtmlNode.self), let found = node.attribute(attribute), !found.isEmpty else {
                    return nil
                }
                return absolute ? vm.resolved(found, base: node.documentBase) : found
            }.first ?? ""
            return .object(vm.stringHandle(value))
        }
        register("\(elements).first()Lorg/jsoup/nodes/Element;") { vm, args in
            let list = try vm.list(args, 0, "Elements.first")
            return .object(list.items.first ?? 0)
        }
        register("\(elements).last()Lorg/jsoup/nodes/Element;") { vm, args in
            let list = try vm.list(args, 0, "Elements.last")
            return .object(list.items.last ?? 0)
        }
        register("\(elements).eq(I)Lorg/jsoup/select/Elements;") { vm, args in
            let list = try vm.list(args, 0, "Elements.eq")
            let index = Int(vm.int(args, 1))
            guard list.items.indices.contains(index) else { return .object(vm.listHandle([])) }
            return .object(vm.listHandle([list.items[index]], className: elements))
        }
        register("org.jsoup.nodes.Document.location()Ljava/lang/String;") { vm, args in            guard let document = vm.payload(at: vm.handle(args, 0), as: RootPayload.self) else {
                return .object(vm.stringHandle(""))
            }
            return .object(vm.stringHandle(document.baseUri))
        }
        register("org.jsoup.nodes.Document.body()Lorg/jsoup/nodes/Element;") { vm, args in
            let node = try vm.node(args, 0, "Document.body")
            return .object(vm.allocateForeign("org.jsoup.nodes.Element", CssSelector.first(node, "body") ?? node))
        }
        register("org.jsoup.parser.Parser.unescapeEntities(Ljava/lang/String;Z)Ljava/lang/String;") { vm, args in
            .object(vm.stringHandle(HtmlParser.decodeEntities(vm.text(args, 0))))
        }
        register("org.jsoup.nodes.Entities.unescape(Ljava/lang/String;)Ljava/lang/String;") { vm, args in
            .object(vm.stringHandle(HtmlParser.decodeEntities(vm.text(args, 0))))
        }
        register("org.jsoup.select.Elements.remove()Lorg/jsoup/select/Elements;") { vm, args in
            let list = try vm.list(args, 0, "Elements.remove")
            for item in list.items {
                if let node = vm.payload(at: item, as: HtmlNode.self), let parent = node.parent {
                    parent.children.removeAll { $0 === node }
                }
            }
            return .object(vm.handle(args, 0))
        }
        register("org.jsoup.nodes.Element.appendElement(Ljava/lang/String;)Lorg/jsoup/nodes/Element;") { vm, args in
            let node = try vm.node(args, 0, "Element.appendElement")
            let child = HtmlNode(tag: vm.text(args, 1))
            child.parent = node
            node.children.append(child)
            return .object(vm.allocateForeign("org.jsoup.nodes.Element", child))
        }
        for owner in ["org.jsoup.nodes.TextNode", "org.jsoup.nodes.Element", "org.jsoup.nodes.Node"] {
            register("\(owner).nextElementSibling()Lorg/jsoup/nodes/Element;") { vm, args in
                guard let node = vm.payload(at: vm.handle(args, 0), as: HtmlNode.self),
                      let parent = node.parent,
                      let index = parent.children.firstIndex(where: { $0 === node })
                else { return .object(0) }
                for sibling in parent.children[(index + 1)...] where sibling.textValue == nil {
                    return .object(vm.allocateForeign("org.jsoup.nodes.Element", sibling))
                }
                return .object(0)
            }
            register("\(owner).previousElementSibling()Lorg/jsoup/nodes/Element;") { vm, args in
                guard let node = vm.payload(at: vm.handle(args, 0), as: HtmlNode.self),
                      let parent = node.parent,
                      let index = parent.children.firstIndex(where: { $0 === node })
                else { return .object(0) }
                for sibling in parent.children[..<index].reversed() where sibling.textValue == nil {
                    return .object(vm.allocateForeign("org.jsoup.nodes.Element", sibling))
                }
                return .object(0)
            }
        }
            register("org.jsoup.nodes.Element.select(Lorg/jsoup/select/Evaluator;)Lorg/jsoup/select/Elements;") { vm, args in
            let node = try vm.node(args, 0, "Element.select")
            guard let evaluator = vm.payload(at: vm.handle(args, 1), as: NativeEvaluator.self) else {
                return .object(vm.listHandle([], className: "org.jsoup.select.Elements"))
            }
            let matches = CssSelector.select(node, evaluator.tag)
            return .object(vm.listHandle(
                matches.map { vm.allocateForeign("org.jsoup.nodes.Element", $0) },
                className: "org.jsoup.select.Elements"
            ))
        }
        for owner in ["org.jsoup.nodes.Element", "org.jsoup.nodes.Document"] {
            register("\(owner).wholeText()Ljava/lang/String;") { vm, args in
                .object(vm.stringHandle(try vm.node(args, 0, "Element.wholeText").text))
            }
        }
        register("org.jsoup.nodes.Element.nextElementSiblings()Lorg/jsoup/select/Elements;") { vm, args in
            let node = try vm.node(args, 0, "Element.nextElementSiblings")
            var siblings: [HtmlNode] = []
            if let parent = node.parent {
                let children = parent.elementChildren
                if let index = children.firstIndex(where: { $0 === node }) {
                    siblings = Array(children[(index + 1)...])
                }
            }
            return .object(vm.listHandle(
                siblings.map { vm.allocateForeign("org.jsoup.nodes.Element", $0) },
                className: "org.jsoup.select.Elements"
            ))
        }
        register("org.jsoup.select.Elements.select(Ljava/lang/String;)Lorg/jsoup/select/Elements;") { vm, args in
            let list = try vm.list(args, 0, "Elements.select")
            let selector = vm.text(args, 1)
            var matches: [HtmlNode] = []
            for item in list.items {
                guard let node = vm.payload(at: item, as: HtmlNode.self) else { continue }
                matches += CssSelector.select(node, selector)
            }
            return .object(vm.listHandle(
                matches.map { vm.allocateForeign("org.jsoup.nodes.Element", $0) },
                className: "org.jsoup.select.Elements"
            ))
        }
        register("org.jsoup.nodes.Document.title()Ljava/lang/String;") { vm, args in
            let node = try vm.node(args, 0, "Document.title")
            guard let title = CssSelector.first(node, "title") else { return .object(vm.stringHandle("")) }
            return .object(vm.stringHandle(title.text))
        }
        register("org.jsoup.nodes.Element.baseUri()Ljava/lang/String;") { vm, args in
            guard let document = vm.payload(at: vm.handle(args, 0), as: RootPayload.self) else {
                return .object(vm.stringHandle(""))
            }
            return .object(vm.stringHandle(document.baseUri))
        }
        register("org.jsoup.nodes.Element.equals(Ljava/lang/Object;)Z") { vm, args in
            .int(vm.handle(args, 0) == vm.handle(args, 1) ? 1 : 0)
        }
        register("org.jsoup.nodes.Element.toString()Ljava/lang/String;") { vm, args in
            .object(vm.stringHandle(try vm.node(args, 0, "Element.toString").outerHTML))
        }
    }

    /// Every element under a node, outermost first.
    func descendants(of node: HtmlNode) -> [HtmlNode] {
        var result: [HtmlNode] = []
        for child in node.children where child.textValue == nil {
            result.append(child)
            result.append(contentsOf: descendants(of: child))
        }
        return result
    }

    func node(_ arguments: [UInt32], _ index: Int, _ name: String) throws -> HtmlNode {
        let handle = handle(arguments, index)
        if let node = payload(at: handle, as: HtmlNode.self) { return node }
        if let document = payload(at: handle, as: RootPayload.self) { return document.node }
        throw InterpreterError.malformed("\(name) on a value that is not an element")
    }

    func documentHandle(_ root: HtmlNode, baseUri: String) -> UInt32 {
        root.baseUri = baseUri
        let handle = allocateForeign("org.jsoup.nodes.Document", RootPayload(node: root, baseUri: baseUri))
        return handle
    }

    /// A relative address against the page it was found on.
    func resolved(_ value: String, base: String) -> String {
        if value.hasPrefix("http://") || value.hasPrefix("https://") { return value }
        if value.hasPrefix("//") { return "https:" + value }
        guard !base.isEmpty, let url = URL(string: value, relativeTo: URL(string: base)) else {
            return value
        }
        return url.absoluteURL.absoluteString
    }
}

/// A document's root node, with the page address it was loaded from.
final class RootPayload {
    let node: HtmlNode
    let baseUri: String

    init(node: HtmlNode, baseUri: String) {
        self.node = node
        self.baseUri = baseUri
    }
}
