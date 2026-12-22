import Foundation

protocol IsolatedImageService {
    associatedtype Image
    func decodePNG(_ bytes: Data) throws -> Image
}

extension Clipboard {
    func copyPNG(_ bytes: Data) -> Bool {
        guard !bytes.isEmpty, bytes.count <= Format.png.limit else { return false }
        return replace([.png: Array(bytes)])
    }

    var png: Data? { read(.png).map { Data($0) } }

    func image<Service: IsolatedImageService>(using service: Service?) -> Service.Image? {
        guard let service, let bytes = png else { return nil }
        return try? service.decodePNG(bytes)
    }
}
