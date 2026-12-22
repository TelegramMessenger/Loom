#if (DEBUG || LOOM_BENCH) && os(macOS)
import AppKit

struct GPUIResource: Hashable {
    var handle: UInt64
    var generation: UInt64 = 1
}

struct GPUIRadii: Equatable {
    static let zero = GPUIRadii()
    var topLeft: Float = 0
    var topRight: Float = 0
    var bottomRight: Float = 0
    var bottomLeft: Float = 0

    var isZero: Bool { topLeft == 0 && topRight == 0 && bottomRight == 0 && bottomLeft == 0 }
}

struct GPUIShadow: Equatable {
    var x: Float = 0
    var y: Float = 0
    var blur: Float = 0
    var spread: Float = 0
    var color: UInt32 = 0
}

struct GPUIQuad: Equatable {
    var rect: CGRect
    var radii = GPUIRadii.zero
    var fill: UInt32 = 0
    var borderWidth: Float = 0
    var border: UInt32 = 0
    var shadow = GPUIShadow()
}

struct GPUIStop: Equatable {
    var location: Float
    var color: UInt32
}

struct GPUIGradient: Equatable {
    enum Kind: Equatable { case linear, radial, sweep }
    var kind = Kind.linear
    var rect: CGRect
    var radii = GPUIRadii.zero
    var start: CGPoint
    var end: CGPoint
    var stops: [GPUIStop]
}

struct GPUIImage: Equatable {
    var resource: GPUIResource
    var rect: CGRect
    var radii = GPUIRadii.zero
    var source = CGRect(x: 0, y: 0, width: 1, height: 1)
    var opacity: Float = 1
}

struct GPUIPathCommand: Equatable {
    enum Verb: UInt32 { case move, line, quadratic, cubic, close }
    var verb: Verb
    var first = CGPoint.zero
    var second = CGPoint.zero
    var third = CGPoint.zero
}

struct GPUIPath: Equatable {
    enum Paint: UInt32 { case fill, stroke }
    enum Cap: UInt32 { case butt, round, square }
    enum Join: UInt32 { case miter, round, bevel }
    var resource: GPUIResource
    var paint = Paint.fill
    var color: UInt32
    var width: Float = 0
    var cap = Cap.butt
    var join = Join.miter
    var evenOdd = false
    var miterLimit: Float = 10
    var trimStart: Float = 0
    var trimEnd: Float = 1
    var dashPhase: Float = 0
    var dashes: [Float] = []
}

enum GPUIItem: Equatable {
    case quad(GPUIQuad)
    case gradient(GPUIGradient)
    case image(GPUIImage)
    case path(GPUIPath)
    case pushClip(CGRect, GPUIRadii)
    case popClip
    case pushOpacity(Float)
    case popOpacity
    case pushTransform(CGAffineTransform)
    case popTransform
    case beginMask
    case maskContent
    case endMask
}

struct GPUIImageUpload {
    var resource: GPUIResource
    var width: Int
    var height: Int
    var bytesPerRow: Int
    var rgba: Data
}

protocol GPUIDisplaySink: AnyObject {
    func begin(sequence: UInt64, time: Double)
    func register(_ image: GPUIImageUpload)
    func register(path: GPUIResource, commands: [GPUIPathCommand])
    func draw(_ item: GPUIItem)
    func release(image: GPUIResource)
    func release(path: GPUIResource)
    func end()
}

enum GPUIColor {
    static func faded(_ color: UInt32, _ opacity: Float) -> UInt32 {
        guard opacity < 1 else { return color }
        let alpha = (Float(color & 0xFF) * max(0, opacity)).rounded()
        return color & 0xFFFF_FF00 | UInt32(alpha)
    }
}

final class GPUIDisplayEncoder: GPUIDisplaySink {
    private enum Opcode: UInt32 {
        case begin = 1, end, quad, linearGradient, image, path
        case pushClip, popClip, pushOpacity, popOpacity, pushTransform, popTransform
        case registerImage, releaseImage, registerPath, releasePath
        case radialGradient = 64, sweepGradient, beginMask, maskContent, endMask
    }

    private var bytes: [UInt8] = []
    private(set) var data = Data()
    private(set) var mutatedResources = false

    private func word(_ value: UInt32) {
        bytes.append(UInt8(truncatingIfNeeded: value))
        bytes.append(UInt8(truncatingIfNeeded: value >> 8))
        bytes.append(UInt8(truncatingIfNeeded: value >> 16))
        bytes.append(UInt8(truncatingIfNeeded: value >> 24))
    }

    private func wide(_ value: UInt64) {
        word(UInt32(truncatingIfNeeded: value))
        word(UInt32(truncatingIfNeeded: value >> 32))
    }

    private func scalar(_ value: Float) { word(value.isFinite ? value.bitPattern : 0) }
    private func scalar(_ value: CGFloat) { scalar(Float(value)) }

    private func point(_ value: CGPoint) {
        scalar(value.x)
        scalar(value.y)
    }

    private func rect(_ value: CGRect) {
        scalar(value.origin.x)
        scalar(value.origin.y)
        scalar(value.size.width)
        scalar(value.size.height)
    }

