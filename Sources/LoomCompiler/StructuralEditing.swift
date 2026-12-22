import Foundation
import LoomCore

extension LoomElementSource {
    public static func edit(_ source: String, _ operation: [String: String]) throws -> String {
        let tree = try LoomElementSource(source)
        let result = try tree.edit(operation)
        guard result != source, result.utf8.count <= 2 << 20 else { throw tree.problem("No change or result too large") }
        _ = try LoomElementSource(result)
        return result
    }

    private func text(_ range: Range<Int>) -> String { source.substring(with: NSRange(range)) }

    private func indent(_ position: Int) -> String {
        let start = source.lineRange(for: NSRange(location: position, length: 0)).location
        return String(text(start..<position).prefix { $0 == " " || $0 == "\t" })
    }

    private func reindent(_ node: Node, to prefix: String) -> String {
        let original = indent(node.range.lowerBound)
        let strings = tokens.filter {
            guard case .string = $0.kind else { return false }
            return node.range.contains($0.loc.offset)
        }
        var offset = node.range.lowerBound
        return text(node.range).components(separatedBy: "\n").enumerated().map { i, line in
            let start = offset
            offset += line.utf16.count + 1
            if i == 0 || line.isEmpty || strings.contains(where: { $0.loc.offset < start && start < $0.end }) { return line }
            return prefix + (line.hasPrefix(original) ? String(line.dropFirst(original.count)) : line)
        }.joined(separator: "\n")
    }

    private func replace(_ changes: [(Range<Int>, String)]) throws -> String {
        let result = NSMutableString(string: source as String)
        var bound = source.length
        for (range, replacement) in changes.sorted(by: { $0.0.lowerBound > $1.0.lowerBound }) {
            guard range.lowerBound >= 0, range.upperBound <= bound else { throw problem("Overlapping edits") }
            result.replaceCharacters(in: NSRange(range), with: replacement)
            bound = range.lowerBound
        }
        return result as String
    }

    private func identifier(_ name: String) throws -> String {
        var lexer = Lexer(name)
        let parts = try lexer.tokens()
        guard parts.count == 2, parts[0].kind == .ident(name) else { throw problem("Expected an identifier") }
        return name
    }

    private func edit(_ op: [String: String]) throws -> String {
        func field(_ key: String) throws -> String {
            guard let value = op[key], !value.isEmpty else { throw problem("Missing " + key) }
            return value
        }
        let action = try field("op")
        if action == "rename" { return try rename(identifier(field("from")), identifier(field("toName"))) }
        let element: String
        if action == "replace", let raw = op["offset"], let start = Int(raw) {
            guard let end = spans[start], let loc = tokens.first(where: { $0.loc.offset == start })?.loc,
                  text(start..<end) == op["old"] else { throw problem("Expected one complete view at this position") }
            element = "@\(loc.line):\(loc.column)"
        } else { element = try field("element") }
        if action == "restore" { return try restoring(element, property: op["property"], from: field("prior")) }
        let target = try node(element)
        let padding = indent(target.range.lowerBound)
        let range = target.range
        switch action {
        case "set", "remove":
            return try parameter(target, label: field("parameter"), value: action == "set" ? field("value") : nil, modifier: op["modifier"])
        case "addModifier", "removeModifier", "reorderModifier":
            let spans = try modifierRanges(target)
            var modifiers = spans.map(text)
            let item: String
            if action == "addModifier" {
                let value = try field("value")
                item = value.hasPrefix(".") ? value : "." + value
            } else {
                let name = try field("modifier")
                let indices = target.modifiers.indices.filter { target.modifiers[$0].name == name }
                guard indices.count == 1, let index = indices.first else { throw problem("Expected a unique modifier " + name) }
                item = modifiers.remove(at: index)
            }
            if action != "removeModifier" {
                let index = try op["index"].map { raw -> Int in
                    guard let index = Int(raw), (0...modifiers.count).contains(index) else { throw problem("Invalid modifier index") }
                    return index
                } ?? modifiers.count
                modifiers.insert(item, at: index)
            }
            let result = try replace([((spans.first?.lowerBound ?? range.upperBound)..<range.upperBound, modifiers.joined())])
            let edited = try LoomElementSource(result)
            guard edited.spans[range.lowerBound] == range.upperBound + result.utf16.count - source.length else { throw problem("Expected a modifier") }
            return result
        case "replace":
            let value = try field("value")
            let fragment = try LoomElementSource(value)
            guard fragment.file.roots.count == 1, fragment.spans[0] == value.utf16.count else { throw problem("Expected a single view call") }
            return try replace([(range, value)])
        case "wrap":
            let container = try field("container")
            let replacement = container + " {\n" + padding + "    " + reindent(target, to: padding + "    ") + "\n" + padding + "}"
            return try replace([(range, replacement)])
        case "unwrap":
            guard target.children.count == 1, case let .call(_, _, _, _, _, loc) = target.children[0],
                  let end = spans[loc.offset] else { throw problem("Unwrap needs exactly one child call") }
            let child = Node(name: "", range: loc.offset..<end, modifiers: [], children: [])
            return try replace([(range, reindent(child, to: padding))])
        case "move":
            let offset: Int, newIndent: String, insertion: String
            if let before = op["before"] {
                offset = try node(before).range.lowerBound
                newIndent = indent(offset)
                insertion = reindent(target, to: newIndent) + "\n" + newIndent
            } else {
                let parent = try node(field("destination"))
                let body = try self.range(parent, property: "content")
                guard let last = tokens.last(where: { body.contains($0.loc.offset) }), last.kind == .symbol("}") else {
                    throw problem("Destination needs a child block")
                }
                offset = last.loc.offset
                let closing = indent(parent.range.lowerBound)
                newIndent = closing + "    "
                insertion = "    " + reindent(target, to: newIndent) + "\n" + closing
            }
            guard !range.contains(offset) else { throw problem("Cannot move a node into itself") }
            let line = source.lineRange(for: NSRange(range))
            let whole = line.location..<(line.location + line.length)
            let remove = text(whole).trimmingCharacters(in: .whitespacesAndNewlines) == text(range) ? whole : range
            return try replace([(remove, ""), (offset..<offset, insertion)])
        case "extract":
            let name = try identifier(field("component"))
            guard file.components[name] == nil else { throw problem("Duplicate component") }
            let component = "component " + name + "() {\n    " + reindent(target, to: "    ") + "\n}\n\n"
            let result = try replace([(range, name + "()")])
            guard let start = file.roots.compactMap({ item -> Int? in
                if case let .call(_, _, _, _, _, location) = item { return location.offset }
                return nil
            }).first, start <= range.lowerBound else { throw problem("Extract from a root call or its children") }
            return (result as NSString).replacingCharacters(in: NSRange(location: start, length: 0), with: component)
        default: throw problem("Unknown edit operation " + action)
        }
    }

