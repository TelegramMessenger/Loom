#if canImport(AppKit)
import Foundation

public typealias PlatformEdgeInsets = NSEdgeInsets

@inlinable public func PlatformEdgeInsetsEqual(_ a: NSEdgeInsets, _ b: NSEdgeInsets) -> Bool {
    NSEdgeInsetsEqual(a, b)
}
#else
public typealias PlatformEdgeInsets = LoomCoreEdgeInsets

@inlinable public func PlatformEdgeInsetsEqual(_ a: LoomCoreEdgeInsets, _ b: LoomCoreEdgeInsets) -> Bool {
    a == b
}
#endif
