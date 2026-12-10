#if os(Windows)
import Foundation
import LoomGeometry
import LoomGraphics

public typealias LoomFont = LoomDirectWriteFont

public final class LoomDirectWriteFont: Hashable {
    public struct Weight: RawRepresentable, Hashable {
        public var rawValue: CGFloat

        public init(rawValue: CGFloat) {
            self.rawValue = rawValue
        }

        public init(_ rawValue: CGFloat) {
            self.rawValue = rawValue
        }

        public static let ultraLight = Weight(-0.8)
        public static let thin = Weight(-0.6)
        public static let light = Weight(-0.4)
        public static let regular = Weight(0)
        public static let medium = Weight(0.23)
        public static let semibold = Weight(0.3)
        public static let bold = Weight(0.4)
        public static let heavy = Weight(0.56)
        public static let black = Weight(0.62)

        var directWrite: Int32 {
            let named: [(Weight, Int32)] = [(.ultraLight, 100), (.thin, 200), (.light, 300), (.regular, 400), (.medium, 500), (.semibold, 600), (.bold, 700), (.heavy, 800), (.black, 900)]
            var nearest = named[0]
            for step in named where abs(step.0.rawValue - rawValue) < abs(nearest.0.rawValue - rawValue) {
                nearest = step
            }
            return nearest.1
        }
    }

    public let familyName: String
    public let pointSize: CGFloat
    public let weight: Weight
    public let isItalic: Bool
    public let monospacedDigits: Bool
    public let ascent: CGFloat
    public let descent: CGFloat
    public let leading: CGFloat
    public let capHeight: CGFloat
    public let xHeight: CGFloat
    let face: FontFace

    private init(family: String, size: CGFloat, weight: Weight, italic: Bool, monospacedDigits: Bool, face: FontFace) {
        familyName = family
        pointSize = size
        self.weight = weight
        isItalic = italic
        self.monospacedDigits = monospacedDigits
        self.face = face
        let metrics = face.exists ? try! face.metrics(Float(size)) : []
        func metric(_ index: Int) -> CGFloat { index < metrics.count ? CGFloat(metrics[index]) : 0 }
        ascent = metric(0)
        descent = metric(1)
        leading = metric(2)
        capHeight = metric(3)
        xHeight = metric(4)
    }

    private convenience init(family: String, size: CGFloat, weight: Weight, italic: Bool = false, monospacedDigits: Bool = false) {
        let face = try! FontSystem.createFontFace(family, weight.directWrite, italic)!
        self.init(family: family, size: size, weight: weight, italic: italic, monospacedDigits: monospacedDigits, face: face)
    }

    public convenience init?(name: String, size: CGFloat) {
        guard let face = try! FontSystem.createFontFace(name, Weight.regular.directWrite, false), face.exists else { return nil }
        self.init(family: name, size: size, weight: .regular, italic: false, monospacedDigits: false, face: face)
    }

    public static func systemFont(ofSize size: CGFloat, weight: Weight = .regular) -> LoomDirectWriteFont {
        LoomDirectWriteFont(family: "Segoe UI", size: size, weight: weight)
    }

    public static func boldSystemFont(ofSize size: CGFloat) -> LoomDirectWriteFont {
        systemFont(ofSize: size, weight: .bold)
    }

    public static func monospacedDigitSystemFont(ofSize size: CGFloat, weight: Weight) -> LoomDirectWriteFont {
        LoomDirectWriteFont(family: "Segoe UI", size: size, weight: weight, monospacedDigits: true)
    }

    public static func monospacedSystemFont(ofSize size: CGFloat, weight: Weight) -> LoomDirectWriteFont {
        LoomDirectWriteFont(family: "Consolas", size: size, weight: weight)
    }

    public var fontName: String { "\(familyName)-\(weight.directWrite)\(isItalic ? "i" : "")" }

    public func withItalic() -> LoomDirectWriteFont {
        LoomDirectWriteFont(family: familyName, size: pointSize, weight: weight, italic: true, monospacedDigits: monospacedDigits)
    }

    public func withDesign(_ design: String) -> LoomDirectWriteFont? {
        let family: String
        switch design {
        case "monospaced": family = "Consolas"
        case "serif": family = "Cambria"
        default: return nil
        }
        let font = LoomDirectWriteFont(family: family, size: pointSize, weight: weight, italic: isItalic, monospacedDigits: monospacedDigits)
        return font.face.exists ? font : nil
    }

    public static func == (lhs: LoomDirectWriteFont, rhs: LoomDirectWriteFont) -> Bool {
        lhs.familyName == rhs.familyName && lhs.pointSize == rhs.pointSize && lhs.weight == rhs.weight && lhs.isItalic == rhs.isItalic && lhs.monospacedDigits == rhs.monospacedDigits
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(familyName)
        hasher.combine(pointSize)
        hasher.combine(weight)
        hasher.combine(isItalic)
        hasher.combine(monospacedDigits)
    }
}

package struct LoomTextFont {
    package let native: LoomFont

    package init(_ native: LoomFont) {
        self.native = native
    }

    package var ascent: CGFloat { native.ascent }
    package var descent: CGFloat { native.descent }
    package var leading: CGFloat { native.leading }
    package var capHeight: CGFloat { native.capHeight }
}
#endif
