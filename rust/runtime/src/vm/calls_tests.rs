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
    let first = m.apply(ExprId(2), 0, 1).unwrap();
    assert_eq!(m.budget.expression, 130);
    assert_eq!(m.apply(ExprId(2), 0, 1).unwrap(), first);
    assert_eq!(m.budget.expression, 0);
    m.budget.expression = 129;
    assert_eq!(
        m.apply(ExprId(2), 0, 1),
        Err(Error::Limit("instruction limit"))
    );
    assert_eq!(m.arena.used_bytes(), 2 * size_of::<Value>());
    m.arena.rewind(mark);
    m.arena.list(&[Value::Int(11)]).unwrap();
    m.budget.expression = 130;
    let Value::List(items) = m.apply(ExprId(2), 0, 1).unwrap() else {
        panic!()
    };
    assert_eq!(m.values().list(items).unwrap(), [Value::Int(7)]);
    m.arena
        .charge(m.arena.limit() - m.arena.used_bytes() - size_of::<Value>() + 1)
        .unwrap();
    m.budget.expression = 130;
    assert_eq!(
        m.apply(ExprId(2), 0, 1),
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
    assert_eq!(m.apply(ExprId(1), 0, CALL_DEPTH - 1), Ok(Value::Int(7)));
    m.reads.clear();
    assert_ne!(m.apply(ExprId(1), 0, CALL_DEPTH).unwrap(), Value::Int(7));
    assert!(m.reads.is_empty());
    assert_eq!(m.apply(ExprId(1), 0, 1), Ok(Value::Int(7)));
    assert_eq!(m.apply(ExprId(1), 0, CALL_DEPTH - 1), Ok(Value::Int(7)));
    assert_ne!(m.apply(ExprId(1), 0, CALL_DEPTH).unwrap(), Value::Int(7));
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

#[test]
fn multi_argument_and_record_calls_cache_and_distinguish_arguments() {
    let range = |start, count| TableRange { start, count };
    let mut instructions = vec![Local(0), Local(1), Binary(0)];
    for _ in 0..20 {
        instructions.push(Push(Value::Int(0)));
        instructions.push(Binary(0));
    }
    instructions.push(Record(range(0, 1)));
    let doc = Document {
        title: StringId(0),
        constants: crate::binary::Constants::from_strings(vec!["sum"]),
        slots: vec![],
        functions: vec![],
        program: Program {
            instructions,
            expressions: vec![range(0, 44)],
            literal_keys: vec![StringId(0)],
            ..Default::default()
        },
        tree: NodeTable::default(),
        root: NodeId(0),
        handlers: vec![],
        sources: vec![],
        meta: None,
    };
    let hosts = Hosts::resolve(&doc, &[]).unwrap();
    let mut budget = Budget::for_trust(Trust::App);
    let mut arena = Arena::default();
    let mut reads = Vec::new();
    let mut stack = Vec::new();
    let mut m = Machine {
        document: &doc,
        arena: &mut arena,
        trust: Trust::App,
        hosts: &hosts,
        slots: &[],
        budget: &mut budget,
        reads: &mut reads,
        stack: &mut stack,
    };
    let mut call = |a: f64, b: f64, depth: usize| {
        m.budget.expression = 1000;
        m.stack.clear();
        m.stack.push(Value::Double(a));
        m.stack.push(Value::Double(b));
        m.apply(ExprId(0), 0, depth).unwrap()
    };
    let first = call(1.5, 2.5, 1);
    let second = call(1.5, 2.5, 4);
    assert_eq!(first, second);
    let third = call(2.0, 2.5, 4);
    assert_ne!(first, third);
    let Value::Record(id) = third else { panic!() };
    assert_eq!(
        m.values().lookup(Value::Record(id), "sum").unwrap(),
        Value::Double(4.5)
    );
}

fn costly(mut end: Vec<Instruction>) -> Document<'static> {
    let mut doc = page();
    doc.program.instructions.append(&mut end);
    let start = doc.program.expressions[2].start;
    let count = doc.program.instructions.len() as u32 - start;
    doc.program.expressions[2].count = count;
    doc.program.expressions.push(TableRange { start, count: 1 });
    doc
}

