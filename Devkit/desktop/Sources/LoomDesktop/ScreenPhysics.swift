#if os(Linux) || os(Windows)
import CLoomHost
import Foundation
import Loom2D
import LoomCore
import LoomUI

struct BodySyncStamp: Equatable {
    let changes: Int
    let moves: Int
    let rows: Int
    let scale: CGFloat
}

extension Screen: LoomPhysicsHost {
    var effectBudget: LoomEffectBudget? { nil }
    var pixelsPerPoint: CGFloat { scale }

    func makePhysics() -> LoomPhysicsSimulation? {
        guard LoomPhysicsSimulation.applies(to: document) else { return nil }
        return LoomPhysicsSimulation(host: self, document: document, pointerTime: { [clock] in clock.now })
    }

    func physicsPoint(_ point: CGPoint, in container: Element) -> CGPoint? { window(container).inverse?.apply(point) }

    func interactiveElement(at point: CGPoint) -> Element? { hit(point, Self.interactive)?.element }

    func handlePhysics(_ name: String, _ arguments: [Value]) { _ = runtime.handle(name, arguments) }

    func physicsPictureChanged() { loom_host_redraw() }

    func pressBody(at p: CGPoint) -> Bool { physicsSimulation?.pointerDown(at: p) == true }

    func dragBody(to p: CGPoint, held: Bool) -> Bool {
        guard let physicsSimulation, physicsSimulation.holdsPointer else { return false }
        return held ? physicsSimulation.pointerDragged(to: p) : physicsSimulation.pointerUp(at: p)
    }

    func releaseBody(at p: CGPoint) -> Bool { physicsSimulation?.pointerUp(at: p) == true }

    func cancelBody() { physicsSimulation?.pointerCancelled() }
}

extension LoomPhysicsSimulation: ElementBodies {
    func placement(of element: Element) -> BodyPlacement? {
        pose(of: element).map { BodyPlacement(shift: CGPoint(x: $0.dx, y: $0.dy), cos: Double($0.cos), sin: Double($0.sin)) }
    }

    func hides(_ element: Element) -> Bool { isBroken(element) }

    func chains(in container: Element) -> [BodyChain] {
        chainLines(in: container).map { BodyChain(points: $0.points, width: Double($0.width), color: $0.color.flatMap { ColorRef($0) }) }
    }

    func softBodies(in container: Element) -> [SoftBody] { deformableLooks(in: container).map(SoftBody.init) }

    func softBody(of element: Element) -> SoftBody? { deformableLook(of: element).map(SoftBody.init) }

    func camera(of container: Element) -> Affine? {
        camera(of: container).map { Affine.scale(Double($0.zoom), Double($0.zoom)).then(.translation(Double($0.offset.x), Double($0.offset.y))) }
    }
}

private extension SoftBody {
    init(_ look: LoomDeformableLook) {
        element = look.element
        switch look.form {
        case let .body(outline): form = .body(outline)
        case let .edges(edges, width): form = .edges(edges, width: Double(width))
        case let .particles(centers, radius): form = .particles(centers, radius: Double(radius))
        }
    }
}
#else
import Foundation

extension Screen {
    func pressBody(at p: CGPoint) -> Bool { false }
    func dragBody(to p: CGPoint, held: Bool) -> Bool { false }
    func releaseBody(at p: CGPoint) -> Bool { false }
    func cancelBody() {}
}
#endif
