import Foundation
import LoomCore

public struct LoomLibraryManifest: Codable {
    struct Function: Codable {
        struct Parameter: Codable {
            let name: String
            let type: String
            let nullable: Bool
        }

        let name: String
        let parameters: [String]
        let parameterDetails: [Parameter]?
        let optional: Int
        let kind: String
        let access: String
        let summary: String
        let permission: String?
        let returnType: String?
        let examples: [String]?
        let sensitive: String?
    }

    let name: String
    let summary: String
    let binding: String?
    let functions: [Function]

    public static func load(_ file: URL) throws -> LoomLibrary {
        let manifest = try LoomPortableJSON.decode(Self.self, file: file, Self.init)
        var seen = Set<String>()
        guard !manifest.name.isEmpty, !manifest.name.contains(".") else {
            throw LoomToolError("invalid library name \(manifest.name)")
        }
        let functions = try manifest.functions.map { function -> LoomFunction in
            guard let kind = LoomFunction.Kind(named: function.kind) else {
                throw LoomToolError("invalid function kind \(function.kind)")
            }
            let dedupeKey = function.name + "#" + (kind == .async ? "async" : "sync")
            guard function.name.hasPrefix(manifest.name + "."), seen.insert(dedupeKey).inserted,
                  (0...function.parameters.count).contains(function.optional) else {
                throw LoomToolError("invalid library declaration for \(function.name)")
            }
            guard let access = LoomAccess(named: function.access) else {
                throw LoomToolError("invalid function access \(function.access)")
            }
            var sensitive: LoomSensitivity?
            if let name = function.sensitive {
                guard let value = LoomSensitivity(named: name) else {
                    throw LoomToolError("invalid function sensitivity \(name)")
                }
                sensitive = value
            }
            let types: [String]
            if let details = function.parameterDetails, details.map(\.name) == function.parameters {
                types = details.map { $0.type + ($0.nullable ? "?" : "") }
            } else {
                types = []
            }
            return LoomFunction(function.name, function.parameters, parameterTypes: types, optional: function.optional,
                                kind: kind, access: access, returnType: function.returnType, permission: function.permission,
                                example: function.examples?.first, sensitive: sensitive, summary: function.summary)
        }
        return LoomLibrary(name: manifest.name, summary: manifest.summary, binding: manifest.binding, functions: functions)
    }

    public static func data(_ library: LoomLibrary) throws -> Data {
        let functions = library.functions.map { function -> Function in
            let details = function.parameterTypes.count == function.parameters.count && !function.parameters.isEmpty
                ? zip(function.parameters, function.parameterTypes).map { name, type in
                    Function.Parameter(name: name, type: type.hasSuffix("?") ? String(type.dropLast()) : type, nullable: type.hasSuffix("?"))
                }
                : nil
            return Function(name: function.name, parameters: function.parameters, parameterDetails: details, optional: function.optional,
                            kind: function.kind.name, access: function.access.name, summary: function.summary, permission: function.permission,
                            returnType: function.returnType, examples: function.example.map { [$0] }, sensitive: function.sensitive.map { String(describing: $0) })
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(LoomLibraryManifest(name: library.name, summary: library.summary, binding: library.binding, functions: functions))
    }
}

extension LoomLibraryManifest {
    init(_ value: Value) throws {
        let fields = try LoomRecordFields(value)
        name = try fields.text("name")
        summary = try fields.text("summary")
        binding = try fields.optionalText("binding")
        functions = try fields.list("functions", Function.init)
    }
}

extension LoomLibraryManifest.Function {
    init(_ value: Value) throws {
        let fields = try LoomRecordFields(value)
        name = try fields.text("name")
        parameters = try fields.list("parameters", LoomRecordFields.text)
        parameterDetails = try fields.optional("parameterDetails") { try LoomRecordFields.list($0, Parameter.init) }
        optional = try fields.integer("optional")
        kind = try fields.text("kind")
        access = try fields.text("access")
        summary = try fields.text("summary")
        permission = try fields.optionalText("permission")
        returnType = try fields.optionalText("returnType")
        examples = try fields.optionalTexts("examples")
        sensitive = try fields.optionalText("sensitive")
    }
}

extension LoomLibraryManifest.Function.Parameter {
    init(_ value: Value) throws {
        let fields = try LoomRecordFields(value)
        name = try fields.text("name")
        type = try fields.text("type")
        nullable = try fields.flag("nullable")
    }
}
