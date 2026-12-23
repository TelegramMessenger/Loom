import Foundation
import Metal

public enum LoomGlassBackend: String, CaseIterable {
    case metal
    case gpui
}

public enum LoomGlassSetup {
    public static var isEnabled: Bool {
        get { LoomMetalGlass.enabled }
        set {
            guard newValue != LoomMetalGlass.enabled else { return }
            LoomMetalGlass.enabled = newValue
            LoomMetalGlass.contentsChanged()
        }
    }

    public static var backend: LoomGlassBackend {
        get { LoomGlassBackends.shared.requested }
        set {
            LoomGlassBackends.shared.requested = newValue
            LoomGlassBackends.shared.prepare()
        }
    }

    public static var activeBackend: LoomGlassBackend? { LoomMetalGlass.usable ? LoomGlassBackends.shared.active : nil }

    public static func use(_ backend: LoomGlassBackend, gpui bundle: Bundle? = nil) {
        if let bundle { LoomGlassBackends.shared.bundle = bundle }
        self.backend = backend
        isEnabled = true
    }
}

final class LoomGlassBackends {
    static let shared = LoomGlassBackends(environment: ProcessInfo.processInfo.environment)
    static let bundleName = "LoomGPUI.bundle"

    let isRequestedByEnvironment: Bool
    var requested: LoomGlassBackend { didSet { if requested != oldValue { changed() } } }
    var bundle: Bundle? { didSet { if bundle !== oldValue { changed() } } }
    private let environment: [String: String]
    private let find: (LoomGlassBackends) -> LoomGlassGPUI?
    private let warm: (LoomGlassGPUI) -> Void
    private var resolved: LoomGlassGPUI??

    init(environment: [String: String], find: @escaping (LoomGlassBackends) -> LoomGlassGPUI? = { $0.load() },
         warm: @escaping (LoomGlassGPUI) -> Void = { LoomGlassWarmUp.shared.start($0) }) {
        let named = environment["TG_LOOM_GLASS_BACKEND"].flatMap(LoomGlassBackend.init)
        self.environment = environment
        self.find = find
        self.warm = warm
        requested = named ?? .metal
        isRequestedByEnvironment = named != nil
    }

    var active: LoomGlassBackend { gpui == nil ? .metal : .gpui }

    var gpui: LoomGlassGPUI? {
        guard requested == .gpui else { return nil }
        if let resolved { return resolved }
        let made = find(self)
        if made == nil { NSLog("Loom glass: the GPUI renderer is not available, Metal draws the glass") }
        resolved = .some(made)
        if let made { warm(made) }
        return made
    }

    func prepare() {
        guard requested == .gpui else { return }
        DispatchQueue.main.async { _ = self.gpui }
    }

    private func changed() {
        resolved = nil
        LoomMetalGlass.contentsChanged()
    }

    private func load() -> LoomGlassGPUI? {
        let candidates = [bundle, namedBundle, Bundle.main.builtInPlugInsURL.flatMap { Bundle(url: $0.appendingPathComponent(Self.bundleName)) }]
        for case let candidate? in candidates {
            guard let type = candidate.principalClass as? ValueTransformer.Type else { continue }
            if let gpui = LoomGlassGPUI(type.init()) { return gpui }
        }
        return nil
    }

    private var namedBundle: Bundle? {
#if DEBUG || LOOM_BENCH
        guard let path = environment["LOOM_GPUI_BUNDLE"], path.hasPrefix("/") else { return nil }
        return Bundle(path: path)
#else
        return nil
#endif
    }
}

extension LoomGlassWarmUp {
    func start(_ gpui: LoomGlassGPUI, completion: ((Bool) -> Void)? = nil) {
        start(target: gpui.warmUpTarget, completion: completion)
    }
}

final class LoomGlassGPUI {
    private let renderer: ValueTransformer
    private(set) var draws = 0
    private(set) var misses = 0
    private var reported = Set<String>()

    init?(_ renderer: ValueTransformer) {
        guard (renderer.transformedValue(["glass"]) as? NSNumber)?.boolValue == true else { return nil }
        self.renderer = renderer
    }

    func missed(_ reason: String) -> Bool {
        misses += 1
        if reported.insert(reason).inserted { NSLog("Loom glass: Metal draws a frame because %@", reason) }
        return false
    }

    fileprivate func warmUpTarget() -> LoomGlassWarmUp.Target? {
        guard #available(macOS 10.14, *), let device = MTLCreateSystemDefaultDevice() else { return nil }
        return (device.registryID, { side in
            let descriptor = LoomMetalGlassPipelines.surfaceDescriptor(side, side)
            descriptor.storageMode = .private
            guard let frame = device.makeTexture(descriptor: descriptor),
                  let commandBuffer = device.makeCommandQueue()?.makeCommandBuffer() else { return nil }
            return { program in
                let encoded = self.warm(program, over: frame, commandBuffer: commandBuffer)
                if !encoded { NSLog("Loom glass: the GPUI renderer could not be warmed up") }
                return encoded
            }
        })
    }

    func warm(_ program: Data, over texture: MTLTexture, commandBuffer: MTLCommandBuffer) -> Bool {
        (renderer.transformedValue(["glassWarm", commandBuffer, texture, program]) as? NSNumber)?.boolValue == true
    }

    func encode(_ program: Data, over texture: MTLTexture, commandBuffer: MTLCommandBuffer) -> Bool {
        guard (renderer.transformedValue(["glass", commandBuffer, texture, program]) as? NSNumber)?.boolValue == true else { return false }
        draws += 1
        return true
    }
}
