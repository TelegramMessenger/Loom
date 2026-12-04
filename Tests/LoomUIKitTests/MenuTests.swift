#if os(iOS)
import LoomPlatform
import XCTest
@testable import LoomCore
@testable import LoomUI

final class MenuTests: XCTestCase {
    private static let document = """
    state opened = 0
    state picked = []
    on pick(path) { picked = path }
    VStack(spacing: 0) {
        Rect().frame(width: 200, height: 60).background("#000000").onTap {}.onMenu { opened += 1 }.accessibilityLabel("Message").id("row")
        Rect().frame(width: 200, height: 60).background("#333333").id("plain")
    }
    """

    private static let entries = [
        LoomMenuEntry(title: "Reply"),
        LoomMenuEntry(title: "Forward", enabled: false),
        LoomMenuEntry(title: "", separator: true),
        LoomMenuEntry(title: "Move", submenu: [LoomMenuEntry(title: "Inbox"), LoomMenuEntry(title: "Archive")]),
        LoomMenuEntry(title: "Delete"),
    ]

    private static let picking: [LoomMenuEntry] = {
        var move = LoomMenuEntry(title: "Move", submenu: [LoomMenuEntry(title: "Inbox"), LoomMenuEntry(title: "Archive")])
        move.picksWithSubmenu = true
        var label = LoomMenuEntry(title: "Label", loadSubmenu: { $0([LoomMenuEntry(title: "Red")]) })
        label.picksWithSubmenu = true
        return [LoomMenuEntry(title: "Reply"), move, label]
    }()

    override func tearDown() {
        LoomMenuPresenter.closeAll()
        super.tearDown()
    }

    private func show(_ presenter: LoomMenuPresenter, in host: LoomHost) throws -> (UIEditMenuInteraction, UIMenu) {
        presenter.show(event: host.event(.leftMouseDown, at: try center(host, "row")), from: host.view)
        let interaction = try XCTUnwrap(host.view.interactions.compactMap { $0 as? UIEditMenuInteraction }.first)
        let delegate = try XCTUnwrap(interaction.delegate)
        let configuration = UIEditMenuConfiguration(identifier: nil, sourcePoint: .zero)
        let menu = try XCTUnwrap(delegate.editMenuInteraction?(interaction, menuFor: configuration, suggestedActions: []))
        return (interaction, menu)
    }

    private func action(_ title: String, in element: UIMenuElement) -> UIAction? {
        if let action = element as? UIAction { return action.title == title ? action : nil }
        guard let menu = element as? UIMenu else { return nil }
        return menu.children.lazy.compactMap { self.action(title, in: $0) }.first
    }

    func testASecondaryClickRunsTheDocumentMenu() throws {
        let host = try LoomHost(Self.document)
        XCTAssertTrue(host.view.contextPress(with: host.event(.rightMouseDown, at: try center(host, "row"))))
        host.view.updateNow()
        XCTAssertEqual(host.view.runtime.value(of: "opened")?.asInt, 1)
        XCTAssertFalse(host.view.contextPress(with: host.event(.rightMouseDown, at: try center(host, "plain"))))
        XCTAssertEqual(host.view.runtime.value(of: "opened")?.asInt, 1)
    }

    func testVoiceOverShowMenuRunsTheDocumentMenu() throws {
        let host = try LoomHost(Self.document)
        let element = try XCTUnwrap(host.view.accessibilityElements?.compactMap { $0 as? LoomAccessibilityElement }.first { $0.accessibilityLabel == "Message" })
        let show = try XCTUnwrap(element.accessibilityCustomActions?.first { $0.name == "Show Menu" })
        XCTAssertEqual(show.actionHandler?(show), true)
        host.view.updateNow()
        XCTAssertEqual(host.view.runtime.value(of: "opened")?.asInt, 1)
    }

