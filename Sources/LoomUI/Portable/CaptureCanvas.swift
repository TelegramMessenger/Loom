import LoomCore
import LoomGeometry

struct LoomCaptureCanvas: Equatable {
    let width: Int
    let height: Int
    let scale: CGFloat

    init(width: Int, height: Int, scale: CGFloat) {
        self.width = width
        self.height = height
        self.scale = scale
    }

    init(covering size: CGSize, scale: CGFloat) {
        let pixels = LoomCaptureCanvasGeometry.pixelSize(boundsSize: size, scale: scale)
        self.init(width: pixels.width, height: pixels.height, scale: scale)
    }

    var frame: CGRect { LoomElementCapturePlan.canvasFrame(pixelWidth: width, pixelHeight: height) }
    var holder: CGRect { LoomCaptureCanvasGeometry.holderFrame(pixelWidth: width, pixelHeight: height, scale: scale) }
    var transform: CGAffineTransform { CGAffineTransform(a: scale, b: 0, c: 0, d: -scale, tx: 0, ty: CGFloat(height)) }

    func transform(for bounds: CGRect) -> CGAffineTransform {
        let offset = LoomElementCapturePlan.drawOriginOffset(bounds: bounds)
        return transform.translatedBy(x: offset.x, y: offset.y)
    }
}

struct LoomCaptureClear: Equatable {
    let red: Double
    let green: Double
    let blue: Double
    let alpha: Double

    init(_ components: [CGFloat]?) {
        guard let c = components?.map({ Double($0) }), let gray = c.first else {
            (red, green, blue, alpha) = (1, 1, 1, 1)
            return
        }
        alpha = c.count >= 4 ? c[3] : c.count > 1 ? c[1] : 1
        red = gray * alpha
        green = (c.count >= 4 ? c[1] : gray) * alpha
        blue = (c.count >= 4 ? c[2] : gray) * alpha
    }
}
