import Foundation
@testable import LoomAudio
import LoomAudioPayload

func writePCM(_ output: [Float]) {
    var bytes = Data(capacity: output.count * 4)
    for sample in output {
        for shift in stride(from: 0, to: 32, by: 8) {
            bytes.append(UInt8(truncatingIfNeeded: sample.bitPattern >> shift))
        }
    }
    FileHandle.standardOutput.write(bytes)
}

func compare(rate: Int, length: Int, channels: Int, looping: Bool) {
    let mixer = LoomAudioMixer(offline: true)
    let graph = mixer.makeGraph()
    graph.attach()
    defer { withExtendedLifetime(mixer) { graph.detach() } }
    var samples = [Float]()
    var seed = UInt32(rate + length + channels)
    for _ in 0..<(length * channels) {
        seed = seed &* 1664525 &+ 1013904223
        samples.append(Float(Int(seed >> 16) - 32768) / 32768)
    }
    let clip = LoomAudioClip(name: "pcm", samples: samples, channels: channels, sourceRate: rate)
    let player = graph.makePlayer(.spatial)
    let stereo = graph.makePlayer(.stereo)
    let music = graph.makePlayer(.music)
    func render(_ frames: Int) {
        var output = [Float](repeating: .nan, count: frames * 2)
        mixer.render(into: &output)
        writePCM(output)
    }
    player.position = SIMD3(-2, 1, -3)
    player.load(clip, loop: looping, from: 0)
    player.play()
    render(0)
    player.pause()
    render(0)
    player.play()
    render(0)
    render(1)
    render(257)
    player.usesHRTF = true
    player.rate = 1.25
    player.position = SIMD3(2, -1, 3)
    render(513)
    player.rate = 0.75
    render(71)
    player.pause()
    render(37)
    player.play()
    render(511)
    player.usesHRTF = false
    player.position = SIMD3(1, 0, 0)
    render(400)
    stereo.pan = -0.75
    for other in [stereo, music] {
        other.load(clip, loop: true, from: 0)
        other.play()
    }
    graph.setVolumes(master: 0.75, effects: 0.5, music: 1)
    render(997)
    stereo.pan = 0.5
    stereo.volume = 0.25
    player.stop()
    render(17)
    player.load(clip, loop: true, from: 0.5 / Double(rate))
    player.play()
    render(253)
    for source in [player, stereo, music] { source.stop() }
    render(519)
}

for rate in [8000, 22050, 44100, 48000, 96000, 768000] {
    for length in [1, 5, 441, 8191] {
        for channels in 1...2 {
            for looping in [false, true] {
                compare(rate: rate, length: length, channels: channels, looping: looping)
            }
        }
    }
}

func pauseAtLoopBoundary() throws {
    let mixer = LoomAudioMixer(offline: true)
    let graph = mixer.makeGraph()
    graph.attach()
    defer { withExtendedLifetime(mixer) { graph.detach() } }
    let player = graph.makePlayer(.spatial)
    let payload = LoomAudioPayload(sampleRate: 48000, channels: 1, frames: 1, samples: [-49.0 / 256.0])
    let clip = try LoomAudioClip(name: "loop-boundary", data: payload.encoded(), limits: .standard)
    player.load(clip, loop: true, from: 0)
    player.play()
    var before = [Float](repeating: 0, count: 1952 * 2)
    mixer.render(into: &before)
    player.pause()
    player.rate = 0.75
    player.play()
    var resumed = [Float](repeating: 0, count: 7 * 2)
    mixer.render(into: &resumed)
    writePCM(resumed)
}

try pauseAtLoopBoundary()
