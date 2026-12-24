import Foundation
import LoomModelPayload
import LoomWireBytes
import XCTest
@testable import LoomGLTF

final class GLTFMeshoptTests: XCTestCase {
    private struct Sample {
        let name: String
        let count: Int
        let stride: Int
        let mode: GLTFMeshopt.Mode
        let filter: GLTFMeshopt.Filter
        let checksum: UInt32
        let data: String

        func decode(_ data: Data) throws -> Data? {
            try XCTUnwrap(GLTFMeshopt(count: count, stride: stride, mode: mode, filter: filter)).decode(data)
        }
    }

    private let samples = [
        Sample(name: "blocksV0", count: 270, stride: 8, mode: .attributes, filter: .none, checksum: 0x1A30D58F, data: "oKqqqqoEhmRmaEZoSGSEhGhmZmZmRmaEhGaEZmaGZkhmRoRmZmhGaGZGhIZkaGZkaGSEZmZoZkhkZmhkhkZmZmhGaEhkhmSEZoRoZIZISGRmhmRoZmSGZGZmZmhGhkZoZGaEaEhISEhkaGRmaEZmhkaEZoSEhkhIZmZmSGZISEaEZmhkZgAEEAAACAAAAAACAP////8Ai4uLi4uLi4uLi4uLi4uLi4uLi4uLi4uLi4uLi4uLi4uLi4uLi4uLi4uLi4uLi4uLi4uLi4uLi4uLi4uLi4uLi4uLi4uLi4uLi4uLi4uLi4uLi4uLi4uLi4uLi4uLi4uLi4uLi4uLi4uLi4uLi4uLi4uLi4uLi4uLi4uLi4uLi4uLi4uLi4uLi4uLi4uLi4uLi4uLi4uLi4uLi4uLi4uLi4uLi4uLi4uLi4uLi4uLi4uLi4uLi4uLi4uLi4uLi4uLi4uLi4uLi4uLi4uLi4uLi4uLi4uLi4uLi4uLi4uLi4uLi4uLi4uLi4uLi4uLi4uLi4uLi4uLi4uLi4uLi4uLVVVVVRAQEEBBAQEEBAQQEBBAQEEBAQQEBBAQEEBAQQEBBAQEEBAQQEEBAQQEBBAQEEBAQQEBBAQEEBAQQEBBAQEEBARBEARBMAAAADkPAAAA0dIA8AAA7e4ADwAAKikAAPAAIB8AAA8ADAtBEARBMAAAALYPAAAAnp0A8AAAs7QADwAAz9AAAPAAODcAAA8AXFv/////AIB/gH+Af4B/gH+Af4B/gH+Af4B/gH+Af4B/gH+Af4B/gH+Af4B/gH+Af4B/gH+Af4B/gH+Af4B/gH+Af4B/gH+Af4B/gH+Af4B/gH+Af4B/gH+Af4B/gH+Af4B/gH+Af4B/gH+Af4B/gH+Af4B/gH+Af4B/gH+Af4B/gH+Af4B/gH+Af4B/gH+Af4B/gH+Af4B/gH+Af4B/gH+Af4B/gH+Af4B/gH+Af4B/gH+Af4B/gH+Af4B/gH+Af4B/gH+Af4B/gH+Af4B/gH+Af4B/gH+Af4B/gH+Af4B/gH+Af4B/gH+Af4B/gH+Af4B/gH+Af4B/gH+Af4B/gH+Af4B/gP////8Ax8jHyMfIx8jHyMfIx8jHyMfIx8jHyMfIx8jHyMfIx8jHyMfIx8jHyMfIx8jHyMfIx8jHyMfIx8jHyMfIx8jHyMfIx8jHyMfIx8jHyMfIx8jHyMfIx8jHyMfIx8jHyMfIx8jHyMfIx8jHyMfIx8jHyMfIx8jHyMfIx8jHyMfIx8jHyMfIx8jHyMfIx8jHyMfIx8jHyMfIx8jHyMfIx8jHyMfIx8jHyMfIx8jHyMfIx8jHyMfIx8jHyMfIx8jHyMfIx8jHyMfIx8jHyMfIx8jHyMfIx8jHyMfIx8jHyMfIx8jHyMfIx8jHyMfIx8jHyMfIx8jHyMfIx8jHyMfIx8jHAmhkaEhIZmYAAYAAAAADi4uLi4uLi4uLi4uLi4sAAAEQEBBAAAADf4B/gH+Af4B/gH+Af4AAAAPIx8jHyMfIx8jHyMfIxwAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAQAwdSalAAA="),
        Sample(name: "blocksV1", count: 270, stride: 8, mode: .attributes, filter: .none, checksum: 0xA967109F, data: "obnBqqqqqgSGRoZmRmaEhGhGhkhmRoSGSGSGZIZISGRoSGSEZmZoZIZGZoZIZGhmZIRmZmaGRoZkZmaEhIRmhIZGhmRoSGZmRoZmRmhIZmZIZmZkaGZGZoZkhIRmaEhkaGZkhmZkhmZGhkhmZkaGZmZGhGZoZkaEhIZIRoRoZISGZmZkhISGAIuLi4uLi4uLi4uLi4uLi4uLi4uLi4uLi4uLi4uLi4uLi4uLi4uLi4uLi4uLi4uLi4uLi4uLi4uLi4uLi4uLi4uLi4uLi4uLi4uLi4uLi4uLi4uLi4uLi4uLi4uLi4uLi4uLi4uLi4uLi4uLi4uLi4uLi4uLi4uLi4uLi4uLi4uLi4uLi4uLi4uLi4uLi4uLi4uLi4uLi4uLi4uLi4uLi4uLi4uLi4uLi4uLi4uLi4uLi4uLi4uLi4uLi4uLi4uLi4uLi4uLi4uLi4uLi4uLi4uLi4uLi4uLi4uLi4uLi4uLi4uLi4uLi4uLi4uLi4uLi4uLi4uLi4uLi4uLi4uLi1VVVVU6qqqqEqqqqqqqqqqqr6qqqrKyqqqqqqqqqqqq+qqqBgaqqqqqqqqqqqqvqqpmZqqqqqqqqqqqqqr6qhYWqqqqqqqqqqqqqq+qSkpBEARBAgB5DAC+vjAAGRnAAHV1AAN3dwAMgYFBAARBAgACDAADA8AAAgIAAwEBAAwDAwBxcXFxcXFxcXFxcXFxcXFxcXFxcXFxcXFxcXFxcXFxcXFxcXFxcXFxcXFxcXFxcXFxcXFxcXFxcXFxcXFxcXFxcXFxcXFxcXFxcXFxcXFxcXFxcXFxcXFxcXFxcXFxcXFxcXFxcXFxcXFxcXFxcXFxcXFxcXFxcXFxcXFxcXFxcXFxcXFxcXFxcXFxcXFxcXFxcXFxcXFxcXFxcXFxcXFxcXFxcXFxcXFxcXFxcXFxcXFxcXFxcXFxcXFxcXFxcXFxcXFxcXFxcXFxcXFxcXFxcXFxcXFxcXFxcXFxcXFxcXFxcXFxcXFxcXFxcXFxcXFxcXFxcXFxcXFxcXFxcXG56QJGhmZmZmZkAIuLi4uLi4uLi4uLi4uLAaqqqqBxcXFxcXFxcXFxcXFxcQAAAAAAAAAAAAAAAAAAAQAwdU2eAAABIg=="),
        Sample(name: "noiseV0", count: 37, stride: 4, mode: .attributes, filter: .none, checksum: 0x691318F2, data: "oB8Ad2pqHlfhln4Lw2QwIp49LN0uC/zqoECyrZ8xkgefTf/AAABwFrjw6R8A3sbW19jGb1cIlR35w+coRU2iQ5CKmJQak7LvdCTSbf/AAAAUSkuQVx8AprDSL+QKTeLrfNiFJ7kp7bdckEFT8pBlYP1QEM2li//AAABnFxSiiR8AHJH6PUbo7R1KQye0rNqR3GcoLyoSNAGWmyqb+00STf/AAACHHDbZRQAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA+s/5Z"),
        Sample(name: "noiseV1", count: 37, stride: 4, mode: .attributes, filter: .none, checksum: 0x691318F2, data: "of8Ad2pqHlfhln4Lw2QwIp49LN0uC/zqoECyrZ8xkgefTXAWuPDpAN7G1tfYxm9XCJUd+cPnKEVNokOQipiUGpOy73Qk0m0USkuQVwCmsNIv5ApN4ut82IUnuSntt1yQQVPykGVg/VAQzaWLZxcUookAHJH6PUbo7R1KQye0rNqR3GcoLyoSNAGWmyqb+00STYccNtlFAAAAAAAAAAAAAAAAAAAAAAAAAD6z/lkA"),
        Sample(name: "floats", count: 20, stride: 12, mode: .attributes, filter: .none, checksum: 0x7B92F833, data: "ob+/vwDrwWZvR3B5ZVHC7PYA9etv62XhAFH1Zj3hPRRmuPVRKAAoUT1RZnoABhgmNkZKMjhCSigsMDQ4JCAiJADM9t9IcDng9vW2ZVtRRyVm7HD2AMwoeuE9bXooKIFmj7jhv2ZRPSgADBwsPEpANDxEPiouMDY2ICAiJAB5UdYA1abBUmaRSFJcZgTDxEbOABS4owCjDfW4Zl/huI9mnfX14cwAEiIwQFA0NkBGNCowMjYuICAkJAAAAAAAAAAAAAAAgD86bYA/6LSBPwEBAQ=="),
        Sample(name: "wide", count: 3, stride: 256, mode: .attributes, filter: .none, checksum: 0x7BF42C18, data: "oaurq6urq6urq6urq6urq6urq6urq6urq6urq6urq6urq6urq6urq6urq6urq6urq6urq6urq6urq6urq6urq6sAAgIAAgIAAgIAAgIAAgIAAgIAAgIAAgIAAgIAAgIAAgIAAgIAAgIAAgIAAgIAAgIAAgIAAgIAAgIAAgIAAgIAAgIAAgIAAgIAAgIAAgIAAgIAAgIAAgIAAgIAAgIAAgIAAgIAAgIAAgIAAgIAAgIAAgIAAgIAAgIAAgIAAgIAAgIAAgIAAgIAAgIAAgIAAgIAAgIAAgIAAgIAAgIAAgIAAgIAAgIAAgIAAgIAAgIAAgIAAgIAAgIAAgIAAgIAAgIAAAAA6AMAANAHAAC4CwAAoA8AAIgTAABwFwAAWBsAAEAfAAAoIwAAECcAAPgqAADgLgAAyDIAALA2AACYOgAAgD4AAGhCAABQRgAAOEoAACBOAAAIUgAA8FUAANhZAADAXQAAqGEAAJBlAAB4aQAAYG0AAEhxAAAwdQAAGHkAAAB9AADogAAA0IQAALiIAACgjAAAiJAAAHCUAABYmAAAQJwAACigAAAQpAAA+KcAAOCrAADIrwAAsLMAAJi3AACAuwAAaL8AAFDDAAA4xwAAIMsAAAjPAADw0gAA2NYAAMDaAACo3gAAkOIAAHjmAABg6gAASO4AADDyAAAY9gAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=="),
        Sample(name: "turned", count: 33, stride: 4, mode: .attributes, filter: .none, checksum: 0xDE47B32B, data: "oUoFSpJA//////8kSf//////BRVVVVVVVVVVAQABAAAAAAAAAAAAAAAAAAAAAAAAAAAAoD8B"),
        Sample(name: "octahedral8", count: 24, stride: 4, mode: .attributes, filter: .octahedral, checksum: 0x9BCCF303, data: "oAcAJUKmF9XC84CQL+J/P2cF//8AADx+4J+2TEPFBwAlLXxHWmHRnSXEO8ai0zD//wAAsRYNm/A5RHoACgNDQ0NDQ0NDQ0NDQwAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA2Nt/gQ=="),
        Sample(name: "octahedral12", count: 24, stride: 8, mode: .attributes, filter: .octahedral, checksum: 0x41D4C8F1, data: "oAcA43Q+C1L47SPLKJeMk3dQ//8AAGU9h7fqzv2xCgED//Um4W/9ERgPFxihE/+8AAAAABEYBwAJyJiPzvCN5cF6yh9rUxv//wAAxc6339FCJP4HAAsOEwwTChQZEBEcFRQDAPv/AAAHChkSDQQSAAAKA0NDQ0NDQ0NDQ0NDAAAAAAUZmZmZmZkAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAUFegX/BwGA"),
        Sample(name: "quaternion", count: 24, stride: 8, mode: .attributes, filter: .quaternion, checksum: 0x76B4784E, data: "oAcAx9tDZxPdV6hX33P+vdan//8AALRTknB/WVRNCgQ4n9/x+VLEGBAVFvkEYz8AAAAADxIHAKYeovQRfyK+NFtcERM6Tv//AAAydOEv2WBLoAoKCVUan3ZfiBgPWf9KhgAAAAAYGQcARSnhnCgYsa2uAMzIE+U3//8AADwkP4jwvjv5Bg84tEK6DxRgFBP+/wAACRQFCBUWDwYEAyBDIyFBQYMMAAADBAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAT+tgBevn8Bw=="),
        Sample(name: "exponential", count: 12, stride: 12, mode: .attributes, filter: .exponential, checksum: 0xEB3A6F3E, data: "oAE///wArfBQNIwkPFfSwwE/8AAARU4bg1IBAGAAAAE88O4ABxMYAwcFAT/AfwAD3aQ+b1oYAT4AfgBkZWlqAQYAQgABPPDuAAcTGAMHBQE///8Am6xDg+xMzIHL9QQBG/8/AEdsjeYxS2AdARmYGAABPPDuAAcTGAMHBQAAAAAAAAAAAAAAAAAAAAAAAAAAVyMADQAAAA0AAAAN"),
        Sample(name: "color8", count: 24, stride: 4, mode: .attributes, filter: .color, checksum: 0x564B9F8D, data: "of8ADm1mEEkzfC8TJwQ2UWSXcgIQJVZLFlEAWDKrVDBFVjpVNj7FtMVadFTtWhWLBvAAA3N8biHRojW0cxcRkfwRUQIMOeC9gJMASXpjLGwnbURAJBclIxpwYUtYDJGQCyQAAAAAAAAAAAAAAAAAAAAAAAAAi+EApQA="),
        Sample(name: "color16", count: 24, stride: 8, mode: .attributes, filter: .color, checksum: 0xAE4F5FA4, data: "oXd3ABYrYjmEVPu6pyVaOkQYNyNgPwCq5dHECgBtNhSBRxHpApnAgQAAAAAAGJsuUYHA4vGc8kF8lHBmT8W744xMT8UKA23//nTx918aGx4ZEhZ4GRBwAAAAAABFYiHjyI3/sB/oof4PTJP9Yt/yezLp6wYBn30x93c2bhoRuf8AAAQNGw8EAAHV7mLlpCcB9sbqdN57GZbl5LLDeGuNAgGIAE8CSRHxFBH/AAMCDQkTEA8IAAAAAAAAAAAAAAAAAACbDxv9uQRyGQAB"),
        Sample(name: "grid", count: 252, stride: 2, mode: .triangles, filter: .none, checksum: 0x41158732, data: "4fAQADAwAEACMHAAcAKAATCwALACsAHAATDzIBBAF1ARIGAZYBGQESCgHKARoBHQESDgHwBAB0ABMAAABDD+AkxwATBwEi9gAjBwEi4QQAE0MCABECjWHAB2h1ZneKmGZYlomAFpAAA="),
        Sample(name: "far", count: 267, stride: 4, mode: .triangles, filter: .none, checksum: 0xDA0EA29E, data: "4fAQADAwAEACMHAAcAKAATCwALACsAHAATDzIBBAF1ARIGAZYBGQESCgHKARoBHQESDgHwBAB0ABMAAABDD+AkxwATBwEi9gAjBwEi4QQAE0MCABEP////4QKNYc//rtbbXubbTubTIE/7PubdLFCNnFCAAAdodWZ3iphmWJaJgBaQAA"),
        Sample(name: "strip", count: 80, stride: 2, mode: .indices, filter: .none, checksum: 0x1420AFED, data: "0QChAQQFBAUEBQQFBAUEBQQFBAUEBQQFBAUEBQQFBAUEBQQFBAUEBQQFBAUEBQQFBAUEBQQFBAUEBQQFBAUEBQQFBAUEBQQFBAUEBQQFBAUEBQAAAAA="),
        Sample(name: "jumps", count: 12, stride: 4, mode: .indices, filter: .none, checksum: 0x44225218, data: "0QDBixEMwfTu/wcGEAK/g+r/B+z/DwSj/BUTAAAAAA=="),
    ]

