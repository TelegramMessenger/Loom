import Foundation

public extension FontSpec {
    /// The font that a run asks for on top of this one: its weight, the monospaced face, its own size, or one point less than the font for code.
    /// Every renderer takes the run's font from here and only makes the face of it. `pointSize` tells how big this font is once the theme has
    /// resolved it; it is asked only for code that has no size of its own. What a run names by `fontName` is a family: see `family`.
    func applying(_ run: LoomRun, pointSize: (FontSpec) -> CGFloat) -> FontSpec {
        var font = self
        if let weight = run.weight { font.weight = weight }
        if run.mono { font.monospaced = true; font.digits = nil }
        if let size = run.size {
            font.size = CGFloat(size)
        } else if run.code {
            font.size = max(1, pointSize(font) - 1)
        }
        return font
    }
}
