#if os(Linux) || os(Windows)
import CLoomHost
import Foundation
import Loom3D
import LoomCore
import LoomGLTF

final class SceneMedia {
    private struct Shared {
        weak var picture: ScenePicture3D?
    }

    private let images: Images
    private let trust: LoomTrust
    private var pictures: [String: Shared] = [:]
    private var models: [String: Model3DAsset?] = [:]
    private var refused: Set<String> = []

    init(_ images: Images, trust: LoomTrust) {
        (self.images, self.trust) = (images, trust)
    }

    func picture(_ name: String) -> ScenePicture3D? {
        if let known = pictures[name]?.picture { return known }
        guard case let .bitmap(id, _)? = images.art(name), loom_image_state(id) == 1 else { return nil }
        let width = Int(loom_image_width(id)), height = Int(loom_image_height(id))
        var isRead = false
        let made = ScenePicture3D(width: width, height: height) { count in
            isRead = true
            var bytes = [UInt8](repeating: 0, count: count)
            return loom_image_copy(id, &bytes, count) ? bytes : nil
        }
        if !isRead, refused.insert(name).inserted { Log.warn("\(name): \(width) x \(height) px is too large for a 3D surface") }
        pictures[name] = Shared(picture: made)
        return made
    }

    func model(_ name: String) -> Model3DAsset? {
        if let registered = ModelLibrary.asset(named: name, trust: trust) { return registered }
        if let known = models[name] { return known }
        models[name] = .some(nil)
        guard let file = images.file(name), GLTFImporter.fileExtensions.contains(file.pathExtension.lowercased()) else { return nil }
        let limits = ModelLibrary.limits(for: trust)
        let read = { Result { try Model3DAsset(id: name, payload: GLTFImporter.payload(from: Data(contentsOf: file), options: GLTFImportOptions(limits: limits)), limits: limits) } }
        if GlassHost.capturing {
            keep(name, read())
        } else {
            DispatchQueue.global(qos: .userInitiated).async {
                let result = read()
                DispatchQueue.main.async { [weak self] in
                    self?.keep(name, result)
                    loom_host_redraw()
                }
                loom_host_signal()
            }
        }
        return models[name] ?? nil
    }

    private func keep(_ name: String, _ result: Result<Model3DAsset, Error>) {
        switch result {
        case let .success(asset): models[name] = asset
        case let .failure(error): Log.warn("\(name): \(error)")
        }
    }
}
#endif
