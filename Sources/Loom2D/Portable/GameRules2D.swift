import Foundation
import LoomCore
import LoomGame

class LoomGameRules2D {
    var clock = LoomFixedClock(hz: 120)
    var tickEvery = Int.max
    var fixedTicking = false
    var declaredLayers: [String] = []
    var layerNames: [String] = []
    var worldSize: CGSize?
    var controllers: [P2Controller] = []
    private var controllerIndices: [Int32: Int] = [:]
    var heldKeys: Set<String> = []
    var notes: [(String, [Value])] = []

    var wantsClock: Bool { !controllers.isEmpty || fixedTicking }

    func bits(_ v: Value?) -> UInt32? {
        LoomGameValues.layerBits(v, names: &layerNames, limit: 29)
    }

    func controllerIndex(_ body: Int32) -> Int? {
        controllerIndices[body]
    }

    func setController(_ controller: P2Controller) {
        if let index = controllerIndices[controller.body] {
            controllers[index] = controller
        } else {
            controllerIndices[controller.body] = controllers.count
            controllers.append(controller)
        }
    }

    func removeController(_ body: Int32) {
        guard let index = controllerIndices.removeValue(forKey: body) else { return }
        controllers.remove(at: index)
        for shifted in index..<controllers.count {
            controllerIndices[controllers[shifted].body] = shifted
        }
    }
}