    private let positions = Data(base64Encoded: "oAAAAT8AAAD///8BPwAAAH59fgAAAQwAAAD/AQwAAAB+AAAAAQMAAAB+AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=")!
    private let triangles = Data(base64Encoded: "4fAQAHaHVmd4qYZliWiYAWkAAA==")!

    private func bytes(_ sample: Sample) throws -> Data { try XCTUnwrap(Data(base64Encoded: sample.data)) }

    private func quad(name: String = "EXT_meshopt_compression", _ change: (inout [String: Any]) -> Void = { _ in }) throws -> Data {
        func view(_ from: Int, _ data: Data, _ count: Int, _ stride: Int, _ mode: String, at offset: Int) -> [String: Any] {
            ["buffer": 1, "byteOffset": offset, "byteLength": count * stride, "extensions": [name: [
                "buffer": 0, "byteOffset": from, "byteLength": data.count, "count": count, "byteStride": stride, "mode": mode,
            ]]]
        }
        let data = positions + triangles
        var json: [String: Any] = [
            "asset": ["version": "2.0"], "extensionsUsed": [name], "extensionsRequired": [name],
            "buffers": [["byteLength": data.count, "uri": "data:application/octet-stream;base64," + data.base64EncodedString()], ["byteLength": 60]],
            "bufferViews": [view(0, positions, 4, 12, "ATTRIBUTES", at: 0), view(positions.count, triangles, 6, 2, "TRIANGLES", at: 48)],
            "accessors": [
                ["bufferView": 0, "componentType": 5126, "count": 4, "type": "VEC3", "min": [0, 0, 0], "max": [1, 1, 0.5]],
                ["bufferView": 1, "componentType": 5123, "count": 6, "type": "SCALAR"],
            ],
            "meshes": [["primitives": [["attributes": ["POSITION": 0], "indices": 1]]]], "nodes": [["mesh": 0]], "scenes": [["nodes": [0]]], "scene": 0,
        ]
        change(&json)
        return try JSONSerialization.data(withJSONObject: json)
    }

