import LoomUICore
import UWP

public final class LoomVisualHost {
    public let root: LoomCoreLayer
    public let visual: Visual

    public init(root: LoomCoreLayer, thread: LoomCompositionThread) {
        self.root = root
        root.isGeometryFlipped = true
        root.isHostRoot = true
        visual = LoomVisualBacking.bind(root, on: thread).visual
        LoomVisualBacking.settle()
        thread.hosts(root)
    }
}
