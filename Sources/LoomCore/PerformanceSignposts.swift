#if DEBUG
import Foundation
#if canImport(os)
import os
#endif

package enum LoomSignposts {
    package struct Interval {
        fileprivate let finish: (Int, Int) -> Void

        package func end(count: Int = 0, work: Int = 0) {
            finish(count, work)
        }
    }

    #if canImport(os)
    private static let lock = NSLock()
    private static var log = OSLog(subsystem: "Loom", category: "Loom")

    package static func setSubsystem(_ subsystem: String?) {
        let replacement = OSLog(subsystem: subsystem ?? "Loom", category: "Loom")
        lock.withLock { log = replacement }
    }

    package static var isEnabled: Bool {
        guard #available(macOS 10.14, *) else { return false }
        return lock.withLock { log.signpostsEnabled }
    }

    package static func begin(_ name: StaticString, count: @autoclosure () -> Int = 0,
                              work: @autoclosure () -> Int = 0, owner: @autoclosure () -> String? = nil) -> Interval? {
        guard #available(macOS 10.14, *) else { return nil }
        let log = lock.withLock { self.log }
        guard log.signpostsEnabled else { return nil }
        let id = OSSignpostID(log: log)
        if let owner = owner() {
            os_signpost(.begin, log: log, name: name, signpostID: id, "count=%{public}ld work=%{public}ld owner=%{public}@", count(), work(), owner as NSString)
        } else {
            os_signpost(.begin, log: log, name: name, signpostID: id, "count=%{public}ld work=%{public}ld", count(), work())
        }
        return Interval { count, work in
            os_signpost(.end, log: log, name: name, signpostID: id, "count=%{public}ld work=%{public}ld", count, work)
        }
    }
    #else
    package static func setSubsystem(_ subsystem: String?) {}

    package static var isEnabled: Bool { false }

    package static func begin(_ name: StaticString, count: @autoclosure () -> Int = 0,
                              work: @autoclosure () -> Int = 0, owner: @autoclosure () -> String? = nil) -> Interval? {
        nil
    }
    #endif
}
#endif
