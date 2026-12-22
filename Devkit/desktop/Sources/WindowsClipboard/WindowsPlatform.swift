#if LOOM_PLATFORM_SERVICES
import Foundation
import PlatformServices

public final class WindowsPlatform: PlatformServicing {
    private let base: PlatformServicing
    public let pasteboard: PlatformPasteboard
    public var workspace: PlatformWorkspace { base.workspace }
    public var accessibility: PlatformAccessibility { base.accessibility }
    public var screens: PlatformScreens { base.screens }
    public var cursor: PlatformCursor { base.cursor }
    public var haptics: PlatformHaptics { base.haptics }
    public var sounds: PlatformSounds { base.sounds }
    public var notifications: PlatformNotifications { base.notifications }
    public var filePanels: PlatformFilePanels { base.filePanels }
    public var sharing: PlatformSharing { base.sharing }
    public var application: PlatformApplication { base.application }
    public var input: PlatformInput { base.input }
    public var glass: PlatformGlassFactory { base.glass }

    init(_ owner: ClipboardOwner) {
        base = Platform.current
        pasteboard = WindowsPasteboard(Clipboard(owner))
    }

    public func pasteboard(named name: String) -> PlatformPasteboard { base.pasteboard(named: name) }

    public static func copy(_ text: String) -> Bool {
        let board = Platform.current.pasteboard
        if let native = board as? WindowsPasteboard { return native.copyText(text) }
        return board.copy(text)
    }

    #if os(Windows)
    public static func install() {
        Platform.install(WindowsPlatform(NativeOwner()))
    }
    #endif
}
#endif
