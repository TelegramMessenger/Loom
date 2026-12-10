#if os(Windows)
import Foundation
import LoomGraphics
import WinSDK

package enum LoomClipboard {
    package static var read: () -> String = { (try? ClipboardText.read()) ?? "" }
    package static var write: (String) -> Void = { try? ClipboardText.write($0) }

    package static var text: String {
        get { read().replacingOccurrences(of: "\r\n", with: "\n") }
        set { write(newValue.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\n", with: "\r\n")) }
    }
}

package enum LoomCaretBlink {
    package static var period: TimeInterval? {
        let milliseconds = GetCaretBlinkTime()
        return milliseconds == 0 || milliseconds == UInt32.max ? nil : Double(milliseconds) / 1000
    }
}
#endif
