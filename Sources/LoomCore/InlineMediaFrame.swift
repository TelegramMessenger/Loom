import Foundation

public enum LoomInlineMediaFrame {
    public static func rect(from left: CGFloat, to right: CGFloat, ascent: CGFloat, descent: CGFloat) -> CGRect {
        let left = floor(left), width = floor(ceil(right) - left)
        return CGRect(x: left + 1, y: floor(-ascent), width: width + width.truncatingRemainder(dividingBy: 2), height: ceil(ascent + descent)).insetBy(dx: -2, dy: -2)
    }

    public static func picture(_ size: CGSize, in frame: CGRect) -> CGRect {
        CGRect(x: frame.midX - size.width / 2, y: frame.midY - size.height / 2 + 1, width: size.width, height: size.height)
    }

    public static func onPixels(_ rect: CGRect, scale: CGFloat) -> CGRect {
        CGRect(x: floor(rect.minX * scale) / scale, y: floor(rect.minY * scale) / scale, width: rect.width, height: rect.height)
    }
}
