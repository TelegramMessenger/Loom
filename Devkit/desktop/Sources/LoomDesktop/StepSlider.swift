import Foundation
import LoomCore

struct StepChoice {
    static let hold = 1.0

    let element: Element
    var position: CGFloat
    var reported: Int
    var host: Int
    var until: Double?

    func holds(at time: Double) -> Bool {
        let s = element.style
        guard let until, time < until, !s.disabled, reported < s.stepCount else { return false }
        return LoomStepSliderGeometry.index(of: s.value, count: s.stepCount) != reported
    }
}

extension Painter {
    private func markers(_ e: Element) -> [TextBlock] {
        LoomStepOption.markers(e.style.markers).map { type.line("A", palette.face(FontSpec(size: $0)), Ink(0, 0, 0)) }
    }

    private func track(_ e: Element, _ markers: [TextBlock]) -> LoomStepSliderGeometry {
        let s = e.style
        return LoomStepSliderGeometry(size: e.frame.size, count: s.stepCount, insets: s.logicalPadding, titled: s.stepsTitled, markerWidths: markers.map(\.size.width), scale: CGFloat(scale))
    }

    func track(_ e: Element) -> LoomStepSliderGeometry { track(e, markers(e)) }

    func steps(_ e: Element, _ canvas: Canvas) {
        let s = e.style, markers = markers(e), track = track(e, markers)
        guard track.count > 0 else { return }
        let width = e.frame.width, mirrored = s.flipsForRightToLeft
        var c = canvas
        if mirrored { c.t = Affine.scale(-1, 1).then(.translation(Double(width), 0)).then(canvas.t) }
        func place(_ r: CGRect) -> CGRect { mirrored ? CGRect(x: width - r.maxX, y: r.minY, width: r.width, height: r.height) : r }
        func write(_ block: TextBlock, _ frame: CGRect, _ ink: Ink) {
            let r = place(frame)
            c.text(block, x: Double(r.minX), y: Double(r.minY), width: Double(r.width), align: .start, tint: ink)
        }
        let choice = stepChoice.flatMap { $0.element === e ? $0 : nil }
        if let until = choice?.until { again(max(0, until - time)) }
        let position = min(choice?.position ?? CGFloat(LoomStepSliderGeometry.index(of: s.value, count: s.stepCount)), CGFloat(track.count - 1))
        let knob = track.thumbRect(at: position), line = track.lineRect, marks = track.marks
        let on = palette.ink(s.tint, "accent"), off = palette.ink(s.offTint, "secondary"), card = palette.ink(.token("card"), "card")
        c.fill(place(CGRect(x: line.minX, y: line.minY, width: knob.midX - line.minX, height: line.height)), on)
        c.fill(place(CGRect(x: knob.midX, y: line.minY, width: line.maxX - knob.midX, height: line.height)), off)
        for step in marks { c.fill(place(track.squareRect(step)), card) }
        for step in marks {
            c.fill(place(track.dotRect(step)), Radii(Double(LoomStepSliderGeometry.dot) / 2), LoomStepSliderGeometry.isPassed(step, at: position) ? on : off)
        }
        let text = palette.ink(.token("text"), "text")
        for (index, block) in markers.enumerated() { write(block, track.markerRect(index, size: block.size), text) }
        if s.stepsTitled, track.per > 0 {
            let face = palette.face(FontSpec(size: 12)), secondary = palette.ink(.token("secondary"), "secondary")
            var next = 0
            for (step, option) in LoomStepOption.read(s.steps).enumerated() where !option.title.isEmpty || !option.image.isEmpty {
                guard step >= next || step == track.count - 1 else { continue }
                next = step + track.titleStride
                let block = type.line(option.title, face, Ink(0, 0, 0))
                guard track.count > 1 else {
                    write(block, track.captionRect(size: block.size), secondary)
                    continue
                }
                let picture: CGSize? = option.image.isEmpty ? nil : images.size(option.image) ?? .zero
                let frames = track.titleRects(step, title: block.size, image: picture)
                if let frame = frames.image, !frame.isEmpty { image(e, self.face(e, option.image), c, place(frame), Radii()) }
                write(block, frames.title, secondary)
            }
        }
        if drawGlassStep(e, c, place(knob)) { return }
        c.fill(place(knob), Radii(10), Ink(1, 1, 1), border: 0.5, borderInk: palette.ink(.token("separator"), "separator"))
    }
}
