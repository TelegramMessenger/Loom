import Foundation

public enum LoomLazyTextFindStatus: Equatable, Sendable {
    case searching
    case complete
    case incomplete
    case invalidated
    case cancelled
}

public struct LoomLazyTextFindRecord: Equatable {
    public let key: Value
    public let row: Int
    public let path: [Int]
    public let location: Int
    public let length: Int
    public let text: String

    public init(key: Value, row: Int, path: [Int], location: Int, length: Int, text: String) {
        self.key = key
        self.row = row
        self.path = path
        self.location = location
        self.length = length
        self.text = text
    }
}

public struct LoomLazyTextFindBuffer: Equatable {
    public static let initialGlyphBudget = 1_048_576
    public static let maximumResults = 16_384
    public static let maximumBatchRows = 64

    public let totalRows: Int
    public private(set) var status: LoomLazyTextFindStatus
    public private(set) var processedRows = 0
    public var remainingGlyphs: Int
    public private(set) var omitted = false
    public private(set) var records: [LoomLazyTextFindRecord] = []

    public init(totalRows: Int, emptyQuery: Bool, glyphBudget: Int = LoomLazyTextFindBuffer.initialGlyphBudget) {
        self.totalRows = totalRows
        self.remainingGlyphs = glyphBudget
        self.status = emptyQuery ? .complete : .searching
    }

    public func batchEnd(maximumRows: Int) -> Int {
        min(totalRows, processedRows + min(max(1, maximumRows), Self.maximumBatchRows))
    }

    public var canScanNextRow: Bool {
        remainingGlyphs > 0 && records.count < Self.maximumResults
    }

    public mutating func advanceRow() -> Int {
        let index = processedRows
        processedRows += 1
        return index
    }

    public mutating func markOmitted() {
        omitted = true
    }

    public mutating func markOmittedAndIncomplete() {
        omitted = true
        status = .incomplete
    }

    public mutating func finishBatchIfComplete() {
        if processedRows == totalRows {
            status = omitted ? .incomplete : .complete
        }
    }

    public mutating func append(key: Value, row: Int, path: [Int], location: Int, length: Int, text: String) -> Int? {
        guard records.count < Self.maximumResults else {
            omitted = true
            return nil
        }
        records.append(LoomLazyTextFindRecord(key: key, row: row, path: path, location: location, length: length, text: text))
        return records.count - 1
    }

    public func record(at index: Int) -> LoomLazyTextFindRecord? {
        records.indices.contains(index) ? records[index] : nil
    }

    public func matchIndex(key: Value, path: [Int], location: Int, length: Int, text: String) -> Int? {
        records.firstIndex {
            $0.key == key && $0.path == path && $0.location == location && $0.length == length && $0.text == text
        }
    }

    public mutating func cancel() {
        status = .cancelled
        records.removeAll()
    }

    public mutating func invalidate() {
        status = .invalidated
        records.removeAll()
    }
}
