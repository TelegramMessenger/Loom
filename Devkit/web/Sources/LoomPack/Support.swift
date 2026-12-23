import Foundation

struct Failure: Error, CustomStringConvertible {
    let description: String
    init(_ description: String) { self.description = description }
}

enum Log {
    static func missing(_ kind: String, _ name: String) {}
    static func note(_ text: String) {}
}