    func testAPresenterBuildsAUIMenuFromItsEntries() throws {
        let host = try LoomHost(Self.document)
        let presenter = LoomMenuPresenter(entries: Self.entries)
        var shown = 0
        presenter.onShow = { shown += 1 }
        let (_, menu) = try show(presenter, in: host)
        XCTAssertEqual(shown, 1)
        XCTAssertTrue(LoomMenuPresenter.isShown)
        let sections = menu.children.compactMap { $0 as? UIMenu }
        XCTAssertEqual(sections.count, 2)
        XCTAssertTrue(sections.allSatisfy { $0.options.contains(.displayInline) })
        XCTAssertEqual(sections[0].children.map(\.title), ["Reply", "Forward"])
        XCTAssertEqual(sections[1].children.map(\.title), ["Move", "Delete"])
        let reply = try XCTUnwrap(sections[0].children[0] as? UIAction)
        let forward = try XCTUnwrap(sections[0].children[1] as? UIAction)
        XCTAssertFalse(reply.attributes.contains(.disabled))
        XCTAssertTrue(forward.attributes.contains(.disabled))
        let move = try XCTUnwrap(sections[1].children[0] as? UIMenu)
        XCTAssertFalse(move.options.contains(.displayInline))
        XCTAssertEqual(move.children.map(\.title), ["Inbox", "Archive"])
        XCTAssertTrue(move.children.allSatisfy { $0 is UIAction })
    }

    func testPickingAnActionRunsTheDocumentHandlerAndCloses() throws {
        let host = try LoomHost(Self.document)
        let presenter = LoomMenuPresenter(entries: Self.entries)
        var closes = 0
        presenter.onPick = { path in _ = host.view.handle("pick", [.list(path.map { .int($0) })]) }
        presenter.onClose = { closes += 1 }
        let (_, menu) = try show(presenter, in: host)
        UIButton().sendAction(try XCTUnwrap(action("Archive", in: menu)))
        XCTAssertEqual(host.view.runtime.value(of: "picked"), .list([.int(3), .int(1)]))
        XCTAssertTrue(presenter.isClosed)
        XCTAssertEqual(closes, 1)
        XCTAssertFalse(LoomMenuPresenter.isShown)
        XCTAssertFalse(host.view.interactions.contains { $0 is UIEditMenuInteraction })
    }

    func testADisabledActionDoesNotPick() throws {
        let host = try LoomHost(Self.document)
        let presenter = LoomMenuPresenter(entries: Self.entries)
        var picks: [[Int]] = []
        presenter.onPick = { picks.append($0) }
        let (_, menu) = try show(presenter, in: host)
        UIButton().sendAction(try XCTUnwrap(action("Forward", in: menu)))
        XCTAssertEqual(picks, [])
        XCTAssertFalse(presenter.isClosed)
        UIButton().sendAction(try XCTUnwrap(action("Reply", in: menu)))
        XCTAssertEqual(picks, [[0]])
    }

    func testARefusedPickInTheActionSheetClosesTheMenu() throws {
        let host = try LoomHost(Self.document)
        let root = UIViewController()
        host.window.rootViewController = root
        host.window.makeKeyAndVisible()
        defer { host.window.isHidden = true }
        let presenter = LoomMenuPresenter(entries: Self.entries)
        var picks: [[Int]] = []
        var closes = 0
        presenter.shouldPick = { _, _ in false }
        presenter.onPick = { picks.append($0) }
        presenter.onClose = { closes += 1 }
        presenter.showSheet(from: host.view, at: try center(host, "row"))
        let alert = try XCTUnwrap(root.presentedViewController as? UIAlertController)
        XCTAssertEqual(alert.actions.map(\.title), ["Reply", "Forward", "Move", "Delete", LoomMenuPresenter.cancelTitle])
        XCTAssertTrue(LoomMenuPresenter.isShown)
        let sheet = try XCTUnwrap(presenter.presentation as? LoomMenuSheet)
        sheet.choose(Self.entries[0], path: [0], from: host.view, at: .zero)
        XCTAssertEqual(picks, [])
        XCTAssertTrue(presenter.isClosed)
        XCTAssertEqual(closes, 1)
        XCTAssertFalse(LoomMenuPresenter.isShown)
        XCTAssertNil(presenter.presentation)
    }

    func testASheetActionWhoseViewIsGoneClosesTheMenu() throws {
        let host = try LoomHost(Self.document)
        let root = UIViewController()
        host.window.rootViewController = root
        host.window.makeKeyAndVisible()
        defer { host.window.isHidden = true }
        let presenter = LoomMenuPresenter(entries: Self.entries)
        var closes = 0
        presenter.onClose = { closes += 1 }
        presenter.showSheet(from: host.view, at: try center(host, "row"))
        let sheet = try XCTUnwrap(presenter.presentation as? LoomMenuSheet)
        sheet.choose(Self.entries[3], path: [3], from: nil, at: .zero)
        XCTAssertTrue(presenter.isClosed)
        XCTAssertEqual(closes, 1)
        XCTAssertFalse(LoomMenuPresenter.isShown)
    }

