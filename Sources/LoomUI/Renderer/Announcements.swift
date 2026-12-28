import LoomCore

public struct Announcements {
    private struct Line {
        let part: UInt32
        let text: String
        var ends: Double?
    }

    static let limit = 8

    private var lines: [Line] = []
    var row: String?
    private var last: UInt32 = 0
    private var focus: UInt64?

    public init() {}

    public mutating func add(_ text: String) {
        guard !text.isEmpty else { return }
        last = last % 1_000 + 1
        lines = lines.suffix(Self.limit - 1) + [Line(part: .max - last, text: text)]
    }

    mutating func clear() { lines = [] }

    mutating func nodes(at time: Double, on screen: Screen, focus: UInt64? = nil) -> (nodes: [Access.Node], next: Double?) {
        let holds = focus != self.focus
        self.focus = focus
        lines.removeAll { $0.ends.map { time >= $0 } ?? false }
        for i in lines.indices where !holds || lines[i].ends != nil { lines[i].ends = min(lines[i].ends ?? .infinity, time + BusySpeech.staysDone) }
        let said = lines.filter { $0.ends != nil }
        return (said.map { Access.Node(element: screen.runtime.root, screen: screen, part: $0.part, role: .text, label: $0.text, speaks: true) },
                said.count < lines.count ? time + 0.1 : said.compactMap(\.ends).min())
    }
}
