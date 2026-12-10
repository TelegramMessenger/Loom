import Foundation
import LoomCore

public struct LoomMarkdown {
    public var string: String
    public var bold: [NSRange]
    public var links: [(range: NSRange, target: String)]

    private static let linkKey = NSAttributedString.Key("LoomMarkdownLink")
    private static let boldKey = NSAttributedString.Key("LoomMarkdownBold")

    public static let linksOnly = "links"

    public static func needsParsing(_ text: String, bold: Bool = true) -> Bool {
        text.contains("[") || (bold && text.contains("**"))
    }

    public static func parse(_ text: String, bold detectBold: Bool = true) -> LoomMarkdown {
        guard needsParsing(text, bold: detectBold) else { return LoomMarkdown(string: text, bold: [], links: []) }
        let ns = text as NSString
        let out = NSMutableAttributedString(string: "")
        let open = UInt16(("[" as UnicodeScalar).value)
        var start = 0
        var i = 0
        while i < ns.length {
            guard ns.character(at: i) == open, let link = parseLink(ns, from: i + 1) else { i += 1; continue }
            if i > start { out.append(NSAttributedString(string: ns.substring(with: NSRange(location: start, length: i - start)))) }
            out.append(NSAttributedString(string: link.text, attributes: [linkKey: link.target]))
            i = link.end
            start = i
        }
        if start < ns.length { out.append(NSAttributedString(string: ns.substring(from: start))) }
        guard detectBold else {
            var links: [(NSRange, String)] = []
            out.enumerateAttribute(linkKey, in: NSRange(location: 0, length: out.length)) { v, r, _ in if let t = v as? String { links.append((r, t)) } }
            return LoomMarkdown(string: out.string, bold: [], links: links)
        }
        let s = out.string as NSString
        var offset = 0
        while offset < s.length {
            let opening = s.range(of: "**", range: NSRange(location: offset, length: s.length - offset))
            guard opening.location != NSNotFound else { break }
            offset = opening.upperBound
            let closing = s.range(of: "**", range: NSRange(location: offset, length: s.length - offset))
            if closing.location != NSNotFound {
                out.addAttribute(boldKey, value: true, range: NSRange(location: offset, length: closing.location - offset))
                offset = closing.upperBound
            }
        }
        var markers: [NSRange] = []
        var cursor = 0
        while cursor < s.length {
            let m = s.range(of: "**", range: NSRange(location: cursor, length: s.length - cursor))
            guard m.location != NSNotFound else { break }
            markers.append(m)
            cursor = m.upperBound
        }
        for m in markers.reversed() { out.deleteCharacters(in: m) }
        var bold: [NSRange] = []
        var links: [(NSRange, String)] = []
        let all = NSRange(location: 0, length: out.length)
        out.enumerateAttribute(boldKey, in: all) { v, r, _ in if v != nil { bold.append(r) } }
        out.enumerateAttribute(linkKey, in: all) { v, r, _ in if let t = v as? String { links.append((r, t)) } }
        return LoomMarkdown(string: out.string, bold: bold, links: links)
    }

    private static func parseLink(_ s: NSString, from: Int) -> (text: String, target: String, end: Int)? {
        let escape = UInt16(("\\" as UnicodeScalar).value)
        func next(_ c: UInt16, _ from: Int) -> Int? {
            var i = from
            while i < s.length {
                if s.character(at: i) == c, !(i > 0 && s.character(at: i - 1) == escape) { return i }
                i += 1
            }
            return nil
        }
        guard let close = next(UInt16(("]" as UnicodeScalar).value), from), close + 1 < s.length, s.character(at: close + 1) == UInt16(("(" as UnicodeScalar).value), let paren = next(UInt16((")" as UnicodeScalar).value), close + 2) else { return nil }
        func unescape(_ x: String) -> String {
            var r = ""
            var esc = false
            for c in x {
                if esc { r.append(c); esc = false } else if c == "\\" { esc = true } else { r.append(c) }
            }
            return r
        }
        return (unescape(s.substring(with: NSRange(location: from, length: close - from))), unescape(s.substring(with: NSRange(location: close + 2, length: paren - close - 2))), paren + 1)
    }
}