    func testASheetWithNoControllerToPresentFromClosesWithoutShowing() throws {
        let host = try LoomHost(Self.document)
        defer { host.window.isHidden = true }
        XCTAssertNil(host.window.rootViewController)
        let presenter = LoomMenuPresenter(entries: Self.entries)
        var events: [String] = []
        presenter.onShow = { events.append("show") }
        presenter.onClose = { events.append("close") }
        presenter.showSheet(from: host.view, at: try center(host, "row"))
        XCTAssertEqual(events, ["close"])
        XCTAssertTrue(presenter.isClosed)
        XCTAssertNil(presenter.presentation)
        XCTAssertFalse(LoomMenuPresenter.shown.contains { $0.presenter === presenter })
    }

    func testASubmenuEntryThatPicksOffersItsOwnPickFirst() throws {
        let host = try LoomHost(Self.document)
        let presenter = LoomMenuPresenter(entries: Self.picking)
        var picks: [[Int]] = []
        presenter.onPick = { picks.append($0) }
        let (_, menu) = try show(presenter, in: host)
        let move = try XCTUnwrap(menu.children[1] as? UIMenu)
        XCTAssertEqual(move.children.map(\.title), ["Move", "Inbox", "Archive"])
        XCTAssertTrue(move.children.allSatisfy { $0 is UIAction })
        let label = try XCTUnwrap(menu.children[2] as? UIMenu)
        XCTAssertEqual(label.children.count, 2)
        XCTAssertEqual((label.children[0] as? UIAction)?.title, "Label")
        XCTAssertTrue(label.children[1] is UIDeferredMenuElement)
        UIButton().sendAction(try XCTUnwrap(move.children[0] as? UIAction))
        XCTAssertEqual(picks, [[1]])
        XCTAssertTrue(presenter.isClosed)

        let again = LoomMenuPresenter(entries: Self.picking)
        again.onPick = { picks.append($0) }
        let (_, reopened) = try show(again, in: host)
        UIButton().sendAction(try XCTUnwrap(action("Archive", in: reopened)))
        XCTAssertEqual(picks, [[1], [1, 1]])
    }

    func testASheetSubmenuOfAnEntryThatPicksOffersItsOwnPickFirst() throws {
        let host = try LoomHost(Self.document)
        let root = UIViewController()
        host.window.rootViewController = root
        host.window.makeKeyAndVisible()
        defer {
            root.dismiss(animated: false)
            host.window.isHidden = true
        }
        let presenter = LoomMenuPresenter(entries: Self.picking)
        var picks: [[Int]] = []
        presenter.onPick = { picks.append($0) }
        let sheet = LoomMenuSheet(presenter: presenter)
        sheet.choose(Self.picking[1], path: [1], from: host.view, at: .zero)
        let alert = try XCTUnwrap(root.presentedViewController as? UIAlertController)
        XCTAssertEqual(alert.actions.map(\.title), ["Move", "Inbox", "Archive", LoomMenuPresenter.cancelTitle])
        sheet.pick(Self.picking[1], path: [1])
        XCTAssertEqual(picks, [[1]])
        XCTAssertTrue(presenter.isClosed)
    }

    func testALoadedSheetSubmenuOfAnEntryThatPicksOffersItsOwnPickOrPicksWhenEmpty() throws {
        let host = try LoomHost(Self.document)
        let root = UIViewController()
        host.window.rootViewController = root
        host.window.makeKeyAndVisible()
        defer {
            root.dismiss(animated: false)
            host.window.isHidden = true
        }
        LoomMenuSheet(presenter: LoomMenuPresenter(entries: Self.picking)).choose(Self.picking[2], path: [2], from: host.view, at: .zero)
        let alert = try XCTUnwrap(root.presentedViewController as? UIAlertController)
        XCTAssertEqual(alert.actions.map(\.title), ["Label", "Red", LoomMenuPresenter.cancelTitle])

        var tags = LoomMenuEntry(title: "Tags", loadSubmenu: { $0([]) })
        tags.picksWithSubmenu = true
        let plain = LoomMenuEntry(title: "Plain", loadSubmenu: { $0([]) })
        let presenter = LoomMenuPresenter(entries: [tags, plain])
        var picks: [[Int]] = []
        presenter.onPick = { picks.append($0) }
        LoomMenuSheet(presenter: presenter).choose(tags, path: [0], from: host.view, at: .zero)
        XCTAssertEqual(picks, [[0]])
        XCTAssertTrue(presenter.isClosed)
        let other = LoomMenuPresenter(entries: [tags, plain])
        other.onPick = { picks.append($0) }
        LoomMenuSheet(presenter: other).choose(plain, path: [1], from: host.view, at: .zero)
        XCTAssertEqual(picks, [[0]])
        XCTAssertTrue(other.isClosed)
    }

