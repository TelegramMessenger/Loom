import WebKit

public final class WeakScriptMessageHandler: NSObject, WKScriptMessageHandler {
    private let f: (WKScriptMessage) -> Void

    public init(_ f: @escaping (WKScriptMessage) -> Void) {
        self.f = f
        super.init()
    }

    public func userContentController(_ controller: WKUserContentController, didReceive scriptMessage: WKScriptMessage) {
        f(scriptMessage)
    }
}
