import Foundation
import LoomCore

struct LoomGlassSegmentedFrame {
    var layout: MetalGlassSegmentedLayout
    var state: MetalGlassSegmentedLens.State
    var dark: Bool
    var key: Bool
    var origin: CGPoint

    var core: GlassProgramSegmented { GlassProgramSegmented(layout: layout, state: state, dark: dark, key: key, origin: origin) }
    var pillOffset: Double { core.pillOffset }
    var labelOffset: Double { core.labelOffset }

    static func origin(of control: CGSize, in host: CGRect) -> CGPoint {
        CGPoint(x: host.minX + ((host.width - control.width) / 2).rounded(), y: host.minY + ((host.height - control.height) / 2).rounded())
    }

    func hash(into h: inout Hasher) {
        h.combine(layout.labels)
        h.combine(layout.size)
        h.combine(dark)
        h.combine(key)
        h.combine(state.pillLayers)
        h.combine(state.p)
        h.combine(state.rect.minX)
        h.combine(state.rect.width)
        h.combine(state.rect.height)
        h.combine(state.platter.scale)
        h.combine(state.selected)
        h.combine(state.lifted)
        h.combine(state.clonesGrouped)
        h.combine(state.lensScale.width)
        h.combine(state.lensScale.height)
        h.combine(state.platter.bigGlowOpacity > Self.visibleGlow ? state.platter.bigGlowOpacity : 0)
        if state.platter.glowOpacity > Self.visibleGlow {
            h.combine(state.platter.glowOpacity)
            h.combine(state.platter.glowSize)
            h.combine(state.platter.glowCenter.x)
            h.combine(state.platter.glowCenter.y)
        }
    }

    private static let visibleGlow = 1e-4
}

struct LoomGlassSegmentedLensShape {
    let frame: CGRect
    let radius: Double
    let unflexed: CGRect
    let transform: [Double]?

    init(_ f: LoomGlassSegmentedFrame) {
        let flex = f.state.platter.scale, stretch = f.state.lensScale
        frame = f.core.flexed(f.state.rect)
        radius = Double(frame.height) / 2
        let stretched = abs(stretch.width - 1) > 1e-5 || abs(stretch.height - 1) > 1e-5
        let size = stretched ? CGSize(width: frame.width / stretch.width, height: frame.height / stretch.height) : frame.size
        unflexed = CGRect(x: frame.minX / flex, y: frame.minY / flex, width: size.width / flex, height: size.height / flex)
        transform = stretched ? [Double(frame.minX / flex), Double(frame.minY / flex), Double(stretch.width), Double(stretch.height)] : nil
    }
}

extension LoomGlassSegmentedFrame {
    func labelRect(_ raster: CGRect) -> CGRect {
        core.flexed(raster.offsetBy(dx: -origin.x, dy: -origin.y))
    }

    func contentLabelRect(_ raster: CGRect) -> CGRect {
        let placed = labelRect(raster)
        let anchor = (origin.x.rounded(.down) + origin.x + layout.controlSize.width) / 2
        return CGRect(x: anchor + state.platter.scale * (raster.minX - anchor), y: placed.minY, width: placed.width, height: placed.height)
    }

    func cloneRect(_ rect: CGRect, of index: Int) -> CGRect {
        let k = state.labelScale, c = core.flexed(layout.cloneAnchor(index))
        return CGRect(x: c.x + k * (rect.minX - c.x), y: c.y + k * (rect.minY - c.y), width: rect.width * k, height: rect.height * k)
    }
}

struct LoomGlassLabelPlacement: Equatable {
    static let limit = 8192

    let key: String
    let width: Int
    let height: Int
    let rect: CGRect
    let baseline: CGPoint

    init?(_ text: String, advance: Double, origin: CGPoint, scale s: Double, light: Bool) {
        let x = floor((origin.x - 2) * s), y = floor((origin.y - 14) * s)
        width = Int(ceil((advance + 4) * s)) + 2
        height = Int(ceil(19 * s)) + 2
        guard width > 0, height > 0, width < Self.limit, height < Self.limit else { return nil }
        let left = origin.x * s - x, top = origin.y * s - y
        key = "\(light)|\(text)|\(width)x\(height)|\(Int((left * 64).rounded()))|\(Int((top * 64).rounded()))|\(s)"
        rect = CGRect(x: x / s, y: y / s, width: Double(width) / s, height: Double(height) / s)
        baseline = CGPoint(x: left, y: Double(height) - top)
    }
}

struct LoomGlassSegmentedSelection: Equatable {
    private var applied: Int?
    private var released: Int?

    init(_ selected: Int?) {
        applied = selected
    }

    mutating func release(_ index: Int) { released = index }
    mutating func forgetRelease() { released = nil }

    mutating func follow(_ selected: Int, isPressed: Bool) -> (index: Int, animated: Bool)? {
        guard selected != applied else { return nil }
        defer {
            released = nil
            applied = selected
        }
        return selected != released && !isPressed ? (selected, applied != nil) : nil
    }
}

enum LoomGlassSegmentedScenes {
    private static var cache: [String: MetalGlassScene] = [:]

    static func scene(_ name: String) -> MetalGlassScene? {
        if let s = cache[name] { return s }
        let s = MetalGlassControlScenes.scene(name)
        cache[name] = s
        return s
    }

    static func platter(_ size: MetalGlassSegmentSize, dark: Bool, key: Bool) -> MetalGlassScene? {
        scene("\(size.rawValue)_\(dark ? "dark" : "light")_\(key ? "key" : "nonkey")")
    }

    static func lens(frame: CGRect, canvas: [Double], scale: Double) -> MetalGlassScene? {
        MetalGlassControlScenes.lens(frame: frame, canvas: canvas, scale: scale)
    }
}
