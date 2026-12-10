import Foundation
import LoomGeometry
import LoomGraphics
import LoomPlatform
import WindowsFoundation

final class LoomWindowTextInput: LoomTextInputLink {
    private let window: NativeWindow
    private(set) var native: TextInput?
    private(set) weak var client: (any LoomTextInputClient)?

    init(window: NativeWindow) {
        self.window = window
    }

    func focus(_ client: (any LoomTextInputClient)?) {
        guard client !== self.client else { return }
        if self.client != nil { endComposition() }
        self.client = client
        guard let client else {
            try? native?.activate(false)
            try? native?.sync("", 0, 0)
            return
        }
        if native == nil { native = make() }
        sync(client)
        try? native?.activate(true)
    }

    func changed() {
        guard let client else { return }
        sync(client)
        layoutChanged()
    }

    func layoutChanged() {
        if client != nil { try? native?.layoutChanged() }
    }

    func endComposition() {
        try? native?.endComposition()
    }

    func close() {
        client = nil
        try? native?.close()
        native = nil
    }

    private func sync(_ client: any LoomTextInputClient) {
        try? native?.sync(client.inputText, Int32(client.inputAnchor), Int32(client.inputHead))
    }

    private func make() -> TextInput {
        TextInput(
            window,
            { [weak self] start, end, text, from, to in
                self?.client?.replaceInput(Self.range(start, end) ?? NSRange(), with: text, selecting: Self.range(from, to) ?? NSRange())
            },
            { [weak self] start, end in
                self?.client?.selectInput(Self.range(start, end) ?? NSRange())
            },
            { [weak self] composition in
                self?.client?.composeInput(Self.range(composition.start, composition.end), target: Self.range(composition.targetStart, composition.targetEnd))
            },
            { [weak self] start, end in
                guard let client = self?.client else { return Rect() }
                let bounds = client.inputBounds(Self.range(start, end))
                return Rect(x: Float(bounds.minX), y: Float(bounds.minY), width: Float(bounds.width), height: Float(bounds.height))
            }
        )
    }

    private static func range(_ start: Int32, _ end: Int32) -> NSRange? {
        start < 0 ? nil : NSRange(location: Int(start), length: max(0, Int(end - start)))
    }
}
