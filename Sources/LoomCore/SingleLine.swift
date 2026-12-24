import Foundation

public enum LoomSingleLine {
    public static func flattened(_ text: String) -> String {
        guard text.utf16.contains(0x0A) else { return text }
        return text.replacingOccurrences(of: "\r\n", with: " ").replacingOccurrences(of: "\n", with: " ")
    }

    public static func joined(_ text: String) -> String? {
        guard text.contains(where: \.isNewline) else { return nil }
        return text.split(whereSeparator: \.isNewline).joined(separator: " ")
    }

    package static func editorSize(text: CGSize, viewport: CGSize) -> CGSize {
        CGSize(width: max(text.width + 10, viewport.width), height: text.height)
    }
}