    private func radii(_ value: GPUIRadii) {
        scalar(value.topLeft)
        scalar(value.topRight)
        scalar(value.bottomRight)
        scalar(value.bottomLeft)
    }

    private func resource(_ value: GPUIResource) {
        wide(value.handle)
        wide(value.generation)
    }

    private func record(_ opcode: Opcode, _ payload: Int = 0) {
        word(opcode.rawValue)
        word(UInt32(8 + payload))
    }

    func begin(sequence: UInt64, time: Double) {
        bytes.removeAll(keepingCapacity: true)
        mutatedResources = false
        record(.begin, 24)
        word(2)
        word(0)
        wide(sequence)
        wide(time.bitPattern)
    }

    func retime(sequence: UInt64, time: Double) {
        guard data.count >= 32 else { return begin(sequence: sequence, time: time) }
        var next = data
        func write(_ value: UInt64, at offset: Int) {
            next[offset] = UInt8(truncatingIfNeeded: value)
            next[offset + 1] = UInt8(truncatingIfNeeded: value >> 8)
            next[offset + 2] = UInt8(truncatingIfNeeded: value >> 16)
            next[offset + 3] = UInt8(truncatingIfNeeded: value >> 24)
            next[offset + 4] = UInt8(truncatingIfNeeded: value >> 32)
            next[offset + 5] = UInt8(truncatingIfNeeded: value >> 40)
            next[offset + 6] = UInt8(truncatingIfNeeded: value >> 48)
            next[offset + 7] = UInt8(truncatingIfNeeded: value >> 56)
        }
        write(sequence, at: 16)
        write(time.bitPattern, at: 24)
        data = next
        bytes = Array(next)
    }

    func register(_ image: GPUIImageUpload) {
        mutatedResources = true
        record(.registerImage, 28 + image.rgba.count)
        resource(image.resource)
        word(UInt32(image.width))
        word(UInt32(image.height))
        word(UInt32(image.bytesPerRow))
        bytes.append(contentsOf: image.rgba)
    }

    func register(path: GPUIResource, commands: [GPUIPathCommand]) {
        mutatedResources = true
        record(.registerPath, 20 + commands.count * 28)
        resource(path)
        word(UInt32(commands.count))
        for command in commands {
            word(command.verb.rawValue)
            point(command.first)
            point(command.second)
            point(command.third)
        }
    }

    func release(image: GPUIResource) {
        mutatedResources = true
        record(.releaseImage, 16)
        resource(image)
    }

    func release(path: GPUIResource) {
        mutatedResources = true
        record(.releasePath, 16)
        resource(path)
    }

    func draw(_ item: GPUIItem) {
        switch item {
        case let .quad(quad):
            record(.quad, 64)
            rect(quad.rect)
            radii(quad.radii)
            word(quad.fill)
            scalar(quad.borderWidth)
            word(quad.border)
            scalar(quad.shadow.x)
            scalar(quad.shadow.y)
            scalar(quad.shadow.blur)
            scalar(quad.shadow.spread)
            word(quad.shadow.color)
        case let .gradient(gradient):
            let opcode: Opcode = gradient.kind == .linear ? .linearGradient : gradient.kind == .radial ? .radialGradient : .sweepGradient
            record(opcode, 52 + gradient.stops.count * 8)
            rect(gradient.rect)
            radii(gradient.radii)
            point(gradient.start)
            point(gradient.end)
            word(UInt32(gradient.stops.count))
            for stop in gradient.stops {
                scalar(stop.location)
                word(stop.color)
            }
        case let .image(image):
            record(.image, 68)
            resource(image.resource)
            rect(image.rect)
            radii(image.radii)
            rect(image.source)
            scalar(image.opacity)
        case let .path(path):
            record(.path, 60 + path.dashes.count * 4)
            resource(path.resource)
            word(path.paint.rawValue)
            word(path.color)
            scalar(path.width)
            word(path.cap.rawValue)
            word(path.join.rawValue)
            word(path.evenOdd ? 1 : 0)
            scalar(path.miterLimit)
            scalar(path.trimStart)
            scalar(path.trimEnd)
            scalar(path.dashPhase)
            word(UInt32(path.dashes.count))
            for dash in path.dashes { scalar(dash) }
        case let .pushClip(clip, corners):
            record(.pushClip, 32)
            rect(clip)
            radii(corners)
        case .popClip: record(.popClip)
        case let .pushOpacity(opacity):
            record(.pushOpacity, 4)
            scalar(opacity)
        case .popOpacity: record(.popOpacity)
        case let .pushTransform(transform):
            record(.pushTransform, 24)
            scalar(transform.a)
            scalar(transform.b)
            scalar(transform.c)
            scalar(transform.d)
            scalar(transform.tx)
            scalar(transform.ty)
        case .popTransform: record(.popTransform)
        case .beginMask: record(.beginMask)
        case .maskContent: record(.maskContent)
        case .endMask: record(.endMask)
        }
    }

    func end() {
        record(.end)
        data = Data(bytes)
    }
}
#endif
