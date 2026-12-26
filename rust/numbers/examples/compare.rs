use loom_numbers::Number::{self, Bool, Double, Int, Null};
use loom_numbers::{BinaryOp, abs, atan2, binary, ceil, cos, floor, negated, pow, round, sin, sqrt, tan};

const FUNCTIONS: [fn(Number) -> Number; 7] = [abs, round, floor, ceil, sin, cos, tan];

fn read(bytes: &[u8]) -> Number {
    let bits = u64::from_le_bytes(bytes[1..].try_into().unwrap());
    match bytes[0] {
        0 => Null,
        1 => Bool(bits != 0),
        2 => Int(bits as i64),
        _ => Double(f64::from_bits(bits)),
    }
}

fn write(number: Number, output: &mut Vec<u8>) {
    let (kind, bits) = match number {
        Null => (0, 0),
        Bool(b) => (1, u64::from(b)),
        Int(i) => (2, i as u64),
        Double(d) => (3, if d.is_nan() { f64::NAN.to_bits() } else { d.to_bits() }),
    };
    output.push(kind);
    output.extend(bits.to_le_bytes());
}

fn main() {
    let paths: Vec<_> = std::env::args().skip(1).collect();
    let mut output = Vec::new();
    for case in std::fs::read(&paths[0]).unwrap().chunks_exact(19) {
        let (a, b) = (read(&case[1..10]), read(&case[10..]));
        let answer = match usize::from(case[0]) {
            op @ 0..14 => binary(BinaryOp::ALL[op], a, b),
            14 => negated(a),
            op @ 15..22 => FUNCTIONS[op - 15](a),
            22 => atan2(a, b),
            23 => pow(a, b),
            _ => sqrt(a),
        };
        write(answer, &mut output);
    }
    std::fs::write(&paths[1], output).unwrap();
}
