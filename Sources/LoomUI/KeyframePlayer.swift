import AppKit
import LoomCore

public final class LoomKeyframePlayer {
    public struct Target {
        let carrier: String
        let layer: CALayer?
        let flippedParent: Bool
        let holdsLastFrame: Bool

        public static func play(_ carrier: String, on layer: CALayer?, flippedParent: Bool = true) -> Target {
            Target(carrier: carrier, layer: layer, flippedParent: flippedParent, holdsLastFrame: false)
        }

        public static func hold(_ carrier: String, on layer: CALayer?, flippedParent: Bool = true) -> Target {
            Target(carrier: carrier, layer: layer, flippedParent: flippedParent, holdsLastFrame: true)
        }
    }

    private let view: LoomView?

    public init(document: Document?) {
        view = document.map { LoomView(document: $0, frame: CGRect(x: 0, y: 0, width: 1, height: 1), trust: .app, startsSources: false, rendersInitially: false) }
    }

    public convenience init(bundled id: String, bundle: Bundle) {
        let data = bundle.url(forResource: id, withExtension: "loomb", subdirectory: "Loom").flatMap { try? Data(contentsOf: $0) }
        self.init(document: data.flatMap { try? Document(data: $0, limits: .bundled) })
    }

    @discardableResult
    public func play(_ event: String, _ arguments: [Value] = [], _ targets: [Target], completion: (() -> Void)? = nil) -> Bool {
        guard let view, view.handle(event, arguments) else {
            completion?()
            return false
        }
        var pending = completion
        var playback = LoomKeyframePlayback()
        for (index, target) in targets.enumerated() {
            guard let layer = target.layer else { continue }
            if playback.mirrored(index, view.mirrorKeyframes(of: target.carrier, onto: layer, flipped: target.flippedParent, holdsLastFrame: target.holdsLastFrame, completion: pending)) {
                pending = nil
            }
        }
        view.forgetKeyframeMirrors()
        pending?()
        return playback.played
    }
}
