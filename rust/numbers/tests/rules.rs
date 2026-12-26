use loom_numbers::BinaryOp::*;
use loom_numbers::Number::{self, Bool, Double, Int, Null};
use loom_numbers::{abs, atan2, binary, ceil, floor, negated, pow, round, sqrt};

const TOP: Number = Double(9223372036854775808.0);
const PAST: Number = Int((1 << 53) + 1);
const EVEN: Number = Double(9007199254740992.0);
const NAN: Number = Double(f64::NAN);

fn same(actual: Number, expected: Number) -> bool {
    format!("{actual:?}") == format!("{expected:?}")
}

#[test]
fn operators_follow_swift_at_the_edges() {
    for (a, op, b, expected) in [
        (Int(i64::MAX), Add, Int(1), TOP),
        (Int(i64::MIN), Sub, Int(1), Double(-9223372036854775808.0)),
        (Int(i64::MIN), Mul, Int(-1), TOP),
        (Int(i64::MIN), Div, Int(-1), TOP),
        (Int(i64::MIN), Mod, Int(-1), Null),
        (Int(6), Div, Int(3), Int(2)),
        (Int(7), Div, Int(2), Double(3.5)),
        (Int(1), Div, Int(0), Null),
        (Double(1.0), Div, Double(0.0), Null),
        (Int(-7), Mod, Int(3), Int(-1)),
        (Int(7), Mod, Int(0), Null),
        (Double(7.5), Mod, Int(2), Double(1.5)),
        (Int(7), Mod, Double(0.0), Null),
        (Bool(true), Add, Int(1), Double(2.0)),
        (Null, Add, Int(1), Null),
        (Bool(true), Eq, Int(1), Bool(false)),
        (Null, Le, Null, Bool(false)),
        (Null, Eq, Null, Bool(true)),
        (Bool(true), Gt, Int(0), Bool(true)),
        (NAN, Le, Int(1), Bool(true)),
        (Int(1), Ge, NAN, Bool(true)),
        (NAN, Lt, Int(1), Bool(false)),
        (NAN, Eq, NAN, Bool(false)),
        (PAST, Eq, EVEN, Bool(false)),
        (PAST, Gt, EVEN, Bool(true)),
        (EVEN, Lt, PAST, Bool(true)),
        (Int(i64::MAX), Lt, TOP, Bool(true)),
        (Int(3), Eq, Double(3.0), Bool(true)),
        (Double(0.0), Eq, Double(-0.0), Bool(true)),
        (NAN, And, Int(5), Int(5)),
        (Int(0), And, Int(5), Int(0)),
        (Int(0), Or, Int(5), Int(5)),
        (Null, Coalesce, Int(0), Int(0)),
        (Bool(false), Coalesce, Int(5), Bool(false)),
    ] {
        assert!(same(binary(op, a, b), expected), "{a:?} {op:?} {b:?} = {:?}", binary(op, a, b));
    }
}

#[test]
fn functions_follow_swift_at_the_edges() {
    for (at, (actual, expected)) in [
        (abs(Int(i64::MIN)), TOP),
        (abs(Bool(true)), Double(1.0)),
        (floor(Int(i64::MAX)), Int(i64::MAX)),
        (round(Double(-1.5)), Int(-2)),
        (ceil(Double(-1.5)), Int(-1)),
        (round(Double(1e300)), Double(1e300)),
        (floor(NAN), NAN),
        (ceil(Null), Null),
        (sqrt(Int(-1)), Null),
        (sqrt(Double(-0.0)), Double(-0.0)),
        (atan2(Int(1), Null), Null),
        (pow(Int(10), Int(18)), Int(1_000_000_000_000_000_000)),
        (pow(Int(3), Int(39)), Int(4_052_555_153_018_976_267)),
        (pow(Int(-2), Int(63)), Int(i64::MIN)),
        (pow(Int(2), Int(63)), TOP),
        (pow(Int(0), Int(0)), Int(1)),
        (pow(Int(1), Int(i64::MAX)), Int(1)),
        (pow(Int(-1), Int(i64::MAX)), Int(-1)),
        (pow(Int(0), Int(i64::MAX)), Int(0)),
        (pow(Int(2), Int(-1)), Double(0.5)),
        (pow(Int(0), Int(-1)), Null),
        (negated(Int(i64::MIN)), TOP),
        (negated(Int(3)), Int(-3)),
        (negated(Null), Double(-0.0)),
        (negated(Bool(true)), Double(-1.0)),
    ]
    .into_iter()
    .enumerate()
    {
        assert!(same(actual, expected), "row {at}: {actual:?} instead of {expected:?}");
    }
}
