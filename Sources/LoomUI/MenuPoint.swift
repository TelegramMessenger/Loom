import LoomPlatform
import LoomCore

extension LoomView {
    func menuPointArguments(_ e: Element, _ event: LoomInputEvent) -> [Value] {
        let point = convert(event.locationInWindow, from: nil)
        let frame = absoluteFrame(e)
        return [.double(Double(point.x - frame.minX)), .double(Double(point.y - frame.minY)), .double(Double(point.x)), .double(Double(point.y))]
    }

    func tapPointArguments(_ e: Element, _ local: CGPoint?) -> [Value] {
        guard e.style.tapPoint else { return [] }
        let frame = absoluteFrame(e)
        let point = local ?? CGPoint(x: frame.width / 2, y: frame.height / 2)
        return [.double(Double(point.x)), .double(Double(point.y)), .double(Double(frame.minX + point.x)), .double(Double(frame.minY + point.y))]
    }

    @_spi(LoomTools) public func automationMenu(_ element: Element, at local: CGPoint? = nil) -> Bool {
        guard automationVisible(element), let target = menuTarget(element) else { return false }
        let frame = absoluteFrame(element)
        let point = local.map { CGPoint(x: frame.minX + $0.x, y: frame.minY + $0.y) } ?? CGPoint(x: frame.midX, y: frame.midY)
        let location = convert(point, to: nil)
        guard let event = automationMenuEvent(at: location) else { return false }
        return openMenu(target, event: event)
    }
}
