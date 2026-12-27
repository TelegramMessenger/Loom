use super::*;
use crate::{
    binary::StateSlot,
    document::{Instruction::*, Program},
    host::Hosts,
    model::{Node, NodeId, NodeTable, Property, PropertyValue, StringId, TableRange},
    session::{Event, Input, Session},
};

fn page() -> Document<'static> {
    let range = |start, count| TableRange { start, count };
    let mut instructions = vec![
        Apply(ExprId(1), 0),
        Push(Value::Int(0)),
        Binary(0),
        Apply(ExprId(2), 0),
        Push(Value::Int(0)),
        Binary(0),
        Slot(SlotId(0)),
    ];
    instructions.extend((0..128).map(|_| Unary(1)));
    Document {
        title: StringId(0),
        constants: crate::binary::Constants::from_strings(vec!["n"]),
        slots: vec![StateSlot {
            name: StringId(0),
            initial: Value::Int(7),
        }],
        functions: vec![],
        program: Program {
            instructions,
            expressions: vec![range(0, 3), range(3, 3), range(6, 129)],
            ..Default::default()
        },
        tree: NodeTable {
            nodes: vec![Node {
                kind: 1,
                locals: 0,
                properties: range(0, 2),
                children: range(0, 0),
            }],
            children: vec![],
            properties: [200, 201]
                .map(|key| Property {
                    key,
                    value: PropertyValue::Expression(ExprId(0)),
                })
                .to_vec(),
        },
        root: NodeId(0),
        handlers: vec![],
        sources: vec![],
        meta: None,
    }
}

#[test]
fn both_properties_follow_the_slot_read_by_a_nested_call() {
    let mut session = Session::open(page(), Trust::App).unwrap();
    for n in [8, 9] {
        session
            .step(&[Event::Set(SlotId(0), Input::Int(n))])
            .unwrap();
        assert_eq!(
            session
                .properties()
                .iter()
                .map(|p| p.value)
                .collect::<Vec<_>>(),
            [Value::Int(n); 2]
        );
    }
}

#[test]
fn repeated_calls_still_spend_the_work_and_arena_space_of_the_first_call() {
    let mut doc = page();
    doc.program.instructions.push(List(1));
    doc.program.expressions[2].count += 1;
    let mut budget = Budget::for_trust(Trust::App);
    let hosts = Hosts::resolve(&doc, &[]).unwrap();
    let mut m = Machine {
        document: &doc,
        arena: &mut Arena::default(),
        trust: Trust::App,
        hosts: &hosts,
        slots: &[Value::Int(7)],
        budget: &mut budget,
        reads: &mut vec![],
        stack: &mut vec![],
    };
    let mark = m.arena.mark();
    m.budget.expression = 260;
    let first = m.apply(ExprId(2), None, 0, 1).unwrap();
    assert_eq!(m.budget.expression, 130);
    assert_eq!(m.apply(ExprId(2), None, 0, 1).unwrap(), first);
    assert_eq!(m.budget.expression, 0);
    m.budget.expression = 129;
    assert_eq!(
        m.apply(ExprId(2), None, 0, 1),
        Err(Error::Limit("instruction limit"))
    );
    assert_eq!(m.arena.used_bytes(), 2 * size_of::<Value>());
    m.arena.rewind(mark);
    m.arena.list(&[Value::Int(11)]).unwrap();
    m.budget.expression = 130;
    let Value::List(items) = m.apply(ExprId(2), None, 0, 1).unwrap() else {
        panic!()
    };
    assert_eq!(m.values().list(items).unwrap(), [Value::Int(7)]);
    m.arena
        .charge(m.arena.limit() - m.arena.used_bytes() - size_of::<Value>() + 1)
        .unwrap();
    m.budget.expression = 130;
    assert_eq!(
        m.apply(ExprId(2), None, 0, 1),
        Err(Error::Limit("value arena"))
    );
}

#[test]
fn a_shallower_result_cannot_bypass_the_call_limit() {
    let doc = page();
    let hosts = Hosts::resolve(&doc, &[]).unwrap();
    let mut m = Machine {
        document: &doc,
        arena: &mut Arena::default(),
        trust: Trust::App,
        hosts: &hosts,
        slots: &[Value::Int(7)],
        budget: &mut Budget::for_trust(Trust::App),
        reads: &mut vec![],
        stack: &mut vec![],
    };
    m.budget.expression = 1000;
    assert_eq!(m.apply(ExprId(1), None, 0, CALL_DEPTH - 1), Ok(Value::Int(7)));
    m.reads.clear();
    assert_ne!(m.apply(ExprId(1), None, 0, CALL_DEPTH).unwrap(), Value::Int(7));
    assert!(m.reads.is_empty());
}

#[test]
fn a_translation_from_the_host_runs_for_each_property() {
    use crate::environment::{Answer, Environment, FactHost, Query};
    use std::sync::atomic::{AtomicUsize, Ordering};
    struct Host(AtomicUsize);
    impl FactHost for Host {
        fn resolve(&self, _: Values<'_>, _: &[Query<'_>]) -> Result<Vec<Answer<'_>>> {
            self.0.fetch_add(1, Ordering::Relaxed);
            Ok(vec![Answer::Value(Input::Text("7"))])
        }
    }

    let mut doc = page();
    doc.program.instructions[6] = Push(Value::String(StringId(0)));
    doc.program.instructions.insert(7, Call(13, 1));
    doc.program.expressions[2].count += 1;
    let host = Host(AtomicUsize::new(0));
    let env = Environment::default().with_fact_host(&[13], &host);
    Session::open_with_environment(doc, Trust::App, &[], &[], env).unwrap();
    assert_eq!(host.0.load(Ordering::Relaxed), 2);
}
