import Foundation

func text(_ part: Substring.UTF8View) -> String {
    var scalars = String.UnicodeScalarView()
    for digits in part.split(separator: 44) {
        scalars.append(Unicode.Scalar(digits.reduce(UInt32(0)) { $0 << 4 | UInt32($1 < 58 ? $1 - 48 : $1 - 87) })!)
    }
    return String(scalars)
}

if CommandLine.arguments.count > 1 {
    print(Unicode.Scalar(0x1ACF as UInt32)!.properties.age == nil ? "older" : "newer")
} else {
    let input = String(decoding: FileHandle.standardInput.readDataToEndOfFile(), as: UTF8.self)
    var output: [UInt8] = []
    for line in input.utf8.split(separator: 10) {
        let parts = Substring(line).utf8.split(separator: 32, omittingEmptySubsequences: false)
        let a = text(parts[0]), b = text(parts[1])
        for answer in [a == b, a < b, b < a, Set([a]).contains(b)] { output.append(answer ? 49 : 48) }
        output.append(10)
    }
    FileHandle.standardOutput.write(Data(output))
}
