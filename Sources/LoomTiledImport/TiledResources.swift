import Foundation
import LoomGame

struct TiledResources {
    let mapPath: String
    let tilesets: [String: Data]

    init(mapPath: String, tilesets: [String: Data]) throws {
        self.mapPath = try Self.resolve(mapPath, relativeTo: "")
        self.tilesets = tilesets
    }

    static func resolve(_ path: String, relativeTo document: String) throws -> String {
        guard !path.isEmpty, path.utf8.count <= LoomTiled.maxString,
              !path.unicodeScalars.contains(where: { $0 == ":" || CharacterSet.controlCharacters.contains($0) }) else {
            throw LoomTilemapError("expected a relative asset path of at most \(LoomTiled.maxString) bytes")
        }
        var directory = document.unicodeScalars.split(separator: "/").dropLast().map(String.init)
        let parts = path.unicodeScalars.split(omittingEmptySubsequences: false, whereSeparator: { $0 == "/" || $0 == "\\" })
        for (index, component) in parts.enumerated() {
            let part = String(component)
            guard !part.isEmpty, index < parts.count - 1 || (part != "." && part != "..") else {
                throw LoomTilemapError("expected a relative path to an asset")
            }
            if part == ".." {
                guard directory.popLast() != nil else { throw LoomTilemapError("asset path escapes the resource root") }
            } else if part != "." {
                directory.append(part)
            }
        }
        let result = directory.joined(separator: "/")
        guard result.utf8.count <= LoomTiled.maxString else { throw LoomTilemapError("resolved asset path exceeds \(LoomTiled.maxString) bytes") }
        return result
    }

    func load(_ path: String, remainingBytes: inout Int) throws -> LoomTiledParser.Object {
        guard path.lowercased().hasSuffix(".tsj") || path.lowercased().hasSuffix(".json") else {
            throw LoomTilemapError("expected a .tsj or .json tileset")
        }
        guard let data = tilesets[path] else { throw LoomTilemapError("not supplied") }
        guard data.count <= remainingBytes else { throw LoomTilemapError("map and tilesets exceed \(LoomTiled.maxBytes) bytes") }
        remainingBytes -= data.count
        let object = try LoomTiled.jsonObject(data, name: "tileset")
        guard object["source"] == nil, object["firstgid"] == nil, object["layers"] == nil, object["tilesets"] == nil,
              object["type"] == nil || object["type"] as? String == "tileset",
              object["tilewidth"] != nil, object["tileheight"] != nil else {
            throw LoomTilemapError("expected a standalone JSON tileset with tilewidth and tileheight")
        }
        return object
    }
}
