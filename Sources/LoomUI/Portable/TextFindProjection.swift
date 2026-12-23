import Foundation
import LoomCore

public struct LoomTextFindProjection {
    public var localize: ((String, [Value]) -> String?)?
    public var evaluate: ((String, [Value]) -> Value?)?
    public var image: ((String) -> LoomPixelImage?)?

    public init(localize: ((String, [Value]) -> String?)? = nil, evaluate: ((String, [Value]) -> Value?)? = nil, image: ((String) -> LoomPixelImage?)? = nil) {
        self.localize = localize
        self.evaluate = evaluate
        self.image = image
    }
}

final class LoomFindProjectionEnvironment: LoomEnvironment {
    let functions: [String]
    let projection: LoomTextFindProjection
    let loomLocale: Locale
    let loomTimeZone: TimeZone
    var unsupported = false

    init(functions: [String], projection: LoomTextFindProjection, live: LoomEnvironment?) {
        self.functions = functions
        self.projection = projection
        loomLocale = live?.loomLocale ?? LoomEnvironmentDefaults.locale
        loomTimeZone = live?.loomTimeZone ?? LoomEnvironmentDefaults.timeZone
    }

    func localized(_ key: String) -> String {
        guard let result = projection.localize?(key, []) else { unsupported = true; return key }
        return result
    }

    func formatted(_ key: String, _ args: [Value]) -> String? {
        guard let result = projection.localize?(key, args) else { unsupported = true; return nil }
        return result
    }

    func imageSize(_ name: String) -> CGSize? {
        unsupported = true
        return nil
    }

    func host(_ index: Int32, _ args: [Value]) -> Value {
        guard functions.indices.contains(Int(index)), let result = projection.evaluate?(functions[Int(index)], args) else { unsupported = true; return .null }
        return result
    }
}
