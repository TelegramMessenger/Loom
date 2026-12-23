import Foundation

extension LoomElementIndex {
    static func luminance(_ rgb: [Int]) -> Double {
        zip(rgb, [0.2126, 0.7152, 0.0722]).reduce(0) { sum, pair in
            let c = Double(pair.0) / 255
            return sum + pair.1 * (c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4))
        }
    }

    static func composite(_ ink: [Int], _ paper: [Int]) -> [Int] {
        zip(ink.prefix(3), paper).map { ($0 * ink[3] + $1 * (255 - ink[3]) + 127) / 255 } + [255]
    }

    func contrast(_ i: Int, canvas: [Int]) -> Double? {
        func color(_ i: Int, _ key: String) -> [Int]? {
            guard let style = rows[i]["style"] as? Row, let value = style[key] else { return nil }
            return LoomElementDiff.channels(value)
        }
        guard let foreground = color(i, "foreground") else { return nil }
        var background = canvas
        for layer in (ancestors(i).reversed() + [i]) {
            if let paint = color(layer, "background") { background = Self.composite(paint, background) }
        }
        let a = Self.luminance(Self.composite(foreground, background)), b = Self.luminance(background)
        return (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }

    public func validate(safeArea: CGRect, dark: Bool = false, spacing: Set<Int> = [0, 4, 6, 8, 10, 12, 14, 16, 20, 30]) -> [Row] {
        var issues = [Row]()
        let canvas = dark ? [0, 0, 0, 255] : [255, 255, 255, 255]
        func name(_ i: Int) -> String { rows[i]["id"] as? String ?? rows[i]["path"] as? String ?? "@\(i)" }
        func flag(_ rule: String, _ i: Int, _ detail: String) {
            var issue: Row = ["rule": rule, "element": name(i), "detail": detail]
            issue["source"] = rows[i]["source"]
            issues.append(issue)
        }
        let inputs = rows.indices.filter { rows[$0]["kind"] as? String == "textField" && rows[$0]["visible"] as? Bool == true }
        if inputs.count == 1, let i = inputs.first, frames[i].width > safeArea.width * 0.7,
           !rows.contains(where: { $0["tappable"] as? Bool == true && $0["kind"] as? String != "textField" }) {
            let left = frames[i].minX - safeArea.minX, right = safeArea.maxX - frames[i].maxX
            if abs(left - right) > 1 { flag("fieldInsets", i, "Single field has \(left) pt left and \(right) pt right") }
        }
        for (i, row) in rows.enumerated() {
            let f = frames[i], kind = row["kind"] as? String ?? ""
            let layout = row["layout"] as? Row ?? [:]
            guard row["visible"] as? Bool == true || row["offscreen"] as? Bool == true else { continue }
            if let clips = row["clippedBy"] as? [String] {
                let scrolling = ancestors(i).contains { ["scroll", "list"].contains(rows[$0]["kind"] as? String ?? "") }
                if !scrolling && !safeArea.contains(f) { flag("overflow", i, "Outside safe area \(safeArea)") }
                let names = clips.filter { $0 != "viewport" && !$0.hasPrefix("scroll@") && !$0.hasPrefix("list@") }
                if !names.isEmpty { flag("clipping", i, names.joined(separator: ", ")) }
            } else if !safeArea.contains(f) { flag("overflow", i, "Outside safe area \(safeArea)") }
            guard row["visible"] as? Bool == true, !f.isEmpty else { continue }
            if let m = row["measurement"] as? Row, m["truncated"] as? Bool == true {
                flag("truncation", i, "\(m["fullWidth"] ?? "?") pt in \(m["availableWidth"] ?? "?") pt")
            }
            if kind == "text", let ratio = contrast(i, canvas: canvas) {
                let font = (row["style"] as? Row)?["font"] as? String ?? ""
                let size = font.split(separator: " ").last.flatMap { Double($0) } ?? 0
                let minimum = size >= 24 || (size >= 18.67 && font.lowercased().contains("bold")) ? 3.0 : 4.5
                if ratio < minimum { flag("contrast", i, String(format: "%.2f below %.1f", ratio, minimum)) }
            }
            if row["tappable"] as? Bool == true && row["disabled"] == nil && min(f.width, f.height) < 24 {
                flag("target", i, "\(f.width) × \(f.height) pt")
            }
            if let gap = LoomElementDiff.number(layout["spacing"])?.doubleValue, !spacing.contains(where: { Double($0) == gap }) {
                flag("spacing", i, "\(gap) pt")
            }
            guard ["vstack", "hstack"].contains(kind), let group = children[i] else { continue }
            let visible = group.filter { rows[$0]["visible"] as? Bool == true && !frames[$0].isEmpty && rows[$0]["kind"] as? String != "spacer" }
            for (a, b) in zip(visible, visible.dropFirst()) {
                if overlaps(a, b) { flag("overlap", b, "Intersects " + name(a)) }
                if kind == "vstack", layout["align"] as? String == "leading", abs(frames[a].minX - frames[b].minX) > 1 {
                    flag("alignment", b, "Left edge \(frames[b].minX) vs \(frames[a].minX) of " + name(a))
                }
            }
        }
        if let last = rows.indices.last, rows[last]["more"] as? Bool == true { flag("incomplete", last, "Inspection limit reached") }
        return issues
    }
}
