import CLoomBridge
import Foundation
import LoomBridge

public struct LoomAsepriteError: Error, Equatable, CustomStringConvertible {
    public var message: String
    public var description: String { message }
    public init(_ message: String) { self.message = message }
}

public struct LoomAsepriteDocument: Equatable {
    public enum TagDirection: Int, Equatable {
        case forward = 0
        case reverse = 1
        case pingPong = 2
        case pingPongReverse = 3
    }

    public struct Tag: Equatable {
        public var name: String
        public var from: Int
        public var to: Int
        public var direction: TagDirection
        public var repeatCount: Int

        public init(name: String, from: Int, to: Int, direction: TagDirection, repeatCount: Int) {
            self.name = name
            self.from = from
            self.to = to
            self.direction = direction
            self.repeatCount = repeatCount
        }
    }

    public struct Slice: Equatable {
        public struct NinePatch: Equatable {
            public var x: Int32
            public var y: Int32
            public var width: Int32
            public var height: Int32
        }
        public struct Pivot: Equatable {
            public var x: Int32
            public var y: Int32
        }
        public var name: String
        public var frame: Int
        public var x: Int32
        public var y: Int32
        public var width: Int32
        public var height: Int32
        public var ninePatch: NinePatch?
        public var pivot: Pivot?
    }

    public struct Layer: Equatable {
        public enum Kind: Int, Equatable {
            case normal = 0
            case group = 1
            case tilemap = 2
        }
        public var name: String
        public var kind: Kind
        public var visible: Bool
        public var opacity: Int
        public var blendMode: Int
        public var childLevel: Int
        public var isBackground: Bool

        public init(name: String, kind: Kind, visible: Bool, opacity: Int, blendMode: Int, childLevel: Int, isBackground: Bool = false) {
            self.name = name
            self.kind = kind
            self.visible = visible
            self.opacity = opacity
            self.blendMode = blendMode
            self.childLevel = childLevel
            self.isBackground = isBackground
        }
    }

    public struct Cel: Equatable {
        public enum Kind: Equatable {
            case raw
            case linked(frame: Int)
            case compressed
        }
        public var layer: Int
        public var x: Int
        public var y: Int
        public var opacity: Int
        public var zIndex: Int = 0
        public var kind: Kind
        public var width: Int
        public var height: Int
        var held: LoomAsepritePixels
        public var pixels: [UInt8] {
            get { held.bytes() }
            set { held = LoomAsepritePixels(newValue) }
        }

        public static func == (left: Self, right: Self) -> Bool {
            left.layer == right.layer && left.x == right.x && left.y == right.y && left.opacity == right.opacity && left.zIndex == right.zIndex
                && left.kind == right.kind && left.width == right.width && left.height == right.height && left.pixels == right.pixels
        }
    }

    public struct Frame: Equatable {
        public var duration: Int
        public var cels: [Cel]
    }

    public let width: Int
    public let height: Int
    public let depth: Int
    public let transparentIndex: Int?
    public let frames: [Frame]
    public let layers: [Layer]
    public let compositesGroups: Bool
    public let tags: [Tag]
    public let slices: [Slice]
    public let palette: [UInt32]
    var source = LoomAsepriteSource(bytes: [])

    public var bytesPerPixel: Int { depth / 8 }
}

struct LoomAsepriteSource: Equatable {
    var bytes: [UInt8]

    static func == (left: Self, right: Self) -> Bool { true }
}

public enum LoomAseprite {
    static let maxBytes = 1 << 26

    public static func parse(_ bytes: [UInt8]) throws -> LoomAsepriteDocument {
        guard bytes.count <= maxBytes else { throw LoomAsepriteError("aseprite file is larger than \(maxBytes >> 20) MB") }
        var reply = try LoomAsepriteReply(loom_aseprite_read(bytes, bytes.count))
        var document = try reply.document(source: bytes)
        document.source = LoomAsepriteSource(bytes: bytes)
        return document
    }
}