    private var copyURI: String {
        var data = Data()
        LoomWireBytes.appendWords([0, 0, 0, 1, 0, 0, 0, 1, 0, 1, 1, 0.5] as [Float], to: &data)
        LoomWireBytes.appendWords([0, 1, 2, 2, 1, 3] as [UInt16], to: &data)
        return "data:application/octet-stream;base64," + data.base64EncodedString()
    }

    private func plainQuad() throws -> Data {
        try quad {
            $0["extensionsUsed"] = nil
            $0["extensionsRequired"] = nil
            $0["buffers"] = [["byteLength": 60, "uri": copyURI]]
            $0["bufferViews"] = [["buffer": 0, "byteLength": 48], ["buffer": 0, "byteOffset": 48, "byteLength": 12]]
        }
    }

    private func change(_ json: inout [String: Any], view: Int, _ key: String, _ value: Any) {
        var views = json["bufferViews"] as! [[String: Any]]
        var all = views[view]["extensions"] as! [String: [String: Any]]
        for name in all.keys { all[name]![key] = value }
        views[view]["extensions"] = all
        json["bufferViews"] = views
    }

    private func changeBuffer(_ json: inout [String: Any], _ index: Int, _ key: String, _ value: Any?) {
        var buffers = json["buffers"] as! [[String: Any]]
        buffers[index][key] = value
        json["buffers"] = buffers
    }

