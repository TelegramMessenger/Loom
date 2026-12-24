import Foundation
import LoomCore
import LoomGeometry

struct LoomInteractionHold: Equatable {
    private(set) var isHeld = false

    mutating func change(isHidden: Bool, opacity: Float?, isAttached: Bool) -> Bool? {
        let held = LoomInteractionRules.isHeld(isHidden: isHidden, opacity: opacity)
        guard held != isHeld, isAttached else { return nil }
        isHeld = held
        return held
    }
}

struct LoomInteractionCanvas: Equatable {
    let width: Int
    let height: Int
    let transform: CGAffineTransform

    init?(_ frame: CGRect, scale: CGFloat) {
        guard let pixels = LoomInteractionRules.pixels(frame.size, scale: scale) else { return nil }
        width = pixels.width
        height = pixels.height
        transform = CGAffineTransform(scaleX: scale, y: scale)
            .translatedBy(x: 0, y: frame.height)
            .scaledBy(x: 1, y: -1)
            .translatedBy(x: -frame.minX, y: -frame.minY)
    }
}

enum LoomInteractionPicture<Image> {
    case supplied(Image?)
    case contents(Image)
    case drawn

    init(supplied: Image??, hasChildren: @autoclosure () -> Bool, contents: @autoclosure () -> Image?) {
        if let supplied {
            self = .supplied(supplied)
        } else if !hasChildren(), let contents = contents() {
            self = .contents(contents)
        } else {
            self = .drawn
        }
    }

    func image(draw: () -> Image?) -> Image? {
        switch self {
        case let .supplied(image): return image
        case let .contents(image): return image
        case .drawn: return draw()
        }
    }
}

extension LoomInteractionRules {
    static func whileShown(_ layer: LoomHostLayer?, _ draw: () -> Void) {
        guard let layer, layer.isHidden else { return draw() }
        layer.isHidden = false
        draw()
        layer.isHidden = true
    }
}
