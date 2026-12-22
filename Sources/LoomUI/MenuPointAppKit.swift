import AppKit
import LoomCore

extension LoomView: @MainActor LoomMenuPointHost {
    func menuPointArguments(_ e: Element, _ event: NSEvent) -> [Value] {
        menuPointArguments(e, at: convert(event.locationInWindow, from: nil))
    }

    func menuSegments(_ e: Element, at point: CGPoint) -> (x: CGFloat, slots: [CGRect])? {
        guard let layer = e.renderObject as? SegmentsLayer else { return nil }
        return (layer.convert(point, from: content).x, layer.slotFrames)
    }

    func tapModifiers(onPress: Bool) -> Value {
        let event = onPress ? LoomOpeningPress.event(for: self) : activationEvent
        return LoomView.keyModifiers(event?.modifierFlags ?? [])
    }

    @_spi(LoomTools) public func automationMenu(_ element: Element, at local: CGPoint? = nil) -> Bool {
        guard automationVisible(element), let target = menuTarget(element) else { return false }
        let location = convert(menuPoint(element, at: local), to: nil)
        guard let event = NSEvent.mouseEvent(with: .rightMouseDown, location: location, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                             windowNumber: window?.windowNumber ?? 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) else { return false }
        return openMenu(target, event: event)
    }
}
