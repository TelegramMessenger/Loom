import Foundation

public final class LoomSpinnerBinding {
    private let update: (Bool) -> Void
    private var holders = 0
    private var cancellations: [() -> Void] = []

    public init(_ update: @escaping (Bool) -> Void) {
        self.update = update
    }

    public var isActive: Bool { holders > 0 }

    public func holdToken() -> () -> Void {
        assert(Thread.isMainThread)
        holders += 1
        if holders == 1 { update(true) }
        var held: LoomSpinnerBinding? = self
        return {
            let release = {
                guard let binding = held else { return }
                held = nil
                binding.holders -= 1
                if binding.holders == 0 { binding.update(false) }
            }
            if Thread.isMainThread { release() } else { DispatchQueue.main.async(execute: release) }
        }
    }

    public static let control: Double = 0.25
    public static let link: Double = 0.1
    public private(set) static var current: LoomSpinnerBinding?

    public static func during<Result>(_ progress: LoomSpinnerBinding?, perform action: () throws -> Result) rethrows -> Result {
        let previous = current
        current = progress
        defer { current = previous }
        return try action()
    }

    public func bindCancel(_ cancel: @escaping () -> Void) {
        assert(Thread.isMainThread)
        cancellations.append(cancel)
    }

    public func cancel() {
        assert(Thread.isMainThread)
        let pending = cancellations
        cancellations = []
        for item in pending { item() }
    }
}
