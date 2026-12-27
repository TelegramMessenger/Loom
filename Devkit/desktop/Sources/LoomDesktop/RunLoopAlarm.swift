#if os(macOS)
enum RunLoopAlarm {
    static func follow() {}
    static func attend(_ work: () -> Void) { work() }
}
#else
import CLoomHost
#if os(Linux) || os(Android)
import CoreFoundation
#elseif os(Windows)
import WinSDK
#endif
import Foundation
import LoomRenderer

enum RunLoopAlarm {
    static var ring: () -> Void = { loom_host_signal() }
    private static let queue = DispatchQueue(label: "loom.host.timers")
    private static var source: DispatchSourceTimer?
    private static var due: Double?

    static func follow() {
        #if os(Linux) || os(Android)
        schedule(next)
        #else
        if !GlassHost.capturing { ring() }
        #endif
    }

    #if os(Windows)
    private static func takeQuit() -> Int32? {
        var message = MSG()
        return PeekMessageW(&message, nil, UINT(WM_QUIT), UINT(WM_QUIT), UINT(PM_REMOVE)) ? Int32(truncatingIfNeeded: message.wParam) : nil
    }
    #endif

    private static func finish(_ work: () -> Void) {
        work()
        #if LOOM_PORTABLE
        PresentedWindows.shared.settle()
        #endif
    }

    static func attend(_ work: () -> Void) {
        #if os(Windows)
        guard !keysWait else {
            source?.cancel()
            (source, due) = (nil, nil)
            return schedule(Date.timeIntervalSinceReferenceDate)
        }
        loom_host_hold_main_queue(true)
        var quit = takeQuit()
        defer {
            if let quit { PostQuitMessage(quit) }
            loom_host_hold_main_queue(false)
        }
        finish(work)
        quit = takeQuit() ?? quit
        #else
        finish(work)
        #endif
        source?.cancel()
        (source, due) = (nil, nil)
        schedule(next)
    }

    #if os(Linux) || os(Android)
    private static var next: Double? {
        let date = CFRunLoopGetNextTimerFireDate(CFRunLoopGetMain(), kCFRunLoopDefaultMode)
        return date > 0 && date.isFinite ? date : nil
    }

    static var isDue: Bool { next.map { $0 <= Date.timeIntervalSinceReferenceDate } ?? false }
    #else
    #if os(Windows)
    private static var keysWait: Bool {
        var message = MSG()
        return !GlassHost.capturing && [WM_KEYFIRST...WM_IME_KEYLAST, WM_IME_CHAR...WM_IME_CHAR].contains {
            PeekMessageW(&message, nil, UINT($0.lowerBound), UINT($0.upperBound), UINT(PM_NOREMOVE)) && message.message != UINT(WM_QUIT)
        }
    }
    #endif

    private static var next: Double? {
        #if os(Windows)
        guard !keysWait else { return Date.timeIntervalSinceReferenceDate }
        let taken = UINT(WM_APP), thread = HWND(bitPattern: -1)
        PostThreadMessageW(GetCurrentThreadId(), taken, 0, 0)
        defer {
            var message = MSG()
            if PeekMessageW(&message, thread, taken, taken, UINT(PM_NOREMOVE)), message.message == taken {
                PeekMessageW(&message, thread, taken, taken, UINT(PM_REMOVE))
            }
        }
        #endif
        return RunLoop.main.limitDate(forMode: .default).flatMap { $0 < .distantFuture ? $0.timeIntervalSinceReferenceDate : nil }
    }
    #endif

    private static func schedule(_ date: Double?) {
        let next = GlassHost.capturing ? nil : date
        guard abs((next ?? .greatestFiniteMagnitude) - (due ?? .greatestFiniteMagnitude)) > 0.001 else { return }
        source?.cancel()
        (source, due) = (nil, next)
        guard let next else { return }
        let wait = min(max(0.001, next - Date.timeIntervalSinceReferenceDate), 3600), ring = ring
        let source = DispatchSource.makeTimerSource(queue: queue)
        source.schedule(deadline: .now() + wait, leeway: .milliseconds(1))
        source.setEventHandler { ring() }
        source.resume()
        self.source = source
    }
}
#endif