package enum LoomTextMarkup {
    package static func hasMarkup(_ e: Element) -> Bool { !e.style.markdown.isEmpty || !e.style.spans.isNull }

    package static func markup(_ e: Element) -> (string: String, links: [(range: NSRange, target: String)]) {
        if !e.style.spans.isNull { let r = spanText(e.style.spans, markdown: e.style.markdown, boldInk: e.style.markdownInk, linkWeight: e.style.markdownLink); return (r.string, r.links) }
        if e.style.markdown == LoomRichMarkdown.mode { let r = LoomRichMarkdown.parse(e.style.text); return (r.string, r.links) }
        let md = LoomMarkdown.parse(e.style.text, bold: e.style.markdown != LoomMarkdown.linksOnly)
        return (md.string, md.links)
    }

    package static func spanText(_ spans: Value, markdown: String, boldInk: ColorRef?, linkWeight: String = "") -> LoomRichText {
        let parsed = LoomSpans.parse(spans)
        guard !markdown.isEmpty else { return parsed }
        let rich = markdown == LoomRichMarkdown.mode
        let bold = markdown != LoomMarkdown.linksOnly
        let ns = parsed.string as NSString
        guard parsed.runs.contains(where: { r in
            let t = ns.substring(with: r.range)
            return rich ? t.contains("*") || t.contains("[") || t.contains("`") || t.contains("~~") || t.contains("||") || t.contains("\\") : LoomMarkdown.needsParsing(t, bold: bold)
        }) else { return parsed }
        var string = ""
        var runs: [LoomRun] = []
        var location = 0
        func append(_ text: String, _ base: LoomRun, _ inner: LoomRun?) {
            let n = text.utf16.count
            guard n > 0 else { return }
            var run = base
            run.location = location
            run.length = n
            if let inner = inner {
                if let w = inner.weight { run.weight = w }
                if inner.italic { run.italic = true }
                if inner.strike { run.strike = true }
                if inner.spoiler { run.spoiler = true }
                if inner.code { run.code = true; run.mono = true; run.background = run.background ?? inner.background }
                if let l = inner.link { run.link = l }
                if inner.weight != nil, run.link == nil, let ink = boldInk { run.color = ink }
            }
            string += text
            location += n
            runs.append(run)
        }
        for base in parsed.runs {
            let t = ns.substring(with: base.range)
            if rich {
                let md = LoomRichMarkdown.parse(t)
                let inner = md.string as NSString
                for r in md.runs where NSMaxRange(r.range) <= inner.length { append(inner.substring(with: r.range), base, r) }
            } else if LoomMarkdown.needsParsing(t, bold: bold) {
                let md = LoomMarkdown.parse(t, bold: bold)
                let inner = md.string as NSString
                var marks = [LoomRun?](repeating: nil, count: inner.length)
                for r in md.bold { for i in r.location..<min(NSMaxRange(r), inner.length) { var m = marks[i] ?? LoomRun(location: 0, length: 0); m.weight = markdown; marks[i] = m } }
                for l in md.links { for i in l.range.location..<min(NSMaxRange(l.range), inner.length) { var m = marks[i] ?? LoomRun(location: 0, length: 0); m.link = l.target; if !linkWeight.isEmpty { m.weight = linkWeight }; marks[i] = m } }
                var i = 0
                while i < inner.length {
                    var j = i + 1
                    while j < inner.length, marks[j] == marks[i] { j += 1 }
                    append(inner.substring(with: NSRange(location: i, length: j - i)), base, marks[i])
                    i = j
                }
            } else {
                append(t, base, nil)
            }
        }
        return LoomRichText(string: string, runs: runs)
    }
}
