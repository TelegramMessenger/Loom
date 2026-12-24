import Foundation

struct LoomTabInk<Layer> {
    var icons: [Layer]
    var neutral: CGColor
    var selected: CGColor

    func components(_ color: CGColor, in space: CGColorSpace) -> [Double] {
        (color.converted(to: space, intent: .relativeColorimetric, options: nil)?.components ?? [0, 0, 0]).map(Double.init)
    }
}

final class LoomTabIconInk<Layer: TabInkLayer> where Layer.Related == Layer {
    var ink: LoomTabInk<Layer>?
    var changed: () -> Void = {}
    let masks = MetalTabInkMasks()
    private let makeMask: () -> Layer
    private var hidden = TabInkVisibility<Layer>()
    private var observed: [ObjectIdentifier: [NSKeyValueObservation]] = [:]

    init(makeMask: @escaping () -> Layer) {
        self.makeMask = makeMask
    }

    deinit { show([]) }

    func show(_ icons: [Layer]) {
        LoomLayerTransaction.still {
            hidden.show(icons, makeMask: makeMask)
        }
    }

    func snapshot(in root: Layer, frame: (Layer) -> CGRect, observe: (Layer, @escaping () -> Void) -> [NSKeyValueObservation]) -> TabInkSnapshot<Layer> {
        var seen = Set<ObjectIdentifier>()
        let snapshot = TabInkSnapshot(ink?.icons.filter(hidden.usable) ?? [], root: root, frame: frame) { layer in
            let id = ObjectIdentifier(layer)
            seen.insert(id)
            if observed[id] == nil {
                observed[id] = observe(layer) { [weak self] in self?.changed() }
            }
        }
        observed = observed.filter { seen.contains($0.key) }
        return snapshot
    }
}
