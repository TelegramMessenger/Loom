import Dispatch
import Foundation
@testable import LoomAudio
import LoomUI

private let sampleRate = 48_000
private let frames = 256
private let clipFrames = 48 * 1024
private let warmup = 4_000
private let iterations = 4_000

private func samples(voice: Int, channels: Int) -> [Float] {
    var samples: [Float] = []
    samples.reserveCapacity(channels * clipFrames)
    for channel in 0..<channels {
        for frame in 0..<clipFrames {
            let phase = (frame * (voice + 3 + channel * 2) + voice * 17 + channel * 53) % 256
            samples.append(Float(abs(phase - 128) - 64) / 1024)
        }
    }
    return samples
}

private func scenario(_ name: String, voices: Int, spatial: Bool, hrtf: Bool) {
    let mixer = LoomAudioMixer(offline: true)
    let graph = mixer.makeGraph()
    graph.attach()
    defer { withExtendedLifetime(mixer) { graph.detach() } }

    let kind: LoomAudioVoiceKind = spatial ? .spatial : .stereo
    let channels = spatial ? 1 : 2
    for voice in 0..<voices {
        let clip = LoomAudioClip(
            name: "voice-\(voice)",
            samples: samples(voice: voice, channels: channels),
            channels: channels,
            sourceRate: sampleRate
        )
        let player = graph.makePlayer(kind)
        player.volume = 0.5
        player.rate = spatial ? 1 + Float(voice % 5) * 0.05 : 1
        player.pan = (Float(voice % 5) - 2) * 0.25
        player.position = SIMD3(
            (Float(voice % 9) - 4) * 0.5,
            (Float(voice % 3) - 1) * 0.25,
            voice % 2 == 0 ? -2 : 2
        )
        player.usesHRTF = hrtf
        player.load(clip, loop: true, from: 0)
        player.play()
    }

    var output = [Float](repeating: 0, count: frames * 2)
    for _ in 0..<warmup {
        mixer.render(into: &output)
    }

    var times: [Double] = []
    times.reserveCapacity(iterations)
    var checksumLeft = 0.0
    var checksumRight = 0.0
    for _ in 0..<iterations {
        let start = DispatchTime.now().uptimeNanoseconds
        mixer.render(into: &output)
        let elapsed = DispatchTime.now().uptimeNanoseconds - start
        times.append(Double(elapsed) / 1000)
        for index in stride(from: 0, to: output.count, by: 2) {
            let left = Double(output[index])
            let right = Double(output[index + 1])
            checksumLeft += left * left
            checksumRight += right * right
        }
    }
    precondition(
        checksumLeft.isFinite && checksumLeft > 0 && checksumRight.isFinite && checksumRight > 0,
        "некорректный выход микшера"
    )
    times.sort()
    let median = (times[iterations / 2 - 1] + times[iterations / 2]) * 0.5
    let p95 = times[(iterations * 95 + 99) / 100 - 1]
    let max = times[iterations - 1]
    let statistics = String(
        format: "median_us=%.3f p95_us=%.3f max_us=%.3f checksum_l=%.9f checksum_r=%.9f",
        locale: Locale(identifier: "en_US_POSIX"),
        median, p95, max, checksumLeft, checksumRight
    )
    print("\(name) voices=\(voices) frames=\(frames) warmup=\(warmup) iterations=\(iterations) \(statistics)")
}

for (name, spatial) in [("stereo", false), ("spatial_pitched", true)] {
    for voices in [4, 16, 32] {
        scenario(name, voices: voices, spatial: spatial, hrtf: false)
    }
}
scenario("spatial_pitched_hrtf", voices: 16, spatial: true, hrtf: true)

#if os(Linux)
let status = try String(contentsOfFile: "/proc/self/status", encoding: .utf8)
if let peak = status.split(separator: "\n").first(where: { $0.hasPrefix("VmHWM:") }) {
    print(peak)
}
#endif
