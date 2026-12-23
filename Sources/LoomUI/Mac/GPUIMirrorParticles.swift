#if (DEBUG || LOOM_BENCH) && os(macOS)
import QuartzCore

@objc private protocol EmitterBehaviorKind {
    @objc(type) var emitterBehaviorType: String { get }
}

extension GPUIParticleCurve {
    init?(_ behavior: NSObject) {
        guard (behavior as AnyObject).emitterBehaviorType == "valueOverLife",
              let keyPath = behavior.value(forKey: "keyPath") as? String,
              let values = behavior.value(forKey: "values") as? [NSNumber] else { return nil }
        self.init(keyPath: keyPath, values: values.map { CGFloat($0.doubleValue) },
                  locations: (behavior.value(forKey: "locations") as? [NSNumber])?.map { CGFloat($0.doubleValue) } ?? [],
                  additive: (behavior.value(forKey: "additive") as? Bool) ?? false)
    }

    static func all(of emitting: NSObject) -> [GPUIParticleCurve] {
        (emitting.value(forKey: "emitterBehaviors") as? [NSObject] ?? []).compactMap(GPUIParticleCurve.init)
    }
}

extension GPUIParticleCell {
    init(_ cell: CAEmitterCell, emitter: CAEmitterLayer, curves shared: [GPUIParticleCurve]) {
        let density = max(cell.contentsScale, 0.01)
        self.init()
        if let image = Self.image(of: cell) { size = CGSize(width: CGFloat(image.width) / density, height: CGFloat(image.height) / density) }
        birthRate = max(0, CGFloat(cell.birthRate * emitter.birthRate))
        lifetime = max(0, CGFloat(cell.lifetime * emitter.lifetime))
        lifetimeRange = CGFloat(cell.lifetimeRange * emitter.lifetime)
        velocity = cell.velocity * CGFloat(emitter.velocity)
        velocityRange = cell.velocityRange * CGFloat(emitter.velocity)
        longitude = cell.emissionLongitude
        range = cell.emissionRange
        acceleration = CGPoint(x: cell.xAcceleration, y: cell.yAcceleration)
        scale = cell.scale * CGFloat(emitter.scale)
        scaleRange = cell.scaleRange * CGFloat(emitter.scale)
        scaleSpeed = cell.scaleSpeed * CGFloat(emitter.scale)
        if let parts = cell.color?.converted(to: CGColorSpace(name: CGColorSpace.sRGB)!, intent: .defaultIntent, options: nil)?.components, parts.count >= 4 {
            color = SIMD4(Double(parts[0]), Double(parts[1]), Double(parts[2]), Double(parts[3]))
        }
        colorRange = SIMD4(Double(cell.redRange), Double(cell.greenRange), Double(cell.blueRange), Double(cell.alphaRange))
        colorSpeed = SIMD4(Double(cell.redSpeed), Double(cell.greenSpeed), Double(cell.blueSpeed), Double(cell.alphaSpeed))
        curves = shared + GPUIParticleCurve.all(of: cell)
    }

    static func image(of cell: CAEmitterCell) -> CGImage? {
        cell.contents.flatMap { CFGetTypeID($0 as AnyObject) == CGImage.typeID ? ($0 as! CGImage) : nil }
    }
}

extension GPUIParticleSource {
    init(_ emitter: CAEmitterLayer) {
        let curves = GPUIParticleCurve.all(of: emitter)
        self.init()
        cells = Self.cells(of: emitter).map { GPUIParticleCell($0, emitter: emitter, curves: curves) }
        position = emitter.emitterPosition
        size = emitter.emitterSize
        switch emitter.emitterShape.rawValue {
        case "line": shape = .line
        case "rectangle", "cuboid": shape = .rectangle
        case "circle", "sphere": shape = .circle
        case "rectangles": shape = .rectangles
        default: shape = .point
        }
        outline = emitter.emitterMode == .outline
        rects = (emitter.value(forKey: "emitterRects") as? [NSValue] ?? []).map(\.rectValue).filter { $0.width > 0 && $0.height > 0 }
        seed = UInt64(emitter.seed)
    }

    static func cells(of emitter: CAEmitterLayer) -> [CAEmitterCell] {
        (emitter.emitterCells ?? []).filter(\.isEnabled)
    }

    static func isEmitting(_ emitter: CAEmitterLayer) -> Bool {
        cells(of: emitter).contains { $0.birthRate * emitter.birthRate > 0 && $0.lifetime * emitter.lifetime > 0 }
    }
}

final class GPUIParticleEmitters {
    private struct Entry {
        weak var emitter: CAEmitterLayer?
        var run: GPUIParticleRun
        var images: [CGImage?]
        var isWoken = false
    }

    private var entries: [ObjectIdentifier: Entry] = [:]
    private var frames = 0
    private var tinted: [Tinted: (source: CGImage, made: CGImage)] = [:]
    private var tintOrder: [Tinted] = []

    private struct Tinted: Hashable {
        let image: ObjectIdentifier
        let tint: UInt32
    }

    func beginFrame() {
        frames &+= 1
        if frames % 120 == 0 { entries = entries.filter { $0.value.emitter != nil } }
    }

    func restarted() -> [ObjectIdentifier] {
        var restarted: [ObjectIdentifier] = []
        for (id, entry) in entries where entry.run.end != nil {
            let emits = entry.emitter.map { GPUIParticleSource.isEmitting($0.presentation() ?? $0) } ?? false
            guard emits != entry.isWoken else { continue }
            entries[id]?.isWoken = emits
            if emits { restarted.append(id) }
        }
        return restarted
    }

    func particles(of emitter: CAEmitterLayer, at time: Double) -> (images: [CGImage?], particles: [GPUIParticle], isLive: Bool) {
        let id = ObjectIdentifier(emitter)
        let now = CGFloat(emitter.convertTime(time, from: nil))
        let shown = emitter.presentation() ?? emitter
        let current = GPUIParticleSource(shown)
        var entry = entries[id].flatMap { $0.emitter === emitter ? $0 : nil } ?? Entry(emitter: emitter, run: GPUIParticleRun(at: now), images: [])
        entry.run.advance(current, to: now)
        entry.isWoken = false
        if current.isEmitting { entry.images = GPUIParticleSource.cells(of: shown).map(GPUIParticleCell.image) }
        entries[id] = entry
        return (entry.images, entry.run.particles(at: now), entry.run.isLive(at: now))
    }

    func image(_ image: CGImage, tinted tint: UInt32) -> CGImage? {
        guard tint != 0xFFFF_FFFF else { return image }
        let key = Tinted(image: ObjectIdentifier(image), tint: tint & 0xF8F8_F800)
        if let known = tinted[key], known.source === image { return known.made }
        let channel = { (shift: UInt32) in CGFloat(key.tint >> shift & 0xFF) / 255 }
        let width = image.width, height = image.height
        guard width > 0, height > 0, width * height <= 262_144,
              let color = CGColor(colorSpace: LoomRasterSpace.sRGB, components: [channel(24), channel(16), channel(8), 1]),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: LoomRasterSpace.sRGB, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
        let rect = CGRect(x: 0, y: 0, width: width, height: height)
        context.draw(image, in: rect)
        context.setBlendMode(.sourceIn)
        context.setFillColor(color)
        context.fill(rect)
        guard let made = context.makeImage() else { return nil }
        tinted[key] = (image, made)
        tintOrder.append(key)
        if tintOrder.count > 128 { tinted[tintOrder.removeFirst()] = nil }
        return made
    }
}
#endif
