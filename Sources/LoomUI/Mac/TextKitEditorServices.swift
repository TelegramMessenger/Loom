import AppKit

extension LoomTextKitEditor {
    static let serviceTypes: [NSPasteboard.PasteboardType] = [.rtf, .string]

    static func registerServiceTypes() {
        NSApp?.registerServicesMenuSendTypes(serviceTypes, returnTypes: serviceTypes)
    }

    public func acceptsService(sendType: NSPasteboard.PasteboardType?, returnType: NSPasteboard.PasteboardType?) -> Bool {
        guard acceptsTextServices, sendType != nil || returnType != nil else { return false }
        if let sendType, !(Self.serviceTypes.contains(sendType) && selection.length > 0) { return false }
        if let returnType, !(Self.serviceTypes.contains(returnType) && isEditable) { return false }
        return true
    }

    public func writeSelection(to pasteboard: NSPasteboard, types: [NSPasteboard.PasteboardType]) -> Bool {
        let range = selection
        guard range.length > 0 else { return false }
        let text = exportedText(in: range)
        let wanted = Self.serviceTypes.filter(types.contains)
        guard !wanted.isEmpty else { return false }
        pasteboard.declareTypes(wanted, owner: nil)
        var wrote = false
        for type in wanted {
            switch type {
            case .rtf:
                if let data = text.rtf(from: NSRange(location: 0, length: text.length), documentAttributes: [:]) {
                    wrote = pasteboard.setData(data, forType: .rtf) || wrote
                }
            default:
                wrote = pasteboard.setString(text.string, forType: .string) || wrote
            }
        }
        return wrote
    }

    public func readSelection(from pasteboard: NSPasteboard) -> Bool {
        guard isEditable else { return false }
        if let pasteboardHandler, pasteboardHandler(pasteboard) { return true }
        guard let text = readText(from: pasteboard, rich: allowsRichPaste) else { return false }
        unmark()
        return edit(.other, replacing: selection, with: text, checks: true)
    }
}
