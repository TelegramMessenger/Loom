#if (DEBUG || LOOM_BENCH) && os(macOS)
import Accelerate
import AppKit
import IOSurface

final class GPUIMirrorResources {
    struct Shown {
        var resource: GPUIResource
        var size: CGSize
        var opaque: Bool
    }

    private enum Key: Hashable {
        case object(ObjectIdentifier)
        case made(AnyHashable)
    }

    private final class Entry {
        let owner: AnyObject?
        var resource: GPUIResource
        var size: CGSize
        var opaque: Bool
        var lastFrame: UInt64 = 0
        var registered = false
        var converting = false

        init(owner: AnyObject?, resource: GPUIResource, size: CGSize, opaque: Bool) {
            self.owner = owner
            self.resource = resource
            self.size = size
            self.opaque = opaque
        }
    }

    private final class Conversion {
        let entry: Entry
        let resource: GPUIResource
        let image: CGImage
        var upload: GPUIImageUpload?

        init(entry: Entry, image: CGImage) {
            self.entry = entry
            resource = entry.resource
            self.image = image
        }

        func run() { upload = GPUIMirrorResources.convert(image, resource: resource) }
    }

    static let maximumSide = 8192
    static let maximumPixels = 33_554_432
    static let maximumCommands = 100_000
    static let retainedFrames: UInt64 = 2
    private static let queue = DispatchQueue(label: "loom.gpui.mirror.images", qos: .userInteractive)
    private static var nextHandle: UInt64 = 0
    private static let sRGB = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()

    var asynchronousPixels = 2_000_000
    private(set) var uploads = 0
    private var frame: UInt64 = 0
    private var epoch = 0
    private var images: [Key: Entry] = [:]
    private var paths: [Key: Entry] = [:]
    private var conversions: [Conversion] = []
    private var ready: [(Entry, GPUIImageUpload)] = []
    private var levels: [ObjectIdentifier: (CGImage, Float)] = [:]
    private var newPaths: [(GPUIResource, [GPUIPathCommand])] = []
    private var convertingCount = 0

    var imageCount: Int { images.count }
    var pathCount: Int { paths.count }
    private(set) var hasPendingWork = false

    static func makeHandle() -> GPUIResource {
        nextHandle += 1
        return GPUIResource(handle: nextHandle)
    }

    func reset() {
        epoch += 1
        images.removeAll()
        paths.removeAll()
        levels.removeAll()
        conversions.removeAll()
        ready.removeAll()
        newPaths.removeAll()
        convertingCount = 0
    }

    func beginFrame() { frame += 1 }

    func contents(_ contents: Any, of layer: CALayer) -> Shown? {
        let object = contents as AnyObject
        if CFGetTypeID(object) == CGImage.typeID { return image(object as! CGImage) }
        return raster(object, of: layer)
    }

    func image(_ image: CGImage) -> Shown? {
        let key = Key.object(ObjectIdentifier(image))
        if let entry = images[key] {
            entry.lastFrame = frame
            return shown(entry)
        }
        guard image.width > 0, image.height > 0 else { return nil }
        let opaque: Bool
        switch image.alphaInfo {
        case .none, .noneSkipFirst, .noneSkipLast: opaque = !image.isMask
        default: opaque = false
        }
        let entry = Entry(owner: image, resource: Self.makeHandle(), size: CGSize(width: image.width, height: image.height), opaque: opaque)
        entry.lastFrame = frame
        images[key] = entry
        convertLater(entry, image)
        return shown(entry)
    }

    func made(_ key: AnyHashable, owner: AnyObject? = nil, width: Int, height: Int, rgba: () -> Data?) -> Shown? {
        let key = Key.made(key)
        if let entry = images[key] {
            entry.lastFrame = frame
            return shown(entry)
        }
        guard width > 0, height > 0, let data = rgba(), data.count == width * height * 4 else { return nil }
        let entry = Entry(owner: owner, resource: Self.makeHandle(), size: CGSize(width: width, height: height), opaque: false)
        entry.lastFrame = frame
        images[key] = entry
        ready.append((entry, GPUIImageUpload(resource: entry.resource, width: width, height: height, bytesPerRow: width * 4, rgba: data)))
        return shown(entry)
    }

