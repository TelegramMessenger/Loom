public struct LoomCompilationFailure: Error, CustomStringConvertible {
    public let message: String
    public let line: Int
    public let column: Int
    public let transient: Bool

    public init(message: String, line: Int = 0, column: Int = 0, transient: Bool = false) {
        (self.message, self.line, self.column, self.transient) = (message, line, column, transient)
    }

    public var description: String { line > 0 ? "\(line):\(column): \(message)" : message }
}
