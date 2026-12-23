import Foundation

package struct LoomWindowScaleState {
    package struct Resize: Equatable {
        package let bounds: CGSize?
        package let subviewsFrom: CGSize?
    }

    package private(set) var metrics: LoomInterfaceScale
    package private(set) var isApplying = false
    private var viewport: CGSize = .zero
    private var minimum: CGSize?
    private var appliedMinimum: CGSize?

    package init(backing: CGFloat) {
        metrics = LoomInterfaceScale(percent: LoomWindowScalePlan.defaultPercent, backing: backing)
    }

    package var followsResize: Bool { !isApplying && metrics.factor != 1 }

    package mutating func setMinimum(_ size: CGSize) {
        minimum = size
    }

    package mutating func takeMinimum(frame: CGSize, maximum: CGSize, available: CGSize) -> CGSize? {
        guard let minimum else { return nil }
        let size = LoomWindowScalePlan.clampedMinimum(minimum: minimum, frame: frame, maximum: maximum, available: available)
        guard appliedMinimum != size else { return nil }
        appliedMinimum = size
        return size
    }

    package mutating func begin(_ next: LoomInterfaceScale) -> LoomInterfaceScale? {
        guard !isApplying else { return nil }
        let previous = metrics
        isApplying = true
        metrics = next
        return previous
    }

    package mutating func end() {
        isApplying = false
    }

    package mutating func resize(root: CGSize, bounds: CGSize, autoresizesSubviews: Bool, from old: CGSize? = nil) -> Resize {
        let previous = old ?? viewport
        let size = metrics.viewport(root)
        viewport = size
        let resizes = LoomWindowScalePlan.shouldResizeSubviews(autoresizesSubviews: autoresizesSubviews, previous: previous, next: size)
        return Resize(bounds: bounds == size ? nil : size,
                      subviewsFrom: resizes ? LoomWindowScalePlan.resizeOldSize(frame: root, previous: previous, next: size) : nil)
    }

    package func needsAnotherPass(root: CGSize) -> Bool {
        metrics.factor != 1 && viewport != metrics.viewport(root)
    }
}
