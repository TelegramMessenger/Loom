#if LOOM_PLATFORM_SERVICES
import PlatformServices

public final class HostScreens: PlatformScreens, PlatformWindowInspecting {
    private let store: PlatformScreens & PlatformWindowInspecting
    private let capturesWithoutAsking: Bool
    private let front: () -> PlatformScreen?

    public init(_ store: PlatformScreens & PlatformWindowInspecting, capturesWithoutAsking: Bool = false,
                front: @escaping () -> PlatformScreen?) {
        (self.store, self.capturesWithoutAsking, self.front) = (store, capturesWithoutAsking, front)
    }

    public var main: PlatformScreen? { front() ?? store.main }
    public var all: [PlatformScreen] { store.all }
    public var captureAvailable: Bool { capturesWithoutAsking || store.captureAvailable }
    public func requestCaptureAccess() -> Bool { capturesWithoutAsking || store.requestCaptureAccess() }
    public func inspectWindow(number: Int) -> PlatformWindowInfo? { store.inspectWindow(number: number) }
    public func observeParameters(_ handler: @escaping () -> Void) -> PlatformObservation { store.observeParameters(handler) }
}
#endif
