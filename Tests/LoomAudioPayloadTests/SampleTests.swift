import Foundation
@testable import LoomAudioPayload
import XCTest

final class SampleTests: XCTestCase {
    private func encoded(_ samples: [Float], channels: Int = 1) -> Data {
        let payload = LoomAudioPayload(sampleRate: 48000, channels: channels, frames: samples.count / channels, samples: samples)
        return (Data([1, 2, 3]) + payload.encoded()).dropFirst(3)
    }

    func testOneBadSampleAnywhereRejectsAClip() {
        for count in [1, 2, 3, 4, 5, 8, 15, 16, 17, 40] {
            for place in 0..<count {
                var samples = (0..<count).map { (index: Int) -> Float in Float(index - 20) / 10 }
                for edge in [4, -4, -0.0, Float.leastNonzeroMagnitude] {
                    samples[place] = edge
                    XCTAssertNoThrow(try LoomAudioPayload.pcm(encoded(samples), limits: .standard), "\(edge) at \(place) of \(count)")
                }
                for bad in [Float.nan, .infinity, -.infinity, Float(4).nextUp, -Float(4).nextUp] {
                    samples[place] = bad
                    XCTAssertThrowsError(try LoomAudioPayload.pcm(encoded(samples), limits: .standard), "\(bad) at \(place) of \(count)") {
                        XCTAssertEqual($0 as? LoomAudioPayloadError, .badSamples)
                    }
                }
            }
        }
    }

    func testAnyPartOfAChannelIsReadAndLimited() {
        func signal(_ odd: [Float]) -> [Float] {
            (0..<80).map { (index: Int) -> Float in index.isMultiple(of: 3) ? odd[index / 3 % 8] : Float(index) / 50 }
        }
        let samples = signal([.nan, .infinity, -.infinity, 9, -9, 4, -4, -0.0])
        let expected = signal([0, 0, 0, 4, -4, 4, -4, -0.0])
        let clip = LoomAudioPCM(data: encoded(samples, channels: 2), sampleRate: 48000, channels: 2, frames: 40, sampleStart: LoomAudioPayload.headerSize)
        for channel in 0..<2 {
            for frame in 0..<40 {
                for count in 1...(40 - frame) {
                    let offset = count % 4, first = channel * 40 + frame
                    var output = [Float](repeating: 7, count: offset + count + frame % 3)
                    var wanted = output
                    wanted.replaceSubrange(offset..<(offset + count), with: expected[first..<(first + count)])
                    clip.read(channel: channel, from: frame, count: count, into: &output, at: offset)
                    XCTAssertEqual(output.map(\.bitPattern), wanted.map(\.bitPattern), "\(count) frames from \(frame) of channel \(channel)")
                }
            }
        }
    }
}
