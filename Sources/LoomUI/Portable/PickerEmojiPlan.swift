import LoomGeometry

enum PickerEmojiPlan {
    static let size = CGSize(width: 30, height: 33)
    static let glyphCounts = 1 ... 2

    static func accepts(glyphs: [UInt16], positions: [CGPoint]) -> Bool {
        glyphs.allSatisfy { (136 ... 3843).contains($0) } && positions.allSatisfy { $0 == .zero }
    }

    static func trim(scale: CGFloat) -> (x: Int, y: Int)? {
        scale == 1 ? (1, 2) : scale == 2 ? (2, 5) : nil
    }
}
