import Foundation
import LoomCore

final class LoomDocumentModalImageStore<Image> {
    var images: [String: Image] = [:]
    var base: ((String) -> Image?)?

    func image(named name: String) -> Image? {
        images[name] ?? base?(name)
    }
}

extension LoomDocumentModalImageStore where Image == LoomPixelImage {
    func context(_ context: LoomUIContext) -> LoomUIContext {
        var context = context
        base = context.theme.images
        context.theme.images = { [weak self] in self?.image(named: $0) }
        return context
    }
}

enum LoomDocumentModalViewPolicy {
    static func passesThrough(redirectsMouse: Bool, hitsChrome: Bool) -> Bool {
        redirectsMouse && hitsChrome
    }

    static func blocksScroll(redirectsMouse: Bool) -> Bool {
        !redirectsMouse
    }

    static func resizeStateValues(size: CGSize) -> [(String, Value)] {
        [("bw", .double(Double(size.width))), ("bh", .double(Double(size.height)))]
    }
}
