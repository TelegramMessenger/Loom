import Foundation
import LoomCore

public class LoomIconCatalog {
    public struct FormatError: Error, CustomStringConvertible {
        public let description: String
    }

    private static let counterLock = NSLock()
    private static var counter = 0

    public let identity: Int
    public let table: LoomVectorTable

    public init(table: LoomVectorTable) {
        LoomIconCatalog.counterLock.lock()
        LoomIconCatalog.counter += 1
        identity = LoomIconCatalog.counter
        LoomIconCatalog.counterLock.unlock()
        self.table = table
    }

    public convenience init(bytes: [UInt8]) throws {
        self.init(table: try Self.read(bytes, limitError: FormatError.init))
    }

    static func read(_ bytes: [UInt8], limitError: (String) -> Error) throws -> LoomVectorTable {
        guard bytes.count <= LoomVectorTable.maxIconSetBytes else { throw limitError("icon set is larger than \(LoomVectorTable.maxIconSetBytes) bytes") }
        let table = try LoomVectorTable(bytes: bytes, limits: .skinIcon)
        guard table.count <= LoomVectorTable.maxIconSetEntries else { throw limitError("more than \(LoomVectorTable.maxIconSetEntries) icons") }
        return table
    }

    public final var names: [String] { table.names }

    public final func contains(_ name: String) -> Bool {
        table.contains(name)
    }

    public final func vector(named name: String) -> LoomVector? {
        table.vector(named: name)
    }
}

protocol LoomIconImageFactory {
    associatedtype Image
    func makeIconImage(_ vector: LoomVector) -> Image?
}

final class LoomIconSetImages<Factory: LoomIconImageFactory> {
    let factory: Factory
    private let table: LoomVectorTable
    private let lock = NSLock()
    private var images: [String: Factory.Image] = [:]

    init(table: LoomVectorTable, factory: Factory) {
        self.table = table
        self.factory = factory
    }

    func image(named name: String) -> Factory.Image? {
        guard table.contains(name) else { return nil }
        lock.lock()
        defer { lock.unlock() }
        if let hit = images[name] { return hit }
        guard let vector = table.vector(named: name), let image = factory.makeIconImage(vector) else { return nil }
        images[name] = image
        return image
    }

    var cachedImages: Int {
        lock.lock()
        defer { lock.unlock() }
        return images.count
    }
}
