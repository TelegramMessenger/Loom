#![forbid(unsafe_code)]

use loom_model_payload::{Block, Error, Limits, Step, Walk, decode};

const BASE: u64 = 1000;

fn words(bytes: &mut Vec<u8>, values: &[u32]) {
    for value in values {
        bytes.extend_from_slice(&value.to_le_bytes())
    }
}

fn meshes(count: u32, vertices: u32) -> Vec<u8> {
    let mut bytes = Vec::new();
    words(&mut bytes, &[0x334d4754, 1, 0, 0, count]);
    for _ in 0..count {
        words(&mut bytes, &[vertices, 1, 0, u32::MAX]);
        for vertex in 0..vertices * 3 {
            words(&mut bytes, &[(vertex as f32).to_bits()]);
        }
        words(&mut bytes, &[0, 1, 2]);
    }
    bytes
}

struct Walked {
    answer: Result<Vec<Block>, Error>,
    steps: usize,
    kept: usize,
}

fn walked(payload: &[u8], limits: Limits) -> Walked {
    let mut walk = Walk::new(BASE, payload.len(), limits.into()).unwrap();
    let mut window: &[u8] = &[];
    let answer = loop {
        match walk.step(window) {
            Ok(Step::Need(start, end)) => {
                assert!(start >= BASE && start < end);
                assert!(end - start <= Walk::WINDOW as u64);
                assert!(end - BASE <= payload.len() as u64);
                window = &payload[(start - BASE) as usize..(end - BASE) as usize];
            }
            Ok(Step::Done(_, blocks)) => break Ok(blocks),
            Err(error) => break Err(error),
        }
    };
    Walked {
        answer,
        steps: walk.steps(),
        kept: walk.kept_bytes(),
    }
}

fn agrees(payload: &[u8], limits: Limits) {
    let whole = decode(payload, limits).map(|model| model.handed().1);
    let walked = walked(payload, limits);
    assert!(walked.steps <= payload.len() / Walk::WINDOW + 2);
    assert!(walked.kept <= payload.len());
    let Ok(lent) = walked.answer else {
        assert_eq!(walked.answer.err(), whole.err());
        return;
    };
    let mut held = true;
    let mut copied = Vec::new();
    for block in &lent {
        let Block::Lent {
            start,
            end,
            size,
            count,
            rules,
        } = block
        else {
            panic!("a walk lends every block")
        };
        let bytes = &payload[(start - BASE) as usize..(end - BASE) as usize];
        assert_eq!(bytes.len(), size * count);
        held &= rules.iter().all(|rule| rule.holds(bytes));
        copied.push(bytes);
    }
    let Ok(whole) = whole else {
        assert!(!held);
        assert_eq!(whole.err(), Some(Error::Malformed));
        return;
    };
    assert!(held);
    assert_eq!(whole.len(), copied.len());
    for (block, bytes) in whole.iter().zip(copied) {
        let expected: Vec<u8> = match block {
            Block::F32(values) => values.iter().flat_map(|v| v.to_le_bytes()).collect(),
            Block::U32(values) => values.iter().flat_map(|v| v.to_le_bytes()).collect(),
            Block::U16(values) => values.iter().flat_map(|v| v.to_le_bytes()).collect(),
            Block::U8(values) => values.clone(),
            Block::Lent { .. } => panic!("the whole reader copies every block"),
        };
        assert_eq!(expected, bytes);
    }
}

#[test]
fn a_walk_answers_as_the_whole_reader_for_every_length_and_byte_change() {
    let payload = meshes(2, 3);
    for length in 0..=payload.len() {
        agrees(&payload[..length], Limits::UNTRUSTED);
    }
    let mut longer = payload.clone();
    longer.push(0);
    agrees(&longer, Limits::UNTRUSTED);
    for index in 0..payload.len() {
        for bit in [1, 0x80, 0xff] {
            let mut changed = payload.clone();
            changed[index] ^= bit;
            agrees(&changed, Limits::UNTRUSTED);
        }
    }
}

#[test]
fn windows_stay_small_and_round_trips_follow_the_payload_size() {
    let payload = meshes(8, 20_000);
    agrees(&payload, Limits::STANDARD);
    let walked = walked(&payload, Limits::STANDARD);
    assert_eq!(walked.steps, 9);
    assert!(walked.kept <= 8 * Walk::WINDOW);
    assert_eq!(walked.answer.map(|blocks| blocks.len()), Ok(16));
}

#[test]
fn a_count_beyond_the_end_is_refused_without_a_request_for_it() {
    let mut payload = meshes(1, 20_000);
    payload.truncate(payload.len() - 4);
    let walked = walked(&payload, Limits::STANDARD);
    assert_eq!(walked.answer.err(), Some(Error::Malformed));
    assert_eq!(walked.steps, 2);
    assert_eq!(
        decode(&payload, Limits::STANDARD).err(),
        Some(Error::Malformed)
    );
}

#[test]
fn a_window_of_another_size_and_an_overflowing_base_are_refused() {
    let payload = meshes(1, 3);
    let mut walk = Walk::new(BASE, payload.len(), Limits::UNTRUSTED.into()).unwrap();
    assert!(matches!(walk.step(&payload), Err(Error::Malformed)));
    let mut walk = Walk::new(BASE, payload.len(), Limits::UNTRUSTED.into()).unwrap();
    assert!(matches!(walk.step(&[]), Ok(Step::Need(1000, _))));
    assert!(matches!(walk.step(&payload[1..]), Err(Error::Malformed)));
    assert!(Walk::new(u64::MAX, 1, Limits::UNTRUSTED.into()).is_none());
}
