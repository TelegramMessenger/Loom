public enum LoomTextFilter {
    private static let programs = LoomRegex.ProgramCache()

    public static func allows(_ pattern: String, _ replacement: String) -> Bool {
        guard !pattern.isEmpty, !replacement.isEmpty else { return true }
        return LoomRegex.allows(replacement, pattern: pattern, cache: programs)
    }

    public static func admitted(_ replacement: String, by pattern: String) -> String? {
        if allows(pattern, replacement) { return replacement }
        let latin = replacement.map { LoomCodeEntry.digits(in: String($0)).first.map(String.init) ?? String($0) }.joined()
        return allows(pattern, latin) ? latin : nil
    }
}
