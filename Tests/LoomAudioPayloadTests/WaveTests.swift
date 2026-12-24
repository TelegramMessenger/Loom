import Foundation
import LoomAudioPayload
import XCTest

final class WaveTests: XCTestCase {
    private func bytes<T: FixedWidthInteger>(_ value: T) -> Data {
        Data((0..<MemoryLayout<T>.size).map { UInt8(truncatingIfNeeded: value >> ($0 * 8)) })
    }

    private func chunk(_ name: String, _ body: Data) -> Data {
        var result = Data(name.utf8) + bytes(UInt32(body.count)) + body
        if !body.count.isMultiple(of: 2) { result.append(0) }
        return result
    }

    private func wave(_ chunks: Data) -> Data {
        Data("RIFF".utf8) + bytes(UInt32(chunks.count + 4)) + Data("WAVE".utf8) + chunks
    }

    private func format(_ bits: UInt16, channels: UInt16 = 1, tag: UInt16 = 1, precision: UInt16? = nil, mask: UInt32 = 0) -> Data {
        let stride = channels * (bits / 8)
        var body = bytes(precision == nil ? tag : 0xfffe) + bytes(channels) + bytes(UInt32(8000))
        body += bytes(UInt32(stride) * 8000) + bytes(stride) + bytes(bits)
        if let precision {
            body += bytes(UInt16(22)) + bytes(precision) + bytes(mask) + bytes(tag)
            body.append(contentsOf: [0, 0, 0, 0, 16, 0, 128, 0, 0, 170, 0, 56, 155, 113])
        } else if tag == 3 {
            body += bytes(UInt16(0))
        }
        return chunk("fmt ", body)
    }

    private func reject(_ input: Data, _ expected: LoomAudioPayloadError = .badFormat, limits: LoomAudioLimits = .untrusted,
                        file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertThrowsError(try LoomAudioPayload.decodeWave(input, limits: limits), file: file, line: line) {
            XCTAssertEqual($0 as? LoomAudioPayloadError, expected, file: file, line: line)
        }
    }

    func testIntegerEndpointsAndSignExtension() throws {
        let vectors: [(UInt16, [UInt8], [Float])] = [
            (8, [0, 128, 255], [-1, 0, Float(127) / 128]),
            (16, [0, 128, 255, 255, 255, 127], [-1, Float(-1) / 32768, Float(32767) / 32768]),
            (24, [0, 0, 128, 255, 255, 255, 255, 255, 127], [-1, Float(-1) / 8388608, Float(8388607) / 8388608]),
            (32, [0, 0, 0, 128, 255, 255, 255, 255, 255, 255, 255, 127], [-1, Float(-1) / 2147483648, 1])
        ]
        for (bits, samples, expected) in vectors {
            let input = wave(format(bits) + chunk("data", Data(samples)))
            XCTAssertEqual(try LoomAudioPayload.decodeWave(input, limits: .untrusted).samples, expected)
        }
    }

    func testSlicedStereoWithAncillaryChunksRoundTripsThroughPCM() throws {
        let junk = chunk("JUNK", Data([1, 2, 3]))
        let body = chunk("data", Data([0, 128, 64, 192, 255, 1]))
        let file = wave(junk + format(8, channels: 2) + junk + body + chunk("LIST", Data()))
        let input = (Data([1, 2, 3]) + file).dropFirst(3)
        let payload = try LoomAudioPayload.decodeWave(input, limits: .plugin)
        XCTAssertEqual(payload.sampleRate, 8000)
        XCTAssertEqual(payload.frames, 3)
        XCTAssertEqual(payload.channels, 2)
        XCTAssertEqual(payload.samples, [-1, -0.5, Float(127) / 128, 0, 0.5, Float(-127) / 128])
        let pcm = try LoomAudioPayload.pcm(payload.encoded(), limits: .plugin)
        var output: [Float] = [2, 2, 2, 2]
        pcm.read(channel: 1, from: 1, count: 2, into: &output, at: 1)
        XCTAssertEqual(output, [2, 0.5, Float(-127) / 128, 2])
        XCTAssertThrowsError(try LoomAudioPayload.decode(input, limits: .plugin))
    }

    func testExtensibleLeftAlignedPCMAndChannelMasks() throws {
        let fmt = format(24, channels: 2, precision: 20, mask: 3)
        let input = wave(fmt + chunk("data", Data([16, 0, 0, 240, 255, 255])))
        XCTAssertEqual(try LoomAudioPayload.decodeWave(input, limits: .plugin).samples, [Float(1) / 524288, Float(-1) / 524288])
        reject(wave(fmt + chunk("data", Data([1, 0, 0, 0, 0, 0]))), .badSamples)
        for bad in [format(24, precision: 0), format(24, precision: 25), format(24, precision: 24, mask: 3),
                    format(24, channels: 2, precision: 24, mask: 12), format(32, tag: 3, precision: 24)] {
            reject(wave(bad + chunk("data", Data(repeating: 0, count: 12))))
        }
        for index in [24, 34, 47] {
            var malformed = fmt
            malformed[index] ^= 1
            reject(wave(malformed + chunk("data", Data(repeating: 0, count: 6))))
        }
    }

