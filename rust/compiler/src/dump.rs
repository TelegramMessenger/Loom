use crate::{ActionOp, AwaitSite, Document, Instr, Prop, PropValue, TimerTarget, Value};
use std::fmt::{Debug, Write};

fn case_name(value: impl Debug) -> String {
    let text = format!("{value:?}");
    let mut chars = text.chars();
    match chars.next() {
        Some(first) => first.to_lowercase().chain(chars).collect(),
        None => text,
    }
}

fn quoted(s: &str) -> String {
    let mut out = String::from("\"");
    for (index, c) in s.char_indices() {
        match c {
            '\0' => out.push_str("\\0"),
            '\t' => out.push_str("\\t"),
            '\n' => out.push_str("\\n"),
            '\r' => out.push_str("\\r"),
            '"' | '\\' | '\'' => {
                out.push('\\');
                out.push(c);
            }
            c if s[..index].chars().next_back().is_none_or(char::is_control) && crate::text::extends(c) => {
                let code = c as u32;
                if code <= 0xffff {
                    let _ = write!(out, "\\u{{{code:04X}}}");
                } else {
                    let _ = write!(out, "\\u{{{code:08X}}}");
                }
            }
            c if c.is_control() => {
                let _ = write!(out, "\\u{{{:02X}}}", c as u32);
            }
            c => out.push(c),
        }
    }
    out.push('"');
    out
}

#[test]
fn a_mark_after_a_control_is_escaped() {
    assert_eq!(quoted("\r\u{301}"), "\"\\r\\u{0301}\"");
}

fn array(items: impl Iterator<Item = String>) -> String {
    format!("[{}]", items.collect::<Vec<_>>().join(", "))
}

pub(crate) fn value_description(v: &Value) -> String {
    match v {
        Value::Null => "null".into(),
        Value::Bool(b) => format!("bool({b})"),
        Value::Int(i) => format!("int({i})"),
        Value::Double(d) => format!("double({})", crate::number::description(*d)),
        Value::String(s) => format!("string({})", quoted(s)),
        Value::List(items) => format!("list({})", array(items.iter().map(value))),
        Value::Record(r) => format!(
            "record(LoomCore.LoomRecord(shape: LoomCore.LoomShape, values: {}))",
            array(r.iter().map(|(_, v)| value(v)))
        ),
        Value::LongList(_) => "longList(LoomCore.LoomLongList)".into(),
    }
}

fn value(v: &Value) -> String {
    format!("LoomCore.Value.{}", value_description(v))
}

fn instr(i: &Instr) -> String {
    let body = match i {
        Instr::Push(v) => format!("push({})", value(v)),
        Instr::Slot(n) => format!("slot({n})"),
        Instr::Local(n) => format!("local({n})"),
        Instr::Field(s) => format!("field({})", quoted(s)),
        Instr::Index => "index".into(),
        Instr::Unary(op) => format!("unary(LoomCore.UnaryOp.{})", case_name(op)),
        Instr::Binary(op) => format!("binary(LoomCore.BinaryOp.{})", case_name(op)),
        Instr::ShortCircuit(op, n) => format!("shortCircuit(LoomCore.BinaryOp.{}, {n})", case_name(op)),
        Instr::Jump(n) => format!("jump({n})"),
        Instr::JumpIfFalse(n) => format!("jumpIfFalse({n})"),
        Instr::Call(b, n) => format!("call(LoomCore.Builtin.{}, {n})", case_name(b)),
        Instr::Concat(n) => format!("concat({n})"),
        Instr::MakeList(n) => format!("makeList({n})"),
        Instr::MakeRecord(_) => "makeRecord(LoomCore.LoomRecordLiteral)".into(),
        Instr::Host(a, b) => format!("host({a}, {b})"),
        Instr::Apply(a, b) => format!("apply({a}, {b})"),
        Instr::Each(op, a, b) => format!("each(LoomCore.EachOp.{}, {a}, {b})", case_name(op)),
        Instr::Frame(n) => format!("frame({n})"),
        Instr::Store(n) => format!("store({n})"),
        Instr::LocalField(n, s) => format!("localField({n}, {})", quoted(s)),
        Instr::LocalIndex(a, b) => format!("localIndex({a}, {b})"),
        Instr::Lifted(a, b) => format!("lifted({a}, {b})"),
    };
    format!("LoomCore.Instr.{body}")
}

