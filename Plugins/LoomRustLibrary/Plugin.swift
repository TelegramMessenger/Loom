import Foundation
import PackagePlugin

@main struct LoomRustLibrary: BuildToolPlugin {
    func createBuildCommands(context: PluginContext, target: Target) async throws -> [Command] {
        let root = context.package.directory
        let program = URL(fileURLWithPath: root.string).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("rust/app/Cargo.toml")
        if FileManager.default.fileExists(atPath: program.path) { return [] }
        let stamp = context.pluginWorkDirectory.appending(["checked"]).string
        let given = ProcessInfo.processInfo.environment
        let library = given["LOOM_RUST_LIBRARY"].map { Path($0) } ?? root.appending(["rust", "target", "release"])
        #if os(Windows)
        let (list, executable) = ("loom_bridge.d", Path("C:/Windows/System32/WindowsPowerShell/v1.0/powershell.exe"))
        let arguments = ["-NoProfile", "-ExecutionPolicy", "Bypass", "-File", root.appending(["Scripts", "build-rust.ps1"]).string, "-Check", "-Stamp", stamp]
        #else
        let (list, executable) = ("libloom_bridge.d", Path("/bin/bash"))
        let arguments = [root.appending(["Scripts", "build-rust.sh"]).string, "--check", stamp]
        #endif
        let line = (try? String(contentsOfFile: library.appending([list]).string, encoding: .utf8))?.split(whereSeparator: \.isNewline).first ?? ""
        let files = line.replacingOccurrences(of: "\\ ", with: "\u{1}").split(separator: " ").dropFirst()
        return [.buildCommand(
            displayName: "check the Rust library",
            executable: executable,
            arguments: arguments,
            environment: given.filter { ["LOOM_RUST_LIBRARY", "PATH", "SYSTEMROOT"].contains($0.key.uppercased()) },
            inputFiles: files.map { $0.replacingOccurrences(of: "\u{1}", with: " ") }.filter(FileManager.default.fileExists(atPath:)).map { Path($0) },
            outputFiles: [Path(stamp)]
        )]
    }
}
