#if os(Windows) && LOOM_PLATFORM_SERVICES
import Foundation
import PlatformServices
import PlatformWindows
import WinSDK
import XCTest
@testable import WindowsClipboard

final class ProcessTests: XCTestCase {
    private let shell = HostProcessShell()

    override func setUp() {
        super.setUp()
        let before = SetThreadDpiAwarenessContext(DPI_AWARENESS_CONTEXT(bitPattern: -4))
        addTeardownBlock { SetThreadDpiAwarenessContext(before) }
    }

    private func open(style: Int32, extended: Int32 = 0) throws -> HWND {
        let name = Array("STATIC".utf16) + [0]
        let window = CreateWindowExW(DWORD(extended | WS_EX_NOACTIVATE), name, name, DWORD(bitPattern: style), -4000, -4000, 80, 80, nil, nil, nil, nil)
        let opened = try XCTUnwrap(window)
        addTeardownBlock { DestroyWindow(opened) }
        return opened
    }

    private func record(_ window: HWND) throws -> WindowsWindowRecord {
        let handle = UInt(bitPattern: window)
        return try XCTUnwrap(shell.windows(of: shell.currentProcessIdentifier).first { $0.handle == handle })
    }

    func testTheCurrentProcessIsRunning() throws {
        let workspace = WindowsPlatform(FakeOwner()).workspace
        let current = try XCTUnwrap(workspace.runningApplication(processIdentifier: shell.currentProcessIdentifier))
        XCTAssertTrue(current.isCurrent)
        XCTAssertFalse(current.isTerminated)
        XCTAssertFalse(try XCTUnwrap(current.localizedName).isEmpty)
        for missing in [Int32(-1), 0, .max] { XCTAssertNil(workspace.runningApplication(processIdentifier: missing)) }
    }