    private func quadWithCopy(_ change: (inout [String: Any]) -> Void) throws -> Data {
        try quad {
            $0["extensionsRequired"] = nil
            changeBuffer(&$0, 1, "uri", copyURI)
            change(&$0)
        }
    }

    private func assertRefused(_ data: Data, options: GLTFImportOptions = .standard, limit: Bool = false, line: UInt = #line) {
        XCTAssertThrowsError(try GLTFImporter.payload(from: data, options: options), line: line) { error in
            switch error as? GLTFError {
            case .malformed: XCTAssertFalse(limit, "\(error)", line: line)
            case .limitExceeded: XCTAssertTrue(limit, "\(error)", line: line)
            default: XCTFail("\(error)", line: line)
            }
        }
    }

    func testReadsTheSameBytesAsMeshoptimizer() throws {
        for sample in samples {
            let out = try XCTUnwrap(sample.decode(bytes(sample)), sample.name)
            XCTAssertEqual(out.count, sample.count * sample.stride, sample.name)
            XCTAssertEqual(LoomInflater.crc32([UInt8](out)[...]), sample.checksum, sample.name)
        }
    }

    func testRefusesCutAndExtendedStreams() throws {
        for sample in samples {
            let data = try bytes(sample)
            for length in 0..<data.count { XCTAssertNil(try sample.decode(data.prefix(length)), "\(sample.name) \(length)") }
            XCTAssertNil(try sample.decode(data + [0]), sample.name)
        }
    }

