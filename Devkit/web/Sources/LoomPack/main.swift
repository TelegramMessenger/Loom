import Foundation
import LoomCompiler
import LoomCore

var arguments = Array(CommandLine.arguments.dropFirst())
var preludeFile: URL?
var output = URL(fileURLWithPath: ".")
var screens: [URL] = []
var vectorFolders: [URL] = []
while !arguments.isEmpty {
    let argument = arguments.removeFirst()
    switch argument {
    case "--prelude": preludeFile = URL(fileURLWithPath: arguments.removeFirst())
    case "--out": output = URL(fileURLWithPath: arguments.removeFirst())
    case "--vectors": vectorFolders.append(URL(fileURLWithPath: arguments.removeFirst()))
    default: screens.append(URL(fileURLWithPath: argument))
    }
}
do {
    let prelude = try Prelude.cached(preludeFile)
    try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
    var failed = false
    for folder in vectorFolders {
        var count = 0
        let walker = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil)
        while let file = walker?.nextObject() as? URL {
            guard file.pathExtension == "svg" else { continue }
            do {
                let vector = try LoomSVG.compile(String(contentsOf: file, encoding: .utf8)).vector
                try Data(vector.encoded()).write(to: file.appendingPathExtension("loomv"))
                count += 1
            } catch {
                FileHandle.standardError.write(Data("\(file.path): \(error)\n".utf8))
            }
        }
        print("\(folder.lastPathComponent): \(count) vectors")
    }
    for screen in screens {
        let file = screen.standardizedFileURL.resolvingSymlinksInPath()
        let folder = file.deletingLastPathComponent()
        do {
            let source = try String(contentsOf: file, encoding: .utf8)
            let document = try LoomCompiler.compile(source, prelude: prelude.text.isEmpty ? nil : prelude.text, libraries: prelude.libraries,
                                                    resources: LoomSVG.fileResolver(base: folder), modules: LoomScreenBuild.moduleFiles(root: folder), sourceID: file.path)
            let name = screen.deletingPathExtension().lastPathComponent + ".loomb"
            try document.encoded().write(to: output.appendingPathComponent(name))
            print("\(name) \(document.nodes.count) nodes, \(document.exprs.count) exprs, \(document.actions.count) actions")
        } catch let error as CompileError {
            FileHandle.standardError.write(Data("\(error.file ?? file.path):\(error.line):\(error.column): \(error.message)\n".utf8))
            failed = true
        }
    }
    exit(failed ? 1 : 0)
} catch {
    FileHandle.standardError.write(Data("LoomPack: \(error)\n".utf8))
    exit(1)
}
