import Foundation
import LinuxPortal
import PlatformServices
import XCTest

final class NotificationSmokeTests: XCTestCase {
    func testNotificationsInADesktopSession() throws {
        guard let driver = ProcessInfo.processInfo.environment["LOOM_NOTIFICATION_SMOKE"] else { throw XCTSkip("LOOM_NOTIFICATION_SMOKE is not set") }
        XCTAssertTrue(LinuxPlatform.install())
        let center = Platform.current.notifications
        let delegate = Log()
        center.delegate = delegate
        let reply = PlatformNotificationReplyAction(identifier: "reply", title: "Reply", buttonTitle: "Send", placeholder: "Message")
        center.setCategories([PlatformNotificationCategory(identifier: "message", reply: reply)])

        func post(_ identifier: String, _ title: String) {
            let posted = expectation(description: title)
            let request = PlatformNotificationRequest(identifier: identifier, title: title, body: "1 < 2 & 3", categoryIdentifier: "message", userInfo: ["accountId": Int64(1)])
            center.post(request) { error in
                XCTAssertNil(error)
                posted.fulfill()
            }
            wait(for: [posted], timeout: 20)
        }
        func check(_ step: String, shown: String, delivered: [String], log: [String]) throws {
            let count = try runDriver(driver, "count-" + step)
            var identifiers: [String] = []
            let listed = expectation(description: step)
            center.delivered {
                identifiers = $0.map(\.identifier)
                listed.fulfill()
            }
            wait(for: [listed], timeout: 10)
            print("notification smoke: \(step): shown \(count), delivered \(identifiers), events \(delegate.log)")
            XCTAssertEqual(count, shown, step)
            XCTAssertEqual(identifiers, delivered, step)
            XCTAssertEqual(delegate.log, log, step)
            delegate.log = []
        }
        func respond(_ step: String) throws {
            let received = expectation(description: step)
            delegate.onResponse = { received.fulfill() }
            _ = try runDriver(driver, step)
            wait(for: [received], timeout: 10)
        }

        post("m1", "Первое")
        try check("post", shown: "1", delivered: ["m1"], log: ["delivered m1"])
        post("m1", "Второе")
        try check("replace", shown: "1", delivered: ["m1"], log: ["delivered m1"])
        try respond("click")
        try check("click", shown: "0", delivered: [], log: ["opened m1"])
        post("m2", "Третье")
        center.removeDelivered(identifiers: ["m2"])
        try check("clear", shown: "0", delivered: [], log: ["delivered m2"])
        post("m3", "Четвёртое")
        _ = try runDriver(driver, "restart")
        try check("restart", shown: "0", delivered: [], log: ["delivered m3"])
        post("m4", "Пятое")
        try check("post-after-restart", shown: "1", delivered: ["m4"], log: ["delivered m4"])
        _ = try runDriver(driver, "reply-server")
        post("m5", "Шестое")
        try respond("reply")
        try check("reply", shown: "0", delivered: [], log: ["delivered m5", "replied(\"да\") m5"])
    }
}

private final class Log: PlatformNotificationsDelegate {
    var log: [String] = []
    var onResponse: (() -> Void)?

    func platformNotificationDelivered(_ notification: PlatformDeliveredNotification) { log.append("delivered " + notification.identifier) }

    func platformNotification(_ notification: PlatformDeliveredNotification, didReceive response: PlatformNotificationResponse) {
        log.append("\(response) " + notification.identifier)
        onResponse?()
    }
}
