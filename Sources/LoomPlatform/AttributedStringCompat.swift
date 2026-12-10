#if canImport(UIKit)
import UIKit

extension NSAttributedString {
    package func doubleClick(at location: Int) -> NSRange {
        let text = string as NSString
        let tokenizer = CFStringTokenizerCreate(nil, text, CFRange(location: 0, length: text.length), kCFStringTokenizerUnitWordBoundary, nil)
        guard !CFStringTokenizerGoToTokenAtIndex(tokenizer, location).isEmpty else { return text.rangeOfComposedCharacterSequence(at: location) }
        let range = CFStringTokenizerGetCurrentTokenRange(tokenizer)
        return NSRange(location: range.location, length: range.length)
    }
}
#endif