    func testDamagedStreamsDoNotCrash() throws {
        var state: UInt64 = 0x9E37_79B9_7F4A_7C15
        func next(_ limit: Int) -> Int {
            state ^= state << 13
            state ^= state >> 7
            state ^= state << 17
            return Int(state % UInt64(limit))
        }
        for sample in samples {
            let data = try bytes(sample)
            for _ in 0..<400 {
                var damaged = data
                for _ in 0...next(4) { damaged[next(data.count)] = UInt8(next(256)) }
                if let out = try sample.decode(damaged) { XCTAssertEqual(out.count, sample.count * sample.stride) }
            }
        }
    }

    func testRefusesEdgesAndVerticesThatWereNotWritten() throws {
        let layout = try XCTUnwrap(GLTFMeshopt(count: 3, stride: 4, mode: .triangles, filter: .none))
        let table: [UInt8] = [0, 0x10] + [UInt8](repeating: 0, count: 14)
        XCTAssertEqual(layout.decode(Data([0xE1, 0xF0] + table)), Data([0, 0, 0, 0, 1, 0, 0, 0, 2, 0, 0, 0]))
        XCTAssertNil(layout.decode(Data([0xE1, 0x00] + table)))
        XCTAssertNil(layout.decode(Data([0xE1, 0xF1] + table)))
    }

