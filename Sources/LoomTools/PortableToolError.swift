#if !canImport(AppKit)
public struct LoomToolError: Error, CustomStringConvertible {
    public let description: String
    init(_ description: String) { self.description = description }
}
#endif
