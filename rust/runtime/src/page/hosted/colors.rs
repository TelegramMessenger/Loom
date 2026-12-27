use loom_wire_bytes::json::{Number, NumberMode, Scanner, ValueStart};
use std::borrow::Cow;
use std::collections::{BTreeMap, HashMap, HashSet};
use std::ops::Range;

const LIMIT: usize = 4 << 20;

#[derive(Default)]
struct Shape<'a> {
    name: Cow<'a, str>,
    kind: Cow<'a, str>,
    id: Cow<'a, str>,
    reference: Cow<'a, str>,
    children: Vec<Shape<'a>>,
    assets: Vec<Shape<'a>>,
    color: Option<Range<usize>>,
}

fn parse<'a>(
    s: &mut Scanner<'a>,
    depth: usize,
    left: &mut usize,
    node: Option<&mut Shape<'a>>,
) -> Option<()> {
    if depth > 64 {
        return None;
    }
    *left = left.checked_sub(1)?;
    let mut node = node;
    match s.read_value_start(true, NumberMode::Exact, false)? {
        ValueStart::Object if !s.take(b'}') => loop {
            let key = s.read_string(false)?;
            if !s.take_member_separator() {
                return None;
            }
            let start = s.cursor();
            match (node.as_deref_mut(), key.as_ref(), s.byte()?) {
                (Some(n), "nm", b'"') => n.name = s.read_string(false)?,
                (Some(n), "id", b'"') => n.id = s.read_string(false)?,
                (Some(n), "refId", b'"') => n.reference = s.read_string(false)?,
                (Some(n), "ty", b'"') => n.kind = s.read_string(false)?,
                (Some(n), "ty", b'0'..=b'9') => {
                    n.kind = match s.read_number(NumberMode::Exact)? {
                        Number::Int(4) => "layer".into(),
                        Number::Int(0) => "precomp".into(),
                        _ => "".into(),
                    };
                }
                (Some(n), "c", _) => {
                    parse(s, depth + 1, left, None)?;
                    n.color = Some(start..s.cursor());
                }
                (Some(n), field @ ("layers" | "shapes" | "it" | "assets"), b'[') => {
                    let list = if field == "assets" {
                        &mut n.assets
                    } else {
                        &mut n.children
                    };
                    if !s.take(b'[') {
                        return None;
                    }
                    s.skip_whitespace();
                    if !s.take(b']') {
                        loop {
                            let mut item = Shape::default();
                            parse(s, depth + 1, left, Some(&mut item))?;
                            list.push(item);
                            if s.take_container_end(b']', false)? {
                                break;
                            }
                        }
                    }
                }
                _ => parse(s, depth + 1, left, None)?,
            }
            if s.take_container_end(b'}', false)? {
                break;
            }
        },
        ValueStart::Array if !s.take(b']') => loop {
            parse(s, depth + 1, left, None)?;
            if s.take_container_end(b']', false)? {
                break;
            }
        },
        _ => (),
    }
    Some(())
}

pub fn recolor_animation(json: &[u8], rgb: u32, paths: &[&str]) -> Option<Vec<u8>> {
    if json.len() > LIMIT || paths.len() > 64 {
        return None;
    }
    let mut root = Shape::default();
    let mut s = Scanner::from_text(std::str::from_utf8(json).ok()?, true);
    s.skip_whitespace();
    parse(&mut s, 0, &mut 262_144, Some(&mut root))?;
    s.skip_whitespace();
    if !s.is_at_end() {
        return None;
    }
    let assets: HashMap<_, _> = root
        .assets
        .iter()
        .map(|a| (a.id.as_ref(), &a.children))
        .collect();
    let mut edits = BTreeMap::new();
    let mut budget = 262_144usize;
    for path in paths {
        if path.len() > 512 {
            return None;
        }
        let mut next = vec![&root.children];
        for (depth, name) in path.split('.').enumerate() {
            if depth == 64 || name == "**" {
                return None;
            }
            let mut visited = HashSet::new();
            let mut following = Vec::new();
            for shape in next.into_iter().flatten() {
                budget = budget.checked_sub(1)?;
                if name != "*" && name != shape.name {
                    continue;
                }
                match shape.kind.as_ref() {
                    "layer" | "gr" => following.push(&shape.children),
                    "precomp" if visited.insert(shape.reference.as_ref()) => {
                        if let Some(children) = assets.get(shape.reference.as_ref()) {
                            following.push(*children);
                        }
                    }
                    "st" | "fl" if depth + 1 == path.split('.').count() => {
                        if let Some(range) = &shape.color {
                            edits.insert(range.start, range.end);
                        }
                    }
                    _ => (),
                }
            }
            next = following;
        }
    }
    let channel = |shift: u32| f64::from((rgb >> shift) & 255) / 255.;
    let value = format!(
        r#"{{"a":0,"k":[{},{},{},1]}}"#,
        channel(16),
        channel(8),
        channel(0)
    );
    let mut out = Vec::with_capacity(json.len());
    let mut at = 0;
    for (start, end) in edits {
        if out.len() + (start - at) + value.len() > LIMIT {
            return None;
        }
        out.extend_from_slice(&json[at..start]);
        out.extend_from_slice(value.as_bytes());
        at = end;
    }
    if out.len() + (json.len() - at) > LIMIT {
        return None;
    }
    out.extend_from_slice(&json[at..]);
    Some(out)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn stroke_paths_leave_other_fills_and_duplicate_names_outside_the_group_alone() {
        let json = r#"{"layers":[{"shapes":[{"nm":"ring","ty":"gr","it":[{"c":{"a":1,"k":[]},"ty":"st","nm":"Обводка 1"},{"nm":"base","ty":"fl","c":{"k":[1,1,1,1]}}]},{"ty":"st","nm":"Обводка 1","c":{"k":[0,0,0,1]}}],"ty":4,"nm":"circle"}]}"#;
        let expected = json.replace(r#"{"a":1,"k":[]}"#, r#"{"a":0,"k":[1,0,1,1]}"#);
        let path = "circle.ring.Обводка 1";
        assert_eq!(
            recolor_animation(json.as_bytes(), 0xff00ff, &[path, path]).unwrap(),
            expected.as_bytes()
        );
    }

    #[test]
    fn follows_shared_assets_and_bounds_the_input() {
        let json = br#"{"assets":[{"id":"a","layers":[{"ty":4,"nm":"glyph","shapes":[{"ty":"fl","nm":"ink","c":{}}]}]}],"layers":[{"ty":0,"nm":"one","refId":"a"},{"ty":0,"nm":"two","refId":"a"}]}"#;
        let changed = recolor_animation(json, 255, &["*.glyph.ink"]).unwrap();
        assert_eq!(
            std::str::from_utf8(&changed)
                .unwrap()
                .matches("[0,0,1,1]")
                .count(),
            1
        );
        assert_eq!(recolor_animation(json, 255, &["glyph.ink"]).unwrap(), json);
        assert_eq!(recolor_animation(&[b'['; 128], 255, &[]), None);
        assert_eq!(recolor_animation(&json[..json.len() - 1], 255, &[]), None);
    }
}