fn run<T>(doc: &Document<'_>, hosts: &Hosts<'_>, work: impl FnOnce(&mut Machine<'_, '_>) -> T) -> T {
    let mut budget = Budget::for_trust(Trust::App);
    budget.expression = 1 << 20;
    work(&mut Machine {
        document: doc,
        arena: &mut Arena::default(),
        trust: Trust::App,
        hosts,
        slots: &[Value::Int(7)],
        budget: &mut budget,
        reads: &mut vec![],
        stack: &mut vec![],
    })
}

fn list(m: &Machine<'_, '_>, value: Value) -> Vec<Value> {
    let Value::List(range) = value else { panic!() };
    m.values().list(range).unwrap().to_vec()
}

#[test]
fn a_result_outlives_the_properties_of_one_build() {
    let doc = costly(vec![List(1)]);
    run(&doc, &Hosts::resolve(&doc, &[]).unwrap(), |m| {
        let mark = m.arena.mark();
        m.arena.begin_build();
        let first = m.apply(ExprId(2), 0, 1).unwrap();
        for n in 11..14 {
            m.arena.rewind(mark);
            assert_eq!(m.arena.used_bytes(), 0);
            let other = m.arena.list(&[Value::Int(n)]).unwrap();
            assert_eq!(m.apply(ExprId(2), 0, 1).unwrap(), first);
            assert_eq!(list(m, first), [Value::Int(7)]);
            assert_eq!(list(m, other), [Value::Int(n)]);
        }
        m.arena.rewind(mark);
        m.arena.end_build();
        assert_eq!(m.arena.used_bytes(), size_of::<Value>());
        assert_ne!(m.apply(ExprId(2), 0, 1).unwrap(), first);
        m.arena.rewind(mark);
        assert_eq!(m.arena.used_bytes(), 0);
    });
}

#[test]
fn a_build_that_already_keeps_a_lot_keeps_no_more() {
    let doc = costly(vec![List(1)]);
    run(&doc, &Hosts::resolve(&doc, &[]).unwrap(), |m| {
        let mark = m.arena.mark();
        m.arena.begin_build();
        m.arena.charge(1 << 20).unwrap();
        for (n, kept) in [(1, true), (2, false), (1, true), (3, false)] {
            m.stack.push(Value::Int(n));
            let result = m.apply(ExprId(2), 0, 1).unwrap();
            m.arena.rewind(mark);
            let other = m.arena.list(&[Value::Int(n)]).unwrap();
            assert_eq!(other != result, kept, "{n}");
            let again = m.apply(ExprId(2), 0, 1).unwrap();
            assert_eq!(list(m, again), [Value::Int(7)]);
            m.stack.clear();
            m.arena.rewind(mark);
        }
    });
}

#[test]
fn arguments_made_in_the_same_place_are_told_apart() {
    let made = [vec![Local(0), List(2)], vec![Local(0), Push(Value::String(StringId(0))), Binary(5)]];
    for end in made {
        let doc = costly(end);
        run(&doc, &Hosts::resolve(&doc, &[]).unwrap(), |m| {
            let mark = m.arena.mark();
            m.arena.begin_build();
            for text in ["n", "m", "n"] {
                let argument = m.arena.push_text(text).unwrap();
                m.stack.push(argument);
                let result = m.apply(ExprId(2), 0, 1).unwrap();
                m.stack.clear();
                match result {
                    Value::Bool(same) => assert_eq!(same, text == "n"),
                    made => {
                        let Value::String(id) = list(m, made)[1] else { panic!() };
                        assert_eq!(m.values().string(id).unwrap(), text);
                    }
                }
                m.arena.rewind(mark);
            }
        });
    }
}

#[test]
fn a_result_cut_short_by_the_call_limit_is_not_kept() {
    for call in [vec![Apply(ExprId(3), 0), List(1)], vec![List(1), Each(0, ExprId(3), 0)]] {
        let doc = costly(call);
        run(&doc, &Hosts::resolve(&doc, &[]).unwrap(), |m| {
            m.arena.begin_build();
            let mut results = [CALL_DEPTH, CALL_DEPTH - 1, 1, CALL_DEPTH].map(|depth| {
                let result = m.apply(ExprId(2), 0, depth).unwrap();
                m.stack.clear();
                result
            });
            for result in &mut results {
                if let Value::List(range) = *result {
                    *result = m.values().list(range).unwrap()[0];
                }
            }
            assert_eq!(results, [Value::Null, Value::Int(7), Value::Int(7), Value::Null]);
        });
    }
}