    func testEverySampleOfEveryFormatIsReadAndChecked() throws {
        for (tag, bits, precision) in [(1, 8, 6), (1, 16, 12), (1, 24, 20), (1, 32, 24), (3, 32, 32), (3, 64, 64)] as [(UInt16, UInt16, UInt16)] {
            for channels in 1...2 {
                let expected = (0..<(channels * 9)).map { Float($0 - 8) / 32 }, width = Int(bits / 8)
                var body = Data()
                for index in expected.indices {
                    let value = expected[index % channels * 9 + index / channels]
                    if tag == 1 {
                        body += bytes(Int32(value * 2_147_483_648)).suffix(width)
                        if bits == 8 { body[index] ^= 0x80 }
                    } else {
                        body += bits == 32 ? bytes(value.bitPattern) : bytes(Double(value).bitPattern)
                    }
                }
                let fmt = format(bits, channels: UInt16(channels), tag: tag, precision: precision)
                XCTAssertEqual(try LoomAudioPayload.decodeWave(wave(fmt + chunk("data", body)), limits: .plugin).samples, expected)
                for index in expected.indices {
                    var bad = body
                    if tag == 1 { bad[index * width] ^= 1 } else { bad[index * width + width - 1] = 0x7f }
                    reject(wave(fmt + chunk("data", bad)), .badSamples)
                }
            }
        }
    }

    func testFloatHeadroomAndRejectionBeforeNarrowing() throws {
        for fmt in [format(32, tag: 3), format(32, tag: 3, precision: 32, mask: 4)] {
            let body = bytes(Float(-4).bitPattern) + bytes(Float(1.5).bitPattern)
            let input = wave(fmt + chunk("fact", bytes(UInt32(2))) + chunk("data", body))
            XCTAssertEqual(try LoomAudioPayload.decodeWave(input, limits: .plugin).samples, [-4, 1.5])
            for value in [Float.nan, .infinity, -.infinity, Float(4).nextUp, Float(-4).nextDown] {
                reject(wave(fmt + chunk("data", bytes(value.bitPattern))), .badSamples)
            }
        }
        let fmt = format(64, tag: 3)
        let input = wave(fmt + chunk("data", bytes(Double.pi.bitPattern)))
        XCTAssertEqual(try LoomAudioPayload.decodeWave(input, limits: .plugin).samples, [Float(Double.pi)])
        for value in [Double.nan, .infinity, Double(4).nextUp, Double(-4).nextDown] {
            reject(wave(fmt + chunk("data", bytes(value.bitPattern))), .badSamples)
        }
    }

    func testTruncationChunkBoundariesAndAmbiguity() throws {
        let fmt = format(8)
        let body = chunk("data", Data([128]))
        let file = wave(fmt + body)
        for end in file.indices { reject(file.prefix(end), .truncated) }
        reject(file + Data([0]), .trailingBytes)
        reject(Data(repeating: 0, count: 12), .badMagic)
        reject(wave(fmt + body.dropLast()), .truncated)
        reject(wave(fmt + body + Data([0])), .truncated)
        reject(wave(fmt + body + Data("JUNK".utf8) + bytes(UInt32.max)), .truncated)
        for chunks in [fmt, body, body + fmt, fmt + fmt + body, fmt + body + body, fmt + chunk("data", Data()),
                       format(16, channels: 2) + chunk("data", Data([0, 1])), chunk("fmt ", Data()) + body] {
            reject(wave(chunks))
        }
    }

    func testTruncatedExtensionsCannotReadIntoFollowingChunk() {
        let body = chunk("data", Data(repeating: 0, count: 4))
        let fields = format(32, tag: 3, precision: 32).dropFirst(8)
        for count in 0..<fields.count {
            reject(wave(chunk("fmt ", fields.prefix(count)) + body))
        }
        var malformed = format(32, tag: 3)
        malformed[24] = 2
        reject(wave(malformed + body))
    }

    func testInvalidFormatFieldsAndUnsupportedCodecs() {
        let body = chunk("data", Data(repeating: 0, count: 8))
        for index in [8, 10, 12, 16, 20, 22] {
            var fmt = format(16)
            fmt[index] = 0xff
            reject(wave(fmt + body))
        }
        for fmt in [format(16, tag: 3), format(8, tag: 7), format(64), format(12), format(16, channels: 0),
                    format(16, channels: 3), format(16, tag: 0xfffe), format(16, tag: 7, precision: 16)] {
            reject(wave(fmt + body))
        }
    }

    func testExactBudgetsIncludeHeaderAndExpandedSamples() throws {
        let input = wave(format(8, channels: 2) + chunk("data", Data(repeating: 128, count: 16)))
        let exact = LoomAudioLimits(maxFileBytes: input.count, maxSeconds: 0.001, maxPayloadBytes: 80)
        XCTAssertEqual(try LoomAudioPayload.decodeWave(input, limits: exact).byteCount, 80)
        var limits = exact
        limits.maxFileBytes -= 1
        reject(input, .limitExceeded, limits: limits)
        limits = exact
        limits.maxSeconds = 0.00099
        reject(input, .limitExceeded, limits: limits)
        limits = exact
        for budget in [79, 16, Int.min] {
            limits.maxPayloadBytes = budget
            reject(input, .limitExceeded, limits: limits)
        }
        limits = exact
        limits.maxChannels = 1
        reject(input, limits: limits)
        limits = exact
        limits.minSampleRate = 8001
        reject(input, limits: limits)
    }
}
