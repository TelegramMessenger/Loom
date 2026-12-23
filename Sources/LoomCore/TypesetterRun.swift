import Foundation

public enum LoomTypesetter {
    public struct Run: Equatable {
        public var text: String
        public var font: LoomFont?
        public var kern: CGFloat
        public var token: Bool

        public init(_ text: String, font: LoomFont? = nil, kern: CGFloat = 0, token: Bool = false) {
            self.text = text
            self.font = font
            self.kern = kern
            self.token = token
        }
    }

    static func lineBreakLength(_ suggested: Int, in string: NSString, at index: Int) -> Int {
        suggested > 0 ? suggested : string.rangeOfComposedCharacterSequence(at: index).length
    }
}
