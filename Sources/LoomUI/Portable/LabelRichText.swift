#if LOOM_PORTABLE && !canImport(CoreText)
import Foundation
import LoomCore

extension LoomCoreTextBackend.Label {
    public var richText: LoomRichText {
        var runs: [LoomRun] = []
        let base = firstFont
        bridged.enumerateAttributes(in: NSRange(location: 0, length: length)) { fields, range, _ in
            var run = LoomRun(location: range.location, length: range.length)
            if let font = LoomFont.attribute(fields[.font]) {
                run.size = Double(font.pointSize)
                run.weight = Self.name(of: font.face.weight)
                run.italic = font.face.isItalic
                run.mono = font.face.isMonospaced
            } else {
                run.size = base.map { Double($0.pointSize) }
            }
            if let parts = (fields[.foregroundColor] as? LoomColor)?.components, parts.count == 4 {
                run.color = .rgba(parts.reduce(0) { $0 << 8 | UInt32((max(0, min(1, $1)) * 255).rounded()) })
            }
            runs.append(run)
        }
        return LoomRichText(string: string, runs: runs)
    }

    private static func name(of weight: LoomFontWeight) -> String {
        let names: [(LoomFontWeight, String)] = [(.black, "black"), (.heavy, "heavy"), (.bold, "bold"), (.semibold, "semibold"), (.medium, "medium"), (.regular, "regular"),
                                                 (.light, "light"), (.thin, "thin")]
        return names.first { weight >= $0.0 }?.1 ?? "ultralight"
    }
}
#endif