    func level(_ image: CGImage) -> Float {
        let key = ObjectIdentifier(image)
        if let known = levels[key] { return known.1 }
        guard let context = Self.context(1, 1) else { return 0.65 }
        context.interpolationQuality = .medium
        context.draw(image, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        guard let data = context.makeImage()?.dataProvider?.data as Data?, data.count >= 4, data[3] > 0 else { return 0.65 }
        let level = min(1, (Float(data[0]) + Float(data[1]) + Float(data[2])) / (3 * Float(data[3])))
        if levels.count >= 8 { levels.removeAll() }
        levels[key] = (image, level)
        return level
    }

    private struct ShadowKey: Hashable {
        var image: ObjectIdentifier
        var width: Int
        var height: Int
        var blur: CGFloat
        var color: UInt32
    }

    func shadow(of image: CGImage, width: Int, height: Int, blur: CGFloat, padding: Int, color: UInt32) -> Shown? {
        let key = ShadowKey(image: ObjectIdentifier(image), width: width, height: height, blur: blur, color: color)
        let wide = width + 2 * padding, tall = height + 2 * padding
        guard width > 0, height > 0, wide <= Self.maximumSide, tall <= Self.maximumSide, wide * tall <= 4_000_000 else { return nil }
        return made(key, owner: image, width: wide, height: tall) {
            let bytesPerRow = wide * 4
            var rgba = Data(count: bytesPerRow * tall)
            let ok = rgba.withUnsafeMutableBytes { raw -> Bool in
                guard let base = raw.baseAddress, let context = Self.context(wide, tall, data: base) else { return false }
                let tint = CGColor(srgbRed: CGFloat(color >> 24) / 255, green: CGFloat(color >> 16 & 0xFF) / 255, blue: CGFloat(color >> 8 & 0xFF) / 255, alpha: 1)
                context.setShadow(offset: CGSize(width: 2 * wide, height: 0), blur: 2 * blur, color: tint)
                context.draw(image, in: CGRect(x: padding - 2 * wide, y: padding, width: width, height: height))
                return true
            }
            return ok ? rgba : nil
        }
    }

    func path(_ path: CGPath) -> GPUIResource {
        let key = Key.object(ObjectIdentifier(path))
        if let entry = paths[key] {
            entry.lastFrame = frame
            return entry.resource
        }
        let entry = Entry(owner: path, resource: Self.makeHandle(), size: .zero, opaque: false)
        entry.lastFrame = frame
        paths[key] = entry
        newPaths.append((entry.resource, Self.commands(path)))
        return entry.resource
    }

    static func commands(_ path: CGPath) -> [GPUIPathCommand] {
        var commands: [GPUIPathCommand] = []
        path.applyWithBlock { element in
            guard commands.count < maximumCommands else { return }
            let points = element.pointee.points
            switch element.pointee.type {
            case .moveToPoint: commands.append(.init(verb: .move, first: points[0]))
            case .addLineToPoint: commands.append(.init(verb: .line, first: points[0]))
            case .addQuadCurveToPoint: commands.append(.init(verb: .quadratic, first: points[0], second: points[1]))
            case .addCurveToPoint: commands.append(.init(verb: .cubic, first: points[0], second: points[1], third: points[2]))
            case .closeSubpath: commands.append(.init(verb: .close))
            @unknown default: break
            }
        }
        return commands
    }

    private func shown(_ entry: Entry) -> Shown? {
        if entry.converting { return nil }
        return Shown(resource: entry.resource, size: entry.size, opaque: entry.opaque)
    }

    private func raster(_ object: AnyObject, of layer: CALayer) -> Shown? {
        let key = Key.object(ObjectIdentifier(object))
        let surface = object as? IOSurface
        let generation = surface.map { UInt64($0.seed) + 1 } ?? 1
        let known = images[key]
        if let known, known.resource.generation == generation {
            known.lastFrame = frame
            return shown(known)
        }
        let scale = max(1, layer.contentsScale)
        let points = (object as? NSImage)?.size ?? layer.bounds.size
        let pixels = surface.map { CGSize(width: $0.width, height: $0.height) } ?? CGSize(width: points.width * scale, height: points.height * scale)
        guard pixels.width > 0, pixels.height > 0, pixels.width.isFinite, pixels.height.isFinite else { return nil }
        let fit = min(1, CGFloat(Self.maximumSide) / max(pixels.width, pixels.height), (CGFloat(Self.maximumPixels) / (pixels.width * pixels.height)).squareRoot())
        let width = max(1, Int((pixels.width * fit).rounded(fit < 1 ? .down : .up)))
        let height = max(1, Int((pixels.height * fit).rounded(fit < 1 ? .down : .up)))
        let canvas = CALayer()
        canvas.bounds = CGRect(x: 0, y: 0, width: width, height: height)
        canvas.contents = object
        let bytesPerRow = width * 4
        var data = Data(count: bytesPerRow * height)
        let ok = data.withUnsafeMutableBytes { raw -> Bool in
            guard let base = raw.baseAddress, let context = Self.context(width, height, data: base) else { return false }
            canvas.render(in: context)
            return true
        }
        guard ok else { return nil }
        let entry = known ?? Entry(owner: object, resource: Self.makeHandle(), size: CGSize(width: width, height: height), opaque: false)
        entry.resource.generation = generation
        entry.lastFrame = frame
        images[key] = entry
        ready.append((entry, GPUIImageUpload(resource: entry.resource, width: width, height: height, bytesPerRow: bytesPerRow, rgba: data)))
        return shown(entry)
    }

    private static func context(_ width: Int, _ height: Int, data: UnsafeMutableRawPointer? = nil) -> CGContext? {
        CGContext(data: data, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: sRGB,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    }

    private static func isReadyRGBA(_ image: CGImage) -> Bool {
        guard !image.isMask, image.bitsPerComponent == 8, image.bitsPerPixel == 32, image.alphaInfo == .premultipliedLast else { return false }
        let order = image.bitmapInfo.intersection(.byteOrderMask)
        guard order == .byteOrderDefault || order == .byteOrder32Big else { return false }
        return image.colorSpace?.name == CGColorSpace.sRGB
    }

    private static func isReadyBGRA(_ image: CGImage) -> Bool {
        guard !image.isMask, image.bitsPerComponent == 8, image.bitsPerPixel == 32, image.alphaInfo == .premultipliedFirst else { return false }
        guard image.bitmapInfo.intersection(.byteOrderMask) == .byteOrder32Little else { return false }
        return image.colorSpace?.name == CGColorSpace.sRGB
    }

    private static func convert(_ image: CGImage, resource: GPUIResource) -> GPUIImageUpload? {
        let scale = min(1, CGFloat(maximumSide) / CGFloat(max(image.width, image.height)),
                        (CGFloat(maximumPixels) / (CGFloat(image.width) * CGFloat(image.height))).squareRoot())
        let width = max(1, Int(CGFloat(image.width) * scale))
        let height = max(1, Int(CGFloat(image.height) * scale))
        let readyRGBA = width == image.width && height == image.height && isReadyRGBA(image)
        let readyBGRA = !readyRGBA && width == image.width && height == image.height && isReadyBGRA(image)
        if readyRGBA || readyBGRA,
           let data = image.dataProvider?.data as Data?, image.bytesPerRow >= width * 4, data.count >= image.bytesPerRow * height {
            let total = image.bytesPerRow * height
            if readyRGBA {
                let rgba = data.count == total ? data : data.prefix(total)
                return GPUIImageUpload(resource: resource, width: width, height: height, bytesPerRow: image.bytesPerRow, rgba: rgba)
            }
            let bytesPerRow = width * 4
            var rgba = Data(count: bytesPerRow * height)
            let srcRow = image.bytesPerRow
            let err = data.withUnsafeBytes { srcRaw -> vImage_Error in
                rgba.withUnsafeMutableBytes { dstRaw -> vImage_Error in
                    guard let srcBase = srcRaw.baseAddress, let dstBase = dstRaw.baseAddress else { return kvImageNullPointerArgument }
                    var src = vImage_Buffer(data: UnsafeMutableRawPointer(mutating: srcBase), height: vImagePixelCount(height), width: vImagePixelCount(width), rowBytes: srcRow)
                    var dst = vImage_Buffer(data: dstBase, height: vImagePixelCount(height), width: vImagePixelCount(width), rowBytes: bytesPerRow)
                    let map: [UInt8] = [2, 1, 0, 3]
                    return vImagePermuteChannels_ARGB8888(&src, &dst, map, vImage_Flags(kvImageNoFlags))
                }
            }
            if err == kvImageNoError {
                return GPUIImageUpload(resource: resource, width: width, height: height, bytesPerRow: bytesPerRow, rgba: rgba)
            }
        }
        let bytesPerRow = width * 4
        var rgba = Data(count: bytesPerRow * height)
        let ok = rgba.withUnsafeMutableBytes { raw -> Bool in
            guard let base = raw.baseAddress, let context = context(width, height, data: base) else { return false }
            context.interpolationQuality = scale < 1 ? .high : .none
            context.setBlendMode(.copy)
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard ok else { return nil }
        return GPUIImageUpload(resource: resource, width: width, height: height, bytesPerRow: bytesPerRow, rgba: rgba)
    }

    private func convertLater(_ entry: Entry, _ image: CGImage) {
        let conversion = Conversion(entry: entry, image: image)
        guard image.width * image.height > asynchronousPixels else {
            conversions.append(conversion)
            return
        }
        entry.converting = true
        convertingCount += 1
        let epoch = epoch
        Self.queue.async { [weak self] in
            conversion.run()
            DispatchQueue.main.async {
                guard let self, self.epoch == epoch else { return }
                entry.converting = false
                self.convertingCount = max(0, self.convertingCount - 1)
                guard self.images[.object(ObjectIdentifier(image))] === entry else { return }
                if let upload = conversion.upload { self.ready.append((entry, upload)) }
            }
        }
    }

    func register(in sink: GPUIDisplaySink) {
        let jobs = conversions
        conversions.removeAll(keepingCapacity: true)
        if jobs.count > 1 {
            DispatchQueue.concurrentPerform(iterations: jobs.count) { jobs[$0].run() }
        } else {
            jobs.first?.run()
        }
        for job in jobs {
            if let upload = job.upload { ready.append((job.entry, upload)) }
        }
        for (entry, upload) in ready {
            entry.registered = true
            uploads += 1
            sink.register(upload)
        }
        ready.removeAll(keepingCapacity: true)
        for (resource, commands) in newPaths { sink.register(path: resource, commands: commands) }
        newPaths.removeAll(keepingCapacity: true)
    }

    func release(in sink: GPUIDisplaySink) {
        var waiting = false
        for (key, entry) in images where entry.lastFrame != frame {
            if frame - entry.lastFrame < Self.retainedFrames {
                waiting = true
                continue
            }
            images[key] = nil
            if entry.registered { sink.release(image: entry.resource) }
        }
        for (key, entry) in paths where entry.lastFrame != frame {
            if frame - entry.lastFrame < Self.retainedFrames {
                waiting = true
                continue
            }
            paths[key] = nil
            sink.release(path: entry.resource)
        }
        hasPendingWork = waiting || convertingCount > 0
    }
}
#endif