#[test]
fn a_library_function_is_asked_once_in_a_build_and_again_after_it() {
    use crate::{
        environment::Environment,
        host::{Binding, Kind, PureHost},
    };
    use std::sync::atomic::{AtomicI64, Ordering};
    struct Clock(AtomicI64);
    impl PureHost for Clock {
        fn reply(&self, _: &str, _: Values<'_>, _: &[Value]) -> Result<Option<Input<'_>>> {
            Ok(Some(Input::Int(self.0.fetch_add(1, Ordering::Relaxed))))
        }
    }

    let mut doc = costly(vec![Host(0, 0)]);
    doc.functions = vec![StringId(0)];
    let start = doc.program.instructions.len() as u32;
    doc.program.instructions.extend([Apply(ExprId(2), 0), Push(Value::Int(0)), Binary(0)]);
    doc.program.expressions.push(TableRange { start, count: 3 });
    let binding = Binding {
        name: "n",
        kind: Kind::Pure,
        access: Trust::App,
        min_arguments: 0,
        max_arguments: 0,
        replies: &[],
    };
    let clock = Clock(AtomicI64::new(0));
    let mut hosts = Hosts::resolve(&doc, &[binding]).unwrap();
    hosts.environment = Some(Box::new(Environment::default().with_pure_host(&clock)));
    run(&doc, &hosts, |m| {
        let mut asks = |m: &mut Machine<'_, '_>| {
            [2, 2, 4, 4].map(|f| {
                m.stack.clear();
                m.apply(ExprId(f), 0, 1).unwrap()
            })
        };
        for build in 0..2 {
            m.arena.begin_build();
            assert_eq!(asks(m), [Value::Int(5 * build); 4]);
            m.arena.end_build();
            assert_eq!(asks(m), [1, 2, 3, 4].map(|n| Value::Int(5 * build + n)));
        }
    });
}

#[test]
fn a_handler_asks_the_library_again_after_a_build_that_panicked() {
    use crate::{
        document::{Action, ActionOp, Handler},
        environment::Environment,
        host::{Binding, Kind, PureHost},
        model::ActionId,
    };
    use std::sync::atomic::{AtomicI64, Ordering};
    struct Clock(AtomicI64);
    impl PureHost for Clock {
        fn reply(&self, _: &str, _: Values<'_>, _: &[Value]) -> Result<Option<Input<'_>>> {
            let time = self.0.fetch_add(1, Ordering::Relaxed);
            if time < 0 {
                std::panic::resume_unwind(Box::new(()));
            }
            Ok(Some(Input::Int(time)))
        }
    }

    let mut doc = costly(vec![Host(0, 0)]);
    doc.functions = vec![StringId(0)];
    doc.slots.extend([1, 2].map(|_| StateSlot { name: StringId(0), initial: Value::Null }));
    doc.tree.properties.iter_mut().for_each(|property| property.key = 276);
    doc.program.operations = [1, 2].map(|slot| ActionOp::Set(SlotId(slot), ExprId(1))).into();
    doc.program.actions = vec![Action { ops: TableRange { start: 0, count: 2 }, exclusive: false }];
    doc.handlers = vec![Handler { name: StringId(0), parameters: 0, action: ActionId(0) }];
    let binding = Binding {
        name: "n",
        kind: Kind::Pure,
        access: Trust::App,
        min_arguments: 0,
        max_arguments: 0,
        replies: &[],
    };
    let clock = Clock(AtomicI64::new(0));
    let env = Environment::default().with_pure_host(&clock);
    let mut page = Session::open_with_environment(doc, Trust::App, &[], &[binding], env).unwrap();
    clock.0.store(-1, Ordering::Relaxed);
    page.step(&[Event::Set(SlotId(0), Input::Int(8))]).unwrap_err();
    clock.0.store(5, Ordering::Relaxed);
    page.step(&[Event::Handler("n", &[])]).unwrap();
    assert_eq!(page.state()[1..], [Value::Int(5), Value::Int(6)]);
}
