import Foundation
import LoomSpelling

extension LoomFuzz {
    static let spellingCorpus: [(affixes: String, words: String)] = [
        ("SET UTF-8\nTRY esianrt\nREP 2\nREP f ph\nREP ^alot$ a_lot\nMAP 1\nMAP a(aa)\nICONV 1\nICONV ’ '\nPFX U Y 1\nPFX U 0 un .\nSFX S Y 3\nSFX S y ies [^aeiou]y\nSFX S 0 es [sxzh]\nSFX S 0 s [^sxzhy]\n",
         "6\nworld/S\nparty/S\ntie/US\nNASA\na lot\nbox/S ph:boks\n"),
        ("SET UTF-8\nCOMPOUNDMIN 1\nCOMPOUNDBEGIN b\nCOMPOUNDMIDDLE m\nCOMPOUNDEND e\nCOMPOUNDPERMITFLAG p\nONLYINCOMPOUND o\nCHECKCOMPOUNDDUP\nCHECKCOMPOUNDREP\nCHECKCOMPOUNDTRIPLE\nSIMPLIFIEDTRIPLE\nCHECKCOMPOUNDPATTERN 1\nCHECKCOMPOUNDPATTERN a/b b\nREP 1\nREP a aa\nSFX S Y 1\nSFX S 0 s/pbmo .\n",
         "4\nArbeit/S\ntag/be\nzimmer/bme\na/bme\n"),
        ("SET UTF-8\nFLAG num\nAF 2\nAF 1,2\nAF 3\nFULLSTRIP\nCIRCUMFIX 9\nNEEDAFFIX 8\nPFX 1 Y 1\nPFX 1 0 ge/9 .\nSFX 2 Y 1\nSFX 2 0 t/9,3 .\nSFX 3 Y 1\nSFX 3 ab 0/3 ab\nCOMPOUNDRULE 1\nCOMPOUNDRULE (1)*(2)?(3)\nBREAK 1\nBREAK -\n",
         "3\nlach/1\nab/2\nabab/1\n"),
    ]

    static func damaged(_ text: String, _ rng: inout LoomFuzzRng) -> [UInt8] {
        var lines = text.split(separator: "\n").map(String.init)
        if rng.chance(40) { lines.insert(rng.pick(lines), at: rng.below(lines.count + 1)) }
        if rng.chance(20) { lines.remove(at: rng.below(lines.count)) }
        var bytes = Array(lines.joined(separator: "\n").utf8)
        for _ in 0 ..< rng.below(6) where !bytes.isEmpty {
            let at = rng.below(bytes.count)
            switch rng.below(4) {
            case 0: bytes[at] = UInt8(rng.below(256))
            case 1: bytes.remove(at: at)
            case 2: bytes.insert(rng.pick(Array("0/*?()[]^$.\n #1AS".utf8)), at: at)
            default: bytes.removeSubrange(at ..< min(bytes.count, at + rng.below(12)))
            }
        }
        return bytes
    }

    static func spellingInput(_ rng: inout LoomFuzzRng) -> Data {
        let sample = rng.pick(spellingCorpus)
        return Data(damaged(sample.affixes, &rng).filter { $0 != 0 }) + [0] + Data(damaged(sample.words, &rng))
    }

    static func executeSpelling(_ data: Data, _ rng: inout LoomFuzzRng) {
        let bytes = [UInt8](data), middle = bytes.firstIndex(of: 0) ?? bytes.count
        guard let dictionary = LoomSpellingDictionary(affixes: Array(bytes[..<middle]), words: Array(bytes[min(middle + 1, bytes.count)...])) else { return }
        let letters = Array("abegilrstwxyzAZ-'.ß’")
        for _ in 0 ..< 4 {
            let word = String((0 ..< rng.below(rng.chance(10) ? 120 : 14)).map { _ in rng.pick(letters) })
            _ = dictionary.accepts(word)
            if rng.chance(25) { precondition(dictionary.suggestions(for: word, limit: 3).count <= 3) }
        }
    }
}
