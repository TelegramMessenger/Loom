#if LOOM_PORTABLE
public struct LoomPlatformContext {
    public init() {}

    static func textSystem(theme: LoomTheme) -> LoomContextTextSystem? { nil }
}
#endif