    func testAnEmptyLoadedSubmenuShowsADisabledPlaceholderUnlessItsEntryPicks() throws {
        var loaded: [LoomMenuEntry] = []
        var tags = LoomMenuEntry(title: "Tags", loadSubmenu: { $0(loaded) })
        tags.picksWithSubmenu = true
        let plain = LoomMenuEntry(title: "Plain", loadSubmenu: { $0(loaded) })
        let host = try LoomHost(Self.document)
        let presenter = LoomMenuPresenter(entries: [tags, plain])
        var picks: [[Int]] = []
        presenter.onPick = { picks.append($0) }
        var providers: [(@escaping ([UIMenuElement]) -> Void) -> Void] = []
        presenter.makeDeferredElement = { provider in
            providers.append(provider)
            return UIDeferredMenuElement(provider)
        }
        let (_, menu) = try show(presenter, in: host)
        XCTAssertEqual(menu.children.map(\.title), ["Tags", "Plain"])
        let tagsMenu = try XCTUnwrap(menu.children[0] as? UIMenu)
        XCTAssertTrue(tagsMenu.children[0] is UIAction)
        XCTAssertTrue(tagsMenu.children[1] is UIDeferredMenuElement)
        let plainMenu = try XCTUnwrap(menu.children[1] as? UIMenu)
        XCTAssertEqual(plainMenu.children.count, 1)
        XCTAssertTrue(plainMenu.children[0] is UIDeferredMenuElement)
        let tagsProvider = try XCTUnwrap(providers.dropLast().last)
        let plainProvider = try XCTUnwrap(providers.last)
        func load(_ provider: (@escaping ([UIMenuElement]) -> Void) -> Void) throws -> [UIMenuElement] {
            var result: [UIMenuElement]?
            provider { result = $0 }
            return try XCTUnwrap(result)
        }
        for empty in [[], [LoomMenuEntry(title: "", separator: true)]] {
            loaded = empty
            let placeholder = try load(plainProvider)
            XCTAssertEqual(placeholder.map(\.title), [LoomMenuPresenter.emptySubmenuTitle])
            let action = try XCTUnwrap(placeholder.first as? UIAction)
            XCTAssertTrue(action.attributes.contains(.disabled))
            UIButton().sendAction(action)
            XCTAssertTrue(try load(tagsProvider).isEmpty)
        }
        XCTAssertEqual(picks, [])
        XCTAssertFalse(presenter.isClosed)
        loaded = [LoomMenuEntry(title: "Red")]
        let red = try load(plainProvider)
        XCTAssertEqual(red.map(\.title), ["Red"])
        UIButton().sendAction(try XCTUnwrap(red.first as? UIAction))
        XCTAssertEqual(picks, [[1, 0]])
    }

    func testUpdatingTheEntriesRebuildsTheMenu() throws {
        let host = try LoomHost(Self.document)
        let source = NSObject()
        let presenter = LoomMenuPresenter(entries: Self.entries)
        presenter.rootSource = source
        let (interaction, _) = try show(presenter, in: host)
        presenter.update(source: source, entries: [LoomMenuEntry(title: "Undo"), LoomMenuEntry(title: "Redo", enabled: false)])
        let menu = try XCTUnwrap(interaction.delegate?.editMenuInteraction?(interaction, menuFor: UIEditMenuConfiguration(identifier: nil, sourcePoint: .zero), suggestedActions: []))
        XCTAssertEqual(menu.children.map(\.title), ["Undo", "Redo"])
        XCTAssertEqual((menu.children[1] as? UIAction)?.attributes.contains(.disabled), true)
    }
}
#endif
