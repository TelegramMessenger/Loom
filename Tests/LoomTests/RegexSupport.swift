@testable import LoomCore

extension LoomRegex {
    struct Categories {
        static let letter = Categories(pattern: "\\p{L}")
        static let mark = Categories(pattern: "\\p{M}")
        static let number = Categories(pattern: "\\p{N}")

        let pattern: String
        let programs = ProgramCache()

        func contains(_ code: UInt32) -> Bool {
            guard let scalar = Unicode.Scalar(code), scalar.properties.generalCategory != .unassigned else { return false }
            return LoomRegex.matches(String(scalar), pattern: pattern, cache: programs) == true
        }
    }
}

extension LoomRegex {
    static func filter(_ pattern: String) -> String? {
        problem(in: pattern) == nil ? pattern : nil
    }

    static func matches(_ input: String, program: String) -> Bool {
        LoomTextFilter.allows(program, input)
    }
}
