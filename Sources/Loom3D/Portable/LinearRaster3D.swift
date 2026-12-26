import LoomSIMD

extension Scene3DModel {
    func picturesMove(from start: Double, to end: Double) -> Bool { nodes.contains { $0.shown && $0.gloss?.moves(from: start, to: end) == true } }
}
