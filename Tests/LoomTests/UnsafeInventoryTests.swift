import Foundation
import XCTest

final class UnsafeInventoryTests: XCTestCase {
    static let pattern = #"Unsafe[A-Za-z]*Pointer|withUnsafe|unsafeBitCast|unsafeDowncast|Unmanaged|assumingMemoryBound|bindMemory|withMemoryRebound|unsafeAddress|unsafelyUnwrapped|\.allocate\(|ManagedBuffer|nonisolated\(unsafe\)|@exclusivity\(unchecked\)|loadUnaligned|storeBytes|copyMemory|withContiguousStorageIfAvailable|withContiguousMutableStorageIfAvailable|\.baseAddress"#

    static var packageRoot: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    }

    static func unsafeLineCounts() throws -> [String: Int] {
        let regex = try NSRegularExpression(pattern: pattern)
        let sources = packageRoot.appendingPathComponent("Sources")
        var counts: [String: Int] = [:]
        for module in try FileManager.default.contentsOfDirectory(at: sources, includingPropertiesForKeys: [.isDirectoryKey]) {
            guard (try? module.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else { continue }
            var lines = 0
            let files = FileManager.default.enumerator(at: module, includingPropertiesForKeys: nil)
            while let file = files?.nextObject() as? URL {
                guard file.pathExtension == "swift", let text = try? String(contentsOf: file, encoding: .utf8) else { continue }
                for line in text.split(whereSeparator: \.isNewline) {
                    let string = String(line)
                    if regex.firstMatch(in: string, range: NSRange(string.startIndex..., in: string)) != nil {
                        lines += 1
                    }
                }
            }
            if lines > 0 {
                counts[module.lastPathComponent] = lines
            }
        }
        return counts
    }

    func testUnsafeCodeNeverGrows() throws {
        let baselineURL = Self.packageRoot.appendingPathComponent("docs/unsafe-inventory.json")
        let baseline = try JSONDecoder().decode([String: Int].self, from: Data(contentsOf: baselineURL))
        let counts = try Self.unsafeLineCounts()
        for (module, count) in counts.sorted(by: { $0.key < $1.key }) {
            let allowed = baseline[module] ?? 0
            XCTAssertLessThanOrEqual(count, allowed, "\(module) has \(count) lines of unsafe code and the inventory allows \(allowed). No new unsafe code, in any case: see docs/unsafe.md")
            if count < allowed {
                XCTFail("\(module) went down from \(allowed) to \(count) lines of unsafe code: lower it in docs/unsafe-inventory.json and in the table in docs/unsafe.md")
            }
        }
        for (module, allowed) in baseline where counts[module] == nil {
            XCTFail("\(module) has no unsafe code any more (the inventory says \(allowed)): remove it from docs/unsafe-inventory.json and docs/unsafe.md")
        }
    }

    func testUnsafeDiffChecksPathsGitMarksOrQuotes() throws {
        for header in ["+++ b/My File.swift\t", "+++ \"b/caf\\303\\251.swift\""] {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/bash")
            process.arguments = [Self.packageRoot.appendingPathComponent("scripts/unsafe-diff.sh").path, "-"]
            let input = Pipe()
            process.standardInput = input
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            try process.run()
            input.fileHandleForWriting.write(Data("\(header)\n@@ -0,0 +1 @@\n+let p: UnsafePointer<Int>\n".utf8))
            try input.fileHandleForWriting.close()
            process.waitUntilExit()
            XCTAssertEqual(process.terminationStatus, 1, header)
        }
    }

    func testOnlyTheAtomicsAreWrittenInC() throws {
        let sources = Self.packageRoot.appendingPathComponent("Sources")
        var modules: Set<String> = []
        for module in try FileManager.default.contentsOfDirectory(at: sources, includingPropertiesForKeys: nil) {
            let files = FileManager.default.enumerator(at: module, includingPropertiesForKeys: nil)
            while let file = files?.nextObject() as? URL {
                if ["c", "h", "m", "mm", "cpp", "cc"].contains(file.pathExtension) {
                    modules.insert(module.lastPathComponent)
                }
            }
        }
        XCTAssertEqual(modules, ["Loom2DAtomics", "LoomAtomic"], "Only the atomics are written in C. Moving unsafe Swift into C, C++ or Objective-C does not remove it: see docs/unsafe.md")
    }
}
