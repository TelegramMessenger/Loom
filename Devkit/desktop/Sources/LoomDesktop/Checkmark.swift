import Foundation
import LoomCore

final class Checkmark {
    private static let fade = LoomCurve(kind: .timing("easeOut"), duration: 0.2, delay: 0)

    private var link: ElementLink
    private var turn = -1
    private var isOn = false
    private var from = (opacity: 0.0, scale: 0.0)
    private var start = -Double.infinity

    init(_ e: Element) { link = e.link }

    func update(_ e: Element, turn: Int, at time: Double) {
        let selected = e.style.value != 0, follows = turn == self.turn + 1 && link === e.link
        (link, self.turn) = (e.link, turn)
        if !follows {
            (isOn, start) = (selected, -.infinity)
        } else if isOn != selected {
            (from, isOn, start) = (pose(at: time), selected, time)
        }
    }

    func isMoving(at time: Double) -> Bool { time - start < (isOn ? PressScales.duration : Self.fade.duration) }

    func pose(at time: Double) -> (opacity: Double, scale: Double) {
        let elapsed = max(0, time - start), opacity = isOn ? 1.0 : 0, scale = isOn ? 1 : 0.2
        let left = elapsed < PressScales.duration ? PressScales.spring.remaining(at: elapsed) : 0
        return (from.opacity + (opacity - from.opacity) * Self.fade.progress(at: elapsed), scale + (from.scale - scale) * left)
    }
}

extension Painter {
    func checkmark(_ e: Element, _ look: Look, _ c: Canvas, _ rect: CGRect, turn: Int) {
        let mark = look.checkmark ?? Checkmark(e)
        look.checkmark = mark
        mark.update(e, turn: turn, at: time)
        if mark.isMoving(at: time) { again(1.0 / 60) }
        let pose = mark.pose(at: time), x = Double(rect.midX), y = Double(rect.midY)
        guard pose.opacity > 0 else { return }
        var c = c
        c.alpha *= pose.opacity
        c.t = Affine.translation(-x, -y).then(.scale(pose.scale, pose.scale)).then(.translation(x, y)).then(c.t)
        image(e, ShownContent.Face(name: e.style.checkmark, tint: palette.ink(e.style.tint)), c, rect, Radii())
    }
}
