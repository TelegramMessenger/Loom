package struct LoomLayerChanges: OptionSet, Hashable, Sendable {
    package let rawValue: UInt16

    package init(rawValue: UInt16) {
        self.rawValue = rawValue
    }

    package static let geometry = LoomLayerChanges(rawValue: 1 << 0)
    package static let opacity = LoomLayerChanges(rawValue: 1 << 1)
    package static let hidden = LoomLayerChanges(rawValue: 1 << 2)
    package static let masksToBounds = LoomLayerChanges(rawValue: 1 << 3)
    package static let doubleSided = LoomLayerChanges(rawValue: 1 << 4)
    package static let look = LoomLayerChanges(rawValue: 1 << 5)
    package static let contents = LoomLayerChanges(rawValue: 1 << 6)
    package static let timing = LoomLayerChanges(rawValue: 1 << 7)
    package static let sublayers = LoomLayerChanges(rawValue: 1 << 8)
    package static let mask = LoomLayerChanges(rawValue: 1 << 9)
    package static let animations = LoomLayerChanges(rawValue: 1 << 10)
    package static let shape = LoomLayerChanges(rawValue: 1 << 11)
    package static let gradient = LoomLayerChanges(rawValue: 1 << 12)
    package static let backdrop = LoomLayerChanges(rawValue: 1 << 13)
    package static let filters = LoomLayerChanges(rawValue: 1 << 14)
}

package protocol LoomLayerBacking: AnyObject {
    func layerDidCommit(_ layer: LoomCoreLayer, changes: LoomLayerChanges)
}
