#if os(iOS)
import LoomPlatform
import XCTest
@testable import LoomCore
@testable import LoomUI

final class TimePickerTests: XCTestCase {
    private static let alarm = """
    state alarm = ["hours": 9, "minutes": 30]
    state changes = 0
    VStack { TimePicker(time: alarm).onChange { alarm = newValue; changes += 1 }.accessibilityLabel("Alarm").id("time") }
    """

    private static var utc: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? calendar.timeZone
        return calendar
    }

    private func picker(_ host: LoomHost) throws -> LoomTimePickerView {
        try XCTUnwrap(host.view.descendants.compactMap { $0 as? LoomTimePickerView }.first)
    }

    private func field(_ host: LoomHost, _ key: String) -> Int? {
        guard case let .record(fields)? = host.view.runtime.value(of: "alarm") else { return nil }
        return fields[key]?.asInt
    }

    func testThePickerIsACompactTimeDatePicker() throws {
        let host = try LoomHost(Self.alarm)
        let picker = try picker(host)
        let date = picker.datePicker
        XCTAssertEqual(date.datePickerMode, .time)
        XCTAssertEqual(date.preferredDatePickerStyle, .compact)
        XCTAssertEqual(date.accessibilityLabel, "Alarm")
        let shown = Self.utc.dateComponents([.hour, .minute], from: date.date)
        XCTAssertEqual(shown.hour, 9)
        XCTAssertEqual(shown.minute, 30)
    }

    func testPickingATimeUpdatesTheDocument() throws {
        let host = try LoomHost(Self.alarm)
        let date = try picker(host).datePicker
        date.date = try XCTUnwrap(Self.utc.date(from: DateComponents(year: 2001, month: 1, day: 1, hour: 7, minute: 45)))
        date.fire(.valueChanged)
        host.view.updateNow()
        XCTAssertEqual(field(host, "hours"), 7)
        XCTAssertEqual(field(host, "minutes"), 45)
        XCTAssertEqual(host.view.runtime.value(of: "changes")?.asInt, 1)
        host.view.runtime.set("alarm", .record(["hours": .int(18), "minutes": .int(5)]))
        host.view.updateNow()
        let shown = Self.utc.dateComponents([.hour, .minute], from: date.date)
        XCTAssertEqual(shown.hour, 18)
        XCTAssertEqual(shown.minute, 5)
        XCTAssertEqual(host.view.runtime.value(of: "changes")?.asInt, 1)
    }

    func testThePickerTakesNoKeyboardFocusFromTheFields() throws {
        let host = try LoomHost("""
        state alarm = ["hours": 9, "minutes": 30]
        state name = ""
        VStack {
            TimePicker(time: alarm).id("time")
            TextField("Name", text: $name).frame(width: 200, height: 30)
        }
        """)
        host.window.makeKeyAndVisible()
        defer { host.window.isHidden = true }
        let field = try XCTUnwrap(host.view.firstTextInputResponder() as? UITextField)
        XCTAssertTrue(field.becomeFirstResponder())
        host.view.focus(try XCTUnwrap(host.view.element(id: "time")))
        XCTAssertTrue(host.view.isFirstResponder)
        XCTAssertFalse(field.isFirstResponder)
        XCTAssertNil(host.view.textInputResponder(id: "time"))
    }

    func testThePickerFillsItsSlot() throws {
        let host = try LoomHost(Self.alarm)
        let picker = try picker(host)
        let slot = try host.frame(of: "time")
        XCTAssertEqual(slot.size, CGSize(width: 120, height: 30))
        picker.layoutIfNeeded()
        XCTAssertEqual(picker.superview?.convert(picker.frame, to: host.view), host.view.rect(of: try XCTUnwrap(host.view.element(id: "time"))))
        let date = picker.datePicker.frame
        let fitting = picker.datePicker.systemLayoutSizeFitting(UIView.layoutFittingCompressedSize)
        XCTAssertGreaterThan(fitting.width, 40)
        XCTAssertGreaterThan(fitting.height, 20)
        XCTAssertEqual(date.size, CGSize(width: min(fitting.width, 120), height: fitting.height))
        XCTAssertEqual(date.midX, 60, accuracy: 1)
        XCTAssertEqual(date.midY, 15, accuracy: 1)
    }
}

extension UIControl {
    func fire(_ events: UIControl.Event) {
        for case let target as NSObject in allTargets.map(\.base) {
            for name in actions(forTarget: target, forControlEvent: events) ?? [] {
                _ = target.perform(NSSelectorFromString(name), with: self)
            }
        }
    }
}
#endif
