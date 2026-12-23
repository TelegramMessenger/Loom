#if LOOM_CAPTURE && (os(Linux) || os(Windows))
import CLoomHost
import Foundation
import LoomCore
@_spi(LoomDesktop) import LoomTools

enum DesktopDocumentTests {
    private static var runOnce: (() -> Void)?

    static func run(_ path: URL, options: Options) throws -> LoomTestReport {
        guard runOnce == nil else { throw Failure("a desktop test run is already active") }
        let image = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        defer { try? FileManager.default.removeItem(at: image) }
        var result: Result<LoomTestReport, Error>?
        runOnce = {
            result = Result {
                try LoomTestReport.run(path, filter: options.filter, scenario: options.scenario) { url in
                    var file = try Options([url.path])
                    file.prelude = options.prelude ?? file.prelude
                    let prelude = try Prelude.cached(file.prelude)
                    let registry = try LoomPortableCheck.fixtureRegistry(for: url, base: prelude.libraries)
                    let document = try LoomTestReport.compileFixture(url) {
                        try Screen.compile(url, prelude: prelude, source: $0, registry: registry)
                    }
                    return { try DesktopTestScreen(document, registry: registry, scenario: $0, options: file) }
                }
            }
        }
        defer { runOnce = nil }
        let captured = loom_host_capture(image.path, 16, 16, Float(options.scale), { _, _, _, _ in }, { _, _, _, _, _, _ in },
                                         { _, _, _, _, _ in }, { _, _, _ in }, { _ in
            DesktopDocumentTests.runOnce?()
            return false
        })
        guard captured, let result else { throw Failure("could not start the headless desktop test host") }
        return try result.get()
    }
}

private final class DesktopTestScreen: LoomTestScreen {
    let test: LoomTestState
    let screen: Screen
    let scale: Double
    var runtime: LoomRuntime { screen.runtime }

    init(_ document: Document, registry: LoomLibraries, scenario: LoomScenario, options: Options) throws {
        let test = try LoomTestState(scenario, for: document, registry: registry)
        self.test = test
        scale = options.scale
        var settings = options
        settings.size = test.size(for: document)
        var values = Scenario()
        values.state = scenario.state
        values.strings = scenario.strings
        values.theme = scenario.theme
        values.rightToLeft = scenario.direction == "rtl"
        let fixture = Screen.Fixture(document: document, scenario: values, registry: registry,
                                     libraries: { test.libraries($0, for: document) }, prepare: test.installClocks)
        screen = try Screen(settings, fixture: fixture)
        screen.clock.uptime = { test.seconds }
        screen.emitted = { name, args in
            test.record(name, args)
            return true
        }
        update()
    }

    func update() {
        screen.frame(screen.initialSize, scale: scale, time: test.seconds)
    }

    func settle() {
        _ = RunLoop.current.run(mode: .default, before: .distantPast)
        update()
    }

    private static let advice = LoomElementReach.Advice(outside: "scroll to it with scroll(…) or set width and height in the mock file",
                                                        clipped: "scroll to it with scroll(…, id:)")

    func pinShift(_ element: Element) -> CGFloat {
        var shift: CGFloat = 0
        var row = element
        while let loop = row.parent {
            if let pin = PinnedRow(loop), pin.row === row { shift += pin.dy }
            row = loop
        }
        return shift
    }

    func isVisible(_ element: Element) -> Bool { screen.reach(element).isVisible }
    func hiddenReason(_ element: Element) -> String? { screen.reach(element).hiddenReason(Self.advice) }
    func tapProblem(_ element: Element) -> String? { screen.reach(element).tapProblem(Self.advice, responds: Screen.interactive) }

    func tap(_ element: Element, at local: CGPoint?) -> Bool {
        guard isVisible(element) else { return false }
        if element.style.disabled || screen.isBusy(element) { return true }
        guard Screen.interactive(element) else { return false }
        let point = local ?? CGPoint(x: element.frame.width / 2, y: element.frame.height / 2)
        screen.activate(element, point, screen.window(element).apply(point), 0)
        return true
    }

    func enter(_ text: String, into element: Element) -> Bool {
        if !element.style.secretField.isEmpty {
            screen.focusControl(element)
            guard screen.editing else { return false }
            screen.type(text)
            return true
        }
        let value = Value.string(element.style.text + text)
        if element.style.binding != nil {
            runtime.writeBinding(element, value)
        } else if let action = element.style.onChange {
            runtime.perform(action: action, on: element, arguments: [value])
        } else {
            return false
        }
        return true
    }

    func openMenu(of element: Element, at local: CGPoint?) -> Bool {
        guard let target = sequence(first: element, next: { $0.parent }).first(where: Screen.opensMenu),
              let action = target.style.onMenu else { return false }
        let point = screen.window(element).apply(local ?? CGPoint(x: element.frame.width / 2, y: element.frame.height / 2))
        screen.showMenu(target, action, screen.window(target).inverse?.apply(point) ?? .zero, point)
        return true
    }

    func focus(on element: Element) { screen.focusControl(element) }

    func press(_ key: String) -> Bool {
        guard let chord = LoomKeyChord(key) else { return false }
        let name = HostKeystroke.key(chord.key)
        var mask: UInt32 = 0
        if chord.modifiers.contains(.shift) { mask |= 1 }
        if chord.modifiers.contains(.control) { mask |= 2 | 16 }
        if chord.modifiers.contains(.option) { mask |= 4 }
        if chord.modifiers.contains(.command) { mask |= 8 }
        if !screen.takesShortcut(name, modifiers: mask), screen.editing || !screen.takes(name, modifiers: mask) {
            screen.key(name, modifiers: mask)
        }
        return true
    }

    func scroll(_ element: Element, by distance: Double) {
        let horizontal = element.kind == .hscroll
        let previous = horizontal ? element.scrollOffset.x : element.scrollOffset.y
        let upper = horizontal ? max(0, element.contentSize.width - element.frame.width) : element.maxScrollOffset
        let next = max(0, min(upper, previous + distance))
        screen.apply(ScrollStep(targetID: element.style.id, axis: horizontal ? .horizontal : .vertical,
                                newOffset: next, consumed: next - previous), to: element)
    }

    func select(_ index: Int, in element: Element) -> Bool {
        guard !element.style.disabled, !screen.isBusy(element) else { return false }
        screen.pick(element, index)
        return true
    }

    func move(_ element: Element, to index: Int) -> String? {
        guard !screen.isBusy(element) else { return "it is busy" }
        guard let (loop, row) = element.reorderableRow else { return "neither it nor a row around it is in a loop with .onMove { … }" }
        guard let from = loop.reorderIndex(of: row) else { return "its row is not realised; scroll(…) to it first" }
        guard let range = loop.movableRange(around: from) else { return "its row cannot move (.moveDisabled)" }
        guard range.contains(index) else { return "index \(index) is outside \(range.lowerBound)…\(range.upperBound), where its row can move" }
        if index == from { return nil }
        guard runtime.moveRow(loop, from: from, to: index) else { return "the loop refused the move" }
        screen.relayout()
        runtime.performMove(loop, from: from, to: index)
        return nil
    }
}
#endif
