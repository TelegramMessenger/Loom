#if LOOM_PLATFORM_SERVICES
import Foundation
#if os(Windows)
import CLoomHost
import IsolatedProcess
import PlatformWindows
#endif
import PlatformServices

public final class WindowsPlatform: PlatformServicing {
    private let base: PlatformServicing
    public let notifications: PlatformNotifications
    public let pasteboard: PlatformPasteboard
    public let screens: PlatformScreens
    public let workspace: PlatformWorkspace
    public let filePanels: PlatformFilePanels
    public let mediaControls: PlatformMediaControls
    public var accessibility: PlatformAccessibility { base.accessibility }
    public var cursor: PlatformCursor { base.cursor }
    public var haptics: PlatformHaptics { base.haptics }
    public var sounds: PlatformSounds { base.sounds }
    public var sharing: PlatformSharing { base.sharing }
    public var application: PlatformApplication { base.application }
    public var input: PlatformInput { base.input }
    public var glass: PlatformGlassFactory { base.glass }
    public var mapSnapshots: PlatformMapSnapshots { base.mapSnapshots }
    public var location: PlatformLocation { base.location }
    public var userVerification: PlatformUserVerification { base.userVerification }
    public var fonts: PlatformFonts { base.fonts }
    public var formulaFonts: PlatformFormulaFonts { base.formulaFonts }
    public var compositor: PlatformCompositor { base.compositor }
    public var geocoder: PlatformGeocoder { base.geocoder }
    public var biometricsAvailable: Bool { base.biometricsAvailable }
    public var passkeys: PlatformPasskeys { base.passkeys }

    init(_ owner: ClipboardOwner, notifications: PlatformNotifications? = nil) {
        base = Platform.current
        self.notifications = notifications ?? base.notifications
        pasteboard = WindowsPasteboard(Clipboard(owner))
        workspace = WindowsWorkspace(base: base.workspace)
        #if os(Windows)
        screens = WindowsScreens()
        filePanels = WindowsFilePanels(driver: HostFileDialogs(), deliver: Self.onMain)
        mediaControls = WindowsMediaControls(host: HostMediaControls())
        #else
        screens = base.screens
        filePanels = base.filePanels
        mediaControls = base.mediaControls
        #endif
    }

    #if os(Windows)
    static func onMain(_ work: @escaping () -> Void) {
        DispatchQueue.main.async(execute: work)
        loom_host_signal()
    }
    #endif

    public func pasteboard(named name: String) -> PlatformPasteboard { base.pasteboard(named: name) }
    public func distanceString(meters: Double) -> String { base.distanceString(meters: meters) }
    public func isolatedService(_ helper: IsolatedHelper) -> IsolatedService { base.isolatedService(helper) }

    public static func copy(_ text: String) -> Bool {
        let board = Platform.current.pasteboard
        if let native = board as? WindowsPasteboard { return native.copyText(text) }
        return board.copy(text)
    }

    #if os(Windows)
    public static func install(app: String = "org.telegram.loom.desktop", name: String = "LoomDesktop") {
        ProcessIsolatedBackend.install()
        let notifications = HostToastBus.connect(app: app, name: name).map { WindowsNotificationCenter(bus: $0, deliver: onMain) }
        let platform = WindowsPlatform(NativeOwner(), notifications: notifications)
        Platform.install(platform)
        (platform.screens as? WindowsScreens)?.follow()
    }
    #endif
}
#endif