    func testRefusesLayoutsOutsideTheFormat() {
        func isValid(_ count: Int, _ stride: Int, _ mode: GLTFMeshopt.Mode, _ filter: GLTFMeshopt.Filter = .none) -> Bool {
            GLTFMeshopt(count: count, stride: stride, mode: mode, filter: filter) != nil
        }
        XCTAssertTrue(isValid(1, 256, .attributes))
        XCTAssertTrue(isValid(3, 2, .triangles))
        XCTAssertTrue(isValid(1, 12, .attributes, .exponential))
        XCTAssertFalse(isValid(0, 4, .attributes))
        XCTAssertFalse(isValid(1, 260, .attributes))
        XCTAssertFalse(isValid(1, 6, .attributes))
        XCTAssertFalse(isValid(4, 2, .triangles))
        XCTAssertFalse(isValid(3, 1, .indices))
        XCTAssertFalse(isValid(3, 4, .indices, .exponential))
        XCTAssertFalse(isValid(1, 12, .attributes, .octahedral))
        XCTAssertFalse(isValid(1, 4, .attributes, .quaternion))
        XCTAssertFalse(isValid(1, 16, .attributes, .color))
    }

    func testCompressedModelsGiveThePayloadOfPlainOnes() throws {
        let plain = try GLTFImporter.payload(from: plainQuad()).encoded()
        for name in GLTFMeshopt.extensions {
            XCTAssertEqual(try GLTFImporter.payload(from: quad(name: name)).encoded(), plain, name)
            let tagged = try quad(name: name) {
                changeBuffer(&$0, 1, "uri", "copy.bin")
                changeBuffer(&$0, 1, "extensions", [name: ["fallback": true]])
            }
            XCTAssertEqual(try GLTFImporter.payload(from: tagged).encoded(), plain, name)
        }
    }

