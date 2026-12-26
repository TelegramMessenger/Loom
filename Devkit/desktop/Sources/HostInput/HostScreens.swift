#if LOOM_PLATFORM_SERVICES
import PlatformServices

public final class HostScreens: PlatformScreens, PlatformWindowInspecting {
    private let store: PlatformScreens & PlatformWindowInspecting
    private let front: () -> PlatformScreen?

    public init(_ store: PlatformScreens & PlatformWindowInspecting, front: @escaping () -> PlatformScreen?) {
        (self.store, self.front) = (store, front)
    }

    public var main: PlatformScreen? { front() ?? store.main }
    public var all: [PlatformScreen] { store.all }
    public func inspectWindow(number: Int) -> PlatformWindowInfo? { store.inspectWindow(number: number) }
    public func observeParameters(_ handler: @escaping () -> Void) -> PlatformObservation { store.observeParameters(handler) }
}
#endif