    func testAWindowIsDescribedAsItIs() throws {
        let plain = try open(style: Int32(bitPattern: UInt32(WS_POPUP)))
        XCTAssertFalse(try record(plain).isVisible)
        ShowWindow(plain, SW_SHOWNOACTIVATE)
        let shown = try record(plain)
        XCTAssertTrue(shown.isVisible && shown.isEnabled && shown.isTopLevel && shown.isLastActive)
        XCTAssertFalse(shown.isToolWindow || shown.isMinimized || shown.isCloaked)
        XCTAssertNil(shown.displayName)
        EnableWindow(plain, false)
        XCTAssertFalse(try record(plain).isEnabled)
        ShowWindow(plain, SW_SHOWMINNOACTIVE)
        XCTAssertTrue(try record(plain).isMinimized)
        XCTAssertTrue(shell.restore(UInt(bitPattern: plain)))
        let end = Date(timeIntervalSinceNow: 5)
        while try record(plain).isMinimized, Date() < end { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01)) }
        XCTAssertFalse(try record(plain).isMinimized)
        XCTAssertTrue(try record(open(style: Int32(bitPattern: UInt32(WS_POPUP)), extended: WS_EX_TOOLWINDOW)).isToolWindow)
    }

    func testAWindowOnAScreenIsDescribedInLogicalPixels() throws {
        let bounds = WindowsRect(left: -6000, top: -5000, right: -2000, bottom: -3000)
        let monitor = WindowsMonitor(devicePath: "far", bounds: bounds, workArea: bounds, dpi: 192, refreshRate: 60, isPrimary: true)
        let screens = HostDisplays { [(monitor, true)] }.makeScreens()
        let window = try open(style: Int32(bitPattern: UInt32(WS_POPUP)))
        let number = Int(bitPattern: window)
        XCTAssertNil(screens.windowInfo(number: number))
        ShowWindow(window, SW_SHOWNOACTIVATE)
        let name = shell.process(shell.currentProcessIdentifier)?.displayName
        XCTAssertEqual(screens.windowInfo(number: number), PlatformWindowInfo(processIdentifier: shell.currentProcessIdentifier, layer: 0, ownerName: name, title: "STATIC",
                                                                              frame: CGRect(x: 1000, y: 460, width: 40, height: 40)))
        SetWindowTextW(window, Array("Новое окно 👋".utf16) + [0])
        XCTAssertEqual(screens.windowInfo(number: number)?.title, "Новое окно 👋")
        XCTAssertNil(HostDisplays().makeScreens().windowInfo(number: number))
        ShowWindow(window, SW_SHOWMINNOACTIVE)
        XCTAssertNil(screens.windowInfo(number: number))
        let floating = try open(style: Int32(bitPattern: UInt32(WS_POPUP)) | WS_VISIBLE, extended: WS_EX_TOPMOST)
        XCTAssertEqual(screens.windowInfo(number: Int(bitPattern: floating))?.layer, 3)
        DestroyWindow(floating)
        for missing in [Int(bitPattern: floating), 0, -1, .max] { XCTAssertNil(screens.windowInfo(number: missing)) }
        let framed = try open(style: Int32(WS_OVERLAPPEDWINDOW) | WS_VISIBLE)
        var outer = RECT()
        GetWindowRect(framed, &outer)
        XCTAssertLessThan(try XCTUnwrap(screens.windowInfo(number: Int(bitPattern: framed))).frame.width * 2, CGFloat(outer.right - outer.left))
    }

    func testAProtectedWindowIsLeftOutOfCaptures() throws {
        let protection = WindowsPlatform(FakeOwner()).captureProtection
        let window = try open(style: Int32(bitPattern: UInt32(WS_POPUP)))
        for (protected, expected) in [(true, 0x11), (false, 0)] as [(Bool, DWORD)] {
            var affinity = DWORD.max
            XCTAssertTrue(protection.setProtected(protected, for: .window(UInt(bitPattern: window))))
            XCTAssertTrue(GetWindowDisplayAffinity(window, &affinity))
            XCTAssertEqual(affinity, expected)
        }
        for foreign in [UInt(bitPattern: GetShellWindow()), .max] { XCTAssertFalse(protection.setProtected(true, for: .window(foreign))) }
    }

    func testAPackagedProgramIsKnownByItsAppID() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["LOOM_PROGRAMS_SMOKE"] == "1")
        let app = "windows.immersivecontrolpanel_cw5n1h2txyewy!microsoft.windows.immersivecontrolpanel"
        let platform = WindowsPlatform(FakeOwner())
        XCTAssertTrue(HostShell().openURI("ms-settings:"))
        var window: HWND?, content: HWND?
        for _ in 0..<200 where content == nil {
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.1))
            window = FindWindowExW(nil, window, Array("ApplicationFrameWindow".utf16) + [0], nil)
            if shell.window(UInt(bitPattern: window))?.window.appUserModelID == app {
                content = FindWindowExW(window, nil, Array("Windows.UI.Core.CoreWindow".utf16) + [0], nil)
            }
        }
        var owner: DWORD = 0
        GetWindowThreadProcessId(try XCTUnwrap(content), &owner)
        defer { PostMessageW(window, UINT(WM_CLOSE), 0, 0) }
        XCTAssertEqual(platform.workspace.runningApplication(processIdentifier: Int32(owner))?.bundleIdentifier, app)
        let info = try XCTUnwrap(platform.screens.windowInfo(number: Int(bitPattern: window)))
        XCTAssertFalse(try XCTUnwrap(info.title).isEmpty)
        XCTAssertEqual(info.ownerName, info.title)
        XCTAssertTrue(platform.screens.all.contains { $0.frame.intersects(info.frame) })
    }

    func testAClosedWindowIsNeitherRestoredNorFocused() throws {
        let window = try open(style: Int32(bitPattern: UInt32(WS_POPUP)))
        let handle = UInt(bitPattern: window)
        DestroyWindow(window)
        XCTAssertFalse(shell.restore(handle) || shell.focus(handle))
        XCTAssertFalse(shell.windows(of: shell.currentProcessIdentifier).contains { $0.handle == handle })
    }

    func testTheForegroundWindowBelongsToARunningProgram() throws {
        guard let window = shell.foregroundWindow() else { throw XCTSkip("Nothing is in front") }
        XCTAssertNotNil(shell.process(window.processIdentifier))
        XCTAssertTrue(window.isTopLevel)
    }
}
#endif