    func testReadsTheCopyWhenTheExtensionIsOptional() throws {
        let plain = try GLTFImporter.payload(from: plainQuad()).encoded()
        let damaged = "data:application/octet-stream;base64," + Data(count: positions.count + triangles.count).base64EncodedString()
        let changes: [(String, (inout [String: Any]) -> Void)] = [
            ("intact", { _ in }),
            ("damaged", { self.changeBuffer(&$0, 0, "uri", damaged) }),
            ("unknown filter", { self.change(&$0, view: 0, "filter", "FUTURE") }),
            ("missing file", { self.changeBuffer(&$0, 0, "uri", "packed.bin") }),
            ("no data", { self.changeBuffer(&$0, 0, "uri", nil) }),
            ("tagged copy", { self.changeBuffer(&$0, 1, "extensions", ["EXT_meshopt_compression": ["fallback": true]]) }),
        ]
        for (name, change) in changes {
            XCTAssertEqual(try GLTFImporter.payload(from: quadWithCopy(change)).encoded(), plain, name)
        }
    }

    func testMissingDataIsAnErrorWhereItIsNeeded() throws {
        let load = { (data: Data) in _ = try GLTFImporter.payload(from: data) }
        XCTAssertThrowsError(try load(quad { changeBuffer(&$0, 0, "uri", "packed.bin") }))
        XCTAssertThrowsError(try load(quad { changeBuffer(&$0, 0, "uri", nil) }))
        XCTAssertThrowsError(try load(quadWithCopy { changeBuffer(&$0, 1, "uri", "copy.bin") }))
        XCTAssertThrowsError(try load(quadWithCopy {
            changeBuffer(&$0, 1, "uri", nil)
            changeBuffer(&$0, 0, "uri", "packed.bin")
        }))
        XCTAssertNoThrow(try load(quadWithCopy { changeBuffer(&$0, 1, "uri", nil) }))
        XCTAssertThrowsError(try load(quadWithCopy {
            changeBuffer(&$0, 0, "uri", "packed.bin")
            var views = $0["bufferViews"] as! [[String: Any]]
            views.append(["buffer": 0, "byteLength": 4])
            $0["bufferViews"] = views
        }))
    }

    func testRefusesCompressedViewsThatDoNotFit() throws {
        for (key, value) in [("byteLength", 4000), ("byteOffset", 4000), ("count", 3), ("byteStride", 16), ("byteStride", 0), ("buffer", 1), ("buffer", 2), ("mode", "POINTS"), ("filter", "OCTAHEDRAL"), ("filter", 1)] as [(String, Any)] {
            assertRefused(try quad { change(&$0, view: 0, key, value) })
        }
        assertRefused(try quad { json in
            var views = json["bufferViews"] as! [[String: Any]]
            views[1]["extensions"] = nil
            json["bufferViews"] = views
        })
        assertRefused(try quad { json in
            var buffers = json["buffers"] as! [[String: Any]]
            buffers[1]["byteLength"] = 59
            json["buffers"] = buffers
        })
    }

