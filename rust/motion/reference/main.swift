import Foundation

nonisolated(unsafe) var current = 0

func watch() {
    Thread.detachNewThread {
        var seen = -1
        while true {
            Thread.sleep(forTimeInterval: 1)
            if current == seen {
                FileHandle.standardError.write(Data("\(seen)\n".utf8))
                exit(3)
            }
            seen = current
        }
    }
}

let parts: [(String, (inout Random, inout Record) -> Void)] = [
    ("swipe", swipe), ("momentum", momentum), ("band", band), ("gesture", gesture), ("glide", glide),
    ("keyframes", keyframes), ("radial", radial), ("linear", linear), ("press", press), ("fire", fire),
]
let arguments = CommandLine.arguments
if arguments[1] == "measure" {
    measure(arguments[2], Int(arguments[3])!)
} else {
    let run = parts.first { $0.0 == arguments[1] }!.1
    let first = Int(arguments[2])!, count = Int(arguments[3])!, isLoud = arguments.count > 4
    watch()
    for number in first ..< first + count {
        current = number
        var random = Random(UInt64(number)), record = Record(isLoud: isLoud)
        run(&random, &record)
        print(number, random.level, record.frames, record.values, record.rests, record.restless, record.endless, record.shortened, String(record.hash, radix: 16))
    }
}
