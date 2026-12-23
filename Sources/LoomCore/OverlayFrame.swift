import Foundation
import LoomGeometry

public enum LoomOverlayFrame {
    public static func span(_ rects: [CGRect]) -> CGRect {
        rects.reduce(.null) { $0.union($1) }
    }

    public static func screen(holding rects: [CGRect], of screens: [CGRect]) -> CGRect? {
        guard !rects.isEmpty else { return nil }
        return screens.first { screen in rects.allSatisfy { screen.contains(CGPoint(x: $0.midX, y: $0.midY)) } }
    }

    public static func onScreen(spanning rects: [CGRect], margin: CGFloat, screens: [CGRect]) -> CGRect? {
        guard let screen = screen(holding: rects, of: screens) else { return nil }
        let frame = span(rects).insetBy(dx: -margin, dy: -margin).intersection(screen)
        return frame.isEmpty ? nil : frame
    }
}
