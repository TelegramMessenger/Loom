#if canImport(Darwin)
import Darwin
#endif
import Foundation
import LoomAssetClient
import LoomAssetWire
import LoomCore

extension NSNumber {
    var isBoolean: Bool {
#if canImport(Darwin)
        CFGetTypeID(self) == CFBooleanGetTypeID()
#else
        String(cString: objCType) == "c"
#endif
    }
}

enum LoomToolJSON {
    static func read(_ url: URL) throws -> Value {
        let limits = LoomAssetValuePayload.Limits.pluginMetadata
        let bytes = try readBytes(url, limit: limits.inputBytes)
        guard let value = LoomJSON.decodeUTF8(bytes, maxBytes: limits.inputBytes, maxNodes: limits.nodes, maxDepth: limits.depth) else {
            throw LoomToolError("Invalid JSON")
        }
        return value
    }

    static func readBytes(_ url: URL, limit: Int) throws -> Data {
#if !canImport(Darwin)
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        let size = (attributes[.size] as? NSNumber)?.intValue ?? 0
        guard attributes[.type] as? FileAttributeType == .typeRegular, size > 0, size <= limit else {
            throw LoomToolError("Invalid file size or type")
        }
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        let bytes = file.readData(ofLength: limit + 1)
        guard bytes.count <= limit else { throw LoomToolError("File exceeds its size limit") }
        return bytes
#else
        let fd = open(url.path, O_RDONLY | O_CLOEXEC | O_NONBLOCK)
        guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { file.closeFile() }
        var details = stat()
        guard fstat(fd, &details) == 0, details.st_mode & S_IFMT == S_IFREG,
              details.st_size > 0, details.st_size <= limit else {
            throw LoomToolError("Invalid file size or type")
        }
        let bytes = file.readData(ofLength: limit + 1)
        guard bytes.count <= limit else { throw LoomToolError("File exceeds its size limit") }
        return bytes
#endif
    }

    static func decode<T: Decodable>(_ type: T.Type, file: URL) throws -> T {
        guard let value = LoomAssetValue(try read(file), limits: .pluginMetadata) else {
            throw LoomToolError("Invalid metadata")
        }
        return try LoomAssetMetadataDecoder.decode(type, from: value)
    }
}