    private func parameter(_ target: Node, label: String, value: String?, modifier: String?) throws -> String {
        var start = target.range.lowerBound
        if let modifier {
            let matches = target.modifiers.filter { $0.name == modifier }
            guard matches.count == 1, let match = matches.first else { throw problem("Expected a unique modifier " + modifier) }
            start = match.loc.offset
        }
        guard let index = tokens.firstIndex(where: { $0.loc.offset == start }), index + 1 < tokens.count else { throw problem("No call") }
        let positional = Int(label)
        let addition = try positional == nil ? identifier(label) + ": " + (value ?? "") : value ?? ""
        let open = index + 1
        if tokens[open].kind != .symbol("(") {
            guard value != nil, positional == nil || positional == 0 else { throw problem("No arguments") }
            let point = tokens[index].end
            return try replace([(point..<point, "(" + addition + ")")])
        }
        var depth = 0, first = open + 1, arguments = [Range<Int>]()
        for i in tokens.indices.dropFirst(first) {
            let kind = tokens[i].kind
            if depth == 0 && (kind == .symbol(",") || kind == .symbol(")")) {
                if i > first { arguments.append(first..<i) }
                first = i + 1
                if kind == .symbol(",") { continue }
                for (position, span) in arguments.enumerated() {
                    let key = span.lowerBound
                    let named = span.count > 1 && tokens[key + 1].kind == .symbol(":")
                    guard positional == position || (named && tokens[key].kind == .ident(label)) else { continue }
                    let end = tokens[span.upperBound - 1].end
                    if let value {
                        let offset = tokens[key + (named ? 2 : 0)].loc.offset
                        return try replace([(offset..<end, value)])
                    }
                    if position + 1 < arguments.count {
                        return try replace([(tokens[key].loc.offset..<tokens[arguments[position + 1].lowerBound].loc.offset, "")])
                    }
                    let offset = position == 0 ? tokens[key].loc.offset : tokens[arguments[position - 1].upperBound - 1].end
                    return try replace([(offset..<tokens[i].loc.offset, "")])
                }
                guard value != nil, positional == nil || positional == arguments.count else { throw problem("Parameter is absent") }
                let point = arguments.last.map { tokens[$0.upperBound - 1].end } ?? tokens[open].end
                let divider = arguments.isEmpty ? "" : ", "
                return try replace([(point..<point, divider + addition)])
            }
            switch kind {
            case .symbol("("), .symbol("["), .symbol("{"): depth += 1
            case .symbol(")"), .symbol("]"), .symbol("}"): depth -= 1
            default: break
            }
        }
        throw problem("Unclosed argument list")
    }

    private func rename(_ old: String, _ new: String) throws -> String {
        let parameters = file.components.values.flatMap { $0.params.map { $0.0 } } + file.handlers.flatMap(\.params) + file.actionFunctions.values.flatMap(\.params)
        guard file.state.contains(where: { $0.0 == old }), !parameters.contains(old), !parameters.contains(new),
              !tokens.contains(where: { $0.kind == .ident(new) }) else { throw problem("Unknown state, shadowing or name conflict") }
        var changes = [(Range<Int>, String)]()
        for (index, token) in tokens.enumerated() {
            if !token.interpolations.isEmpty && text(token.loc.offset..<token.end).contains(old) { throw problem("Rename would leave an interpolation unresolved") }
            guard token.kind == .ident(old), index > 0, index + 1 < tokens.count else { continue }
            if tokens[index - 1].kind == .symbol(".") { continue }
            if tokens[index + 1].kind == .symbol(":") && tokens[index - 1].kind != .ident("state") { continue }
            guard tokens[index + 1].kind != .symbol("=>"), tokens[index - 1].kind != .ident("let") else { throw problem("Shadowed binding") }
            changes.append((token.loc.offset..<token.end, new))
        }
        return try replace(changes)
    }
}
