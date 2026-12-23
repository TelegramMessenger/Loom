import Foundation
import LoomCompiler

enum LoomScaffold {
    static func files(kind: String, name: String) throws -> [(String, String)] {
        let type = name.split(whereSeparator: { ".-_".contains($0) }).map { $0.prefix(1).uppercased() + String($0.dropFirst()) }.joined()
        guard !type.isEmpty else { throw LoomToolError("include a letter or digit in the name") }
        let symbol = type.first?.isNumber == true ? "Loom" + type : type
        let componentName = LoomSyntax.views.contains(symbol) ? "\(symbol)Component" : symbol
        let body = "Text(label).id(\"title\")"
        let view = kind == "component" ? "component \(componentName)(label) { \(body) }\n\(componentName)(label: label)" : "VStack { \(body) }.id(\"root\")"
        var files = [
            ("\(name).loom", "state label = \"Preview\"\n\(kind == "plugin" ? "meta plugin = \"\(name)\"\n" : "")\(view)\n"),
            ("\(name).test.loom", "test \"renders the fixture\" { expect(element(\"title\").visible); expect(element(\"title\").text == \"Example\") }\n"),
            ("\(name).mock.json", "{\n  \"state\": {\"label\": \"Example\"},\n  \"scenarios\": {\"dark\": {\"theme\": \"dark\"}}\n}\n")
        ]
        if kind == "plugin" {
            files.append(("\(symbol)Plugin.swift", """
            import Foundation
            import LoomCore
            import LoomUI

            final class \(symbol)Plugin: LoomViewPlugin {
                static let install: Void = LoomPlugins.register { _, document in
                    document.meta["plugin"]?.asString == "\(name)" ? \(symbol)Plugin() : nil
                }

                func didRender(_ view: LoomView) {}
                func transform(for element: Element) -> LoomPluginTransform? { nil }
                func mouseDown(_ view: LoomView, at point: CGPoint, event: LoomInputEvent) -> Bool { false }
                func mouseDragged(_ view: LoomView, at point: CGPoint) -> Bool { false }
                func mouseUp(_ view: LoomView, at point: CGPoint) -> Bool { false }
                func detach(_ view: LoomView) {}
            }

            """))
        }
        return files
    }
}