fn target(t: &TimerTarget) -> String {
    match t {
        TimerTarget::Discard => "discard".into(),
        TimerTarget::Bind => "bind".into(),
        TimerTarget::Local(n) => format!("local({n})"),
        TimerTarget::State(n) => format!("state({n})"),
    }
}

fn site_args(site: &AwaitSite) -> String {
    format!(
        "timeout: {}, resultLocal: {}, resume: {}, catchLocal: {}, onError: {}",
        site.timeout, site.result_local, site.resume, site.catch_local, site.on_error
    )
}

fn ops(list: &[ActionOp]) -> String {
    array(list.iter().map(op))
}

fn op(o: &ActionOp) -> String {
    let body = match o {
        ActionOp::Set { slot, expr } => format!("set(slot: {slot}, expr: {expr})"),
        ActionOp::Append { slot, expr } => format!("append(slot: {slot}, expr: {expr})"),
        ActionOp::Remove { slot, index } => format!("remove(slot: {slot}, index: {index})"),
        ActionOp::Toggle { slot } => format!("toggle(slot: {slot})"),
        ActionOp::Emit { name, args } => format!("emit(name: {}, args: {args:?})", quoted(name)),
        ActionOp::SetField { slot, index, field, expr } => {
            format!("setField(slot: {slot}, index: {index}, field: {}, expr: {expr})", quoted(field))
        }
        ActionOp::Animate { duration, ops: inner, .. } => format!("animate(duration: {duration}, ops: {})", ops(inner)),
        ActionOp::Timer { kind, key, delay, target: t, ops: inner } => {
            let key = key.map_or("nil".into(), |k| format!("Optional({k})"));
            format!(
                "timer(kind: LoomCore.LoomTimerKind.{}, key: {key}, delay: {delay}, target: LoomCore.LoomTimerTarget.{}, ops: {})",
                case_name(kind),
                target(t),
                ops(inner)
            )
        }
        ActionOp::CancelTimer { expr } => format!("cancelTimer(expr: {expr})"),
        ActionOp::IfElse { cond, then, otherwise } => {
            format!("ifElse(cond: {cond}, then: {}, otherwise: {})", ops(then), ops(otherwise))
        }
        ActionOp::Host { function, args } => format!("host(function: {function}, args: {args:?})"),
        ActionOp::Bind { expr } => format!("bind(expr: {expr})"),
        ActionOp::SetLocal { index, expr } => format!("setLocal(index: {index}, expr: {expr})"),
        ActionOp::SetIndex { slot, index, expr } => format!("setIndex(slot: {slot}, index: {index}, expr: {expr})"),
        ActionOp::AwaitHost { function, args, site } => {
            format!("awaitHost(function: {function}, args: {args:?}, {})", site_args(site))
        }
        ActionOp::AwaitGroup { race, branches, site } => {
            let branches = array(
                branches
                    .iter()
                    .map(|b| format!("LoomCore.LoomAwaitBranch(function: {}, args: {:?})", b.function, b.args)),
            );
            format!("awaitGroup(race: {race}, branches: {branches}, {})", site_args(site))
        }
        ActionOp::Jump { action } => format!("jump(action: {action})"),
    };
    format!("LoomCore.ActionOp.{body}")
}

fn prop(p: &Prop) -> String {
    let key = case_name(p.key);
    let entry = match &p.value {
        PropValue::Constant(v) => format!("{key}=constant({})", value(v)),
        PropValue::Expr(n) => format!("{key}=expr({n})"),
        PropValue::Binding(n) => format!("{key}=binding({n})"),
        PropValue::Action(n) => format!("{key}=action({n})"),
    };
    quoted(&entry)
}

pub fn dump(d: &Document) -> String {
    let mut out = format!("title: {}\n", d.title);
    for (i, s) in d.state.iter().enumerate() {
        let _ = writeln!(out, "state[{i}] {} = {}", s.name, s.initial.text());
    }
    for (i, e) in d.exprs.iter().enumerate() {
        let _ = writeln!(out, "expr[{i}] deps={:?} {}", e.deps(), array(e.code.iter().map(instr)));
    }
    for (i, a) in d.actions.iter().enumerate() {
        let _ = writeln!(out, "action[{i}] {}", ops(&a.ops));
    }
    for (i, n) in d.nodes.iter().enumerate() {
        let _ = writeln!(
            out,
            "node[{i}] {} children={:?} props={}",
            case_name(n.kind),
            n.children,
            array(n.props.iter().map(prop))
        );
    }
    out
}
