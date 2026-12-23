#if DEBUG || LOOM_BENCH || LOOM_PORTABLE
import Foundation

struct GPUIPathCommand: Equatable {
    enum Verb: UInt32 { case move, line, quadratic, cubic, close }
    var verb: Verb
    var first = CGPoint.zero
    var second = CGPoint.zero
    var third = CGPoint.zero
}

final class GPUIOutline {
    let commands: [GPUIPathCommand]
    let box: CGRect

    init(_ commands: [GPUIPathCommand]) {
        self.commands = commands
        var low = CGPoint(x: CGFloat.infinity, y: .infinity), high = CGPoint(x: -CGFloat.infinity, y: -.infinity)
        func reach(_ point: CGPoint) {
            low = CGPoint(x: min(low.x, point.x), y: min(low.y, point.y))
            high = CGPoint(x: max(high.x, point.x), y: max(high.y, point.y))
        }
        for command in commands where command.verb != .close {
            reach(command.first)
            if command.verb == .quadratic || command.verb == .cubic { reach(command.second) }
            if command.verb == .cubic { reach(command.third) }
        }
        box = low.x <= high.x ? CGRect(x: low.x, y: low.y, width: high.x - low.x, height: high.y - low.y) : .null
    }

    func matches(_ other: GPUIOutline) -> Bool {
        commands.count == other.commands.count && zip(commands, other.commands).allSatisfy { $0.verb == $1.verb }
    }

    func mixed(with other: GPUIOutline, by part: Double) -> GPUIOutline {
        let part = CGFloat(part)
        guard part != 0 else { return self }
        func mix(_ from: CGPoint, _ to: CGPoint) -> CGPoint { CGPoint(x: from.x + (to.x - from.x) * part, y: from.y + (to.y - from.y) * part) }
        return GPUIOutline(zip(commands, other.commands).map { from, to in
            GPUIPathCommand(verb: from.verb, first: mix(from.first, to.first), second: mix(from.second, to.second), third: mix(from.third, to.third))
        })
    }
}
#endif