    func testLimitsTheDecompressedSizeBeforeReading() throws {
        let count = 1 << 24
        let large = try quad { json in
            var buffers = json["buffers"] as! [[String: Any]]
            buffers[1]["byteLength"] = count * 12
            json["buffers"] = buffers
            var views = json["bufferViews"] as! [[String: Any]]
            views[0]["byteLength"] = count * 12
            views[1]["byteOffset"] = 0
            json["bufferViews"] = views
            change(&json, view: 0, "count", count)
        }
        assertRefused(large, limit: true)
        var small = GLTFImportOptions.standard
        small.maxBufferBytes = positions.count + triangles.count + 59
        assertRefused(try quad(), options: small, limit: true)
        small.maxBufferBytes += 1
        XCTAssertNoThrow(try GLTFImporter.payload(from: quad(), options: small))
    }

    func testWrongSizesAreRefusedInEveryField() throws {
        let values = [0, 1, positions.count, positions.count + 1, 1 << 27, 1 << 27 + 1, Int(Int32.max), Int(Int32.max) + 1, Int.max]
        for value in values {
            for key in ["count", "byteStride", "byteLength", "byteOffset"] {
                if key == "byteOffset", value == 0 { continue }
                if key == "byteLength", value == positions.count { continue }
                assertRefused(try quad { change(&$0, view: 0, key, value) })
            }
        }
        for value in values where value < 60 { assertRefused(try quad { changeBuffer(&$0, 1, "byteLength", value) }) }
        for value in [60, 1 << 27 + 1, Int(Int32.max)] {
            XCTAssertNoThrow(try GLTFImporter.payload(from: quad { changeBuffer(&$0, 1, "byteLength", value) }))
        }
        assertRefused(try quad { changeBuffer(&$0, 1, "byteLength", Int.max) })
        for count in values where count != 4 {
            let isOverLimit = count >= 1 << 27 && count <= Int(Int32.max) / 12
            assertRefused(try quad { json in
                changeBuffer(&json, 1, "byteLength", Int(Int32.max))
                var views = json["bufferViews"] as! [[String: Any]]
                views[0]["byteLength"] = count > Int.max / 12 ? count : count * 12
                json["bufferViews"] = views
                change(&json, view: 0, "count", count)
            }, limit: isOverLimit)
        }
    }

    func testManyViewsOfOnePieceShareTheLimitOfTheFile() throws {
        let count = 1 << 16, size = count * 4
        let zeros = Data([0xA1]) + Data(repeating: 0xAA, count: count / 256) + Data(count: 24)
        func model(_ copies: Int) throws -> Data {
            try quad { json in
                let data = positions + triangles + zeros
                changeBuffer(&json, 0, "uri", "data:application/octet-stream;base64," + data.base64EncodedString())
                changeBuffer(&json, 0, "byteLength", data.count)
                changeBuffer(&json, 1, "byteLength", size)
                let view: [String: Any] = ["buffer": 1, "byteLength": size, "extensions": ["EXT_meshopt_compression": [
                    "buffer": 0, "byteOffset": positions.count + triangles.count, "byteLength": zeros.count, "count": count, "byteStride": 4, "mode": "ATTRIBUTES",
                ]]]
                json["bufferViews"] = json["bufferViews"] as! [[String: Any]] + [[String: Any]](repeating: view, count: copies)
            }
        }
        var options = GLTFImportOptions.standard
        options.maxBufferBytes = 4 * size + 1000
        XCTAssertNoThrow(try GLTFImporter.payload(from: model(4), options: options))
        assertRefused(try model(5), options: options, limit: true)
        assertRefused(try model(1000), options: options, limit: true)
    }
}
