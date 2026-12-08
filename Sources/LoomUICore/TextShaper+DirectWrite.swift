#if os(Windows)
import Foundation
import LoomGeometry
import LoomGraphics

public struct LoomTextShaper {
    let layout: TextLayout
    private let source: [LoomTextRun]
    private let inks: [LoomTextInk]
    private let length: Int

    public init(runs: [LoomTextRun]) {
        let (layout, length) = LoomTextLine.layout(runs)
        self.layout = layout
        self.length = Int(length)
        source = runs
        inks = runs.map(\.style.ink)
    }

    public static func line(runs: [LoomTextRun]) -> LoomTextLine {
        LoomTextLine(runs: runs)
    }

    public func breakCount(from start: Int, width: CGFloat) -> Int {
        Int(try! layout.suggestLineBreak(Int32(start), Float(width)))
    }

    public func clusterCount(from start: Int, width: CGFloat) -> Int {
        Int(try! layout.suggestClusterBreak(Int32(start), Float(width)))
    }

    public func line(from start: Int, count: Int) -> LoomTextLine {
        let first = min(max(start, 0), length)
        let end = count <= 0 ? length : min(first + count, length)
        let native = try! layout.createLine(Int32(first), Int32(end - first))!
        return LoomTextLine(native: native, source: LoomTextLine.slice(source, first, end), inks: inks)
    }

    public func line(from start: Int, count: Int, offset: CGFloat) -> LoomTextLine {
        line(from: start, count: count)
    }
}
#endif
