use super::super::{Reader, Result, inputs, slots, with_state};
use super::{Resources, packet, page_layout::Cells, scrollable};
use loom_runtime::{
    access::AccessHost,
    binary::DecodeProfile,
    document::decode,
    layout::box_model::Size,
    model::Trust,
    page::{Page, Scroll, Surface},
    session::{Event, Input, Session},
};
use std::{
    fs::File,
    io::{self, Read, Seek, Write},
    time::Instant,
};

impl AccessHost for Cells {}

fn error(e: impl std::fmt::Debug) -> String {
    format!("{e:?}")
}

fn command(stream: &mut File) -> Result<Vec<u8>> {
    let bytes = packet(stream)?;
    let mut length = [0; 4];
    stream.read_exact(&mut length).map_err(error)?;
    stream
        .seek_relative(u32::from_le_bytes(length) as i64)
        .map_err(error)?;
    Ok(bytes)
}

pub(super) fn run(bytes: &[u8], header: &[u8], facts: &Resources) -> Result<()> {
    let mut meta = Reader {
        bytes: header,
        nodes: Vec::new(),
    };
    let id = meta.parse(0)?;
    let (count, viewport, dark) = inputs(
        &meta.nodes,
        0,
        &vec![Input::Null; meta.nodes.len()],
        &mut |items| {
            let Input::List(
                [
                    Input::Int(count),
                    Input::Double(width),
                    Input::Double(height),
                    Input::Bool(dark),
                    Input::List([]),
                    Input::Bool(false),
                ],
            ) = items[id]
            else {
                return Err("expected benchmark without external calls".into());
            };
            Ok((
                *count,
                Size {
                    width: *width,
                    height: *height,
                },
                *dark,
            ))
        },
    )?;
    let surface = Surface {
        viewport,
        dark,
        ..Default::default()
    };
    let path = std::env::args_os()
        .nth(4)
        .ok_or("missing benchmark script")?;
    let mut stream = File::open(path).map_err(error)?;
    let first = command(&mut stream)?;
    let mut held = None;
    let mut elapsed = 0;
    with_state(bytes, &first, &mut |initial| {
        let start = Instant::now();
        let doc = decode(bytes, DecodeProfile::Bundled).map_err(error)?;
        let session =
            Session::open_with_environment(doc, Trust::App, initial, &[], facts.environment(&[])?)
                .map_err(error)?;
        held = Some(Page::open(session, surface, &mut Cells).map_err(error)?);
        elapsed = start.elapsed().as_nanos();
        Ok(())
    })?;
    drop(first);
    let mut page = held.ok_or("missing page")?;
    println!("0\topen default\t{elapsed}");
    io::stdout().flush().map_err(error)?;
    io::stdin().read_line(&mut String::new()).map_err(error)?;
    for index in 1..count {
        let frame = command(&mut stream)?;
        let mut reader = Reader {
            bytes: &frame,
            nodes: vec![],
        };
        let name = reader.parse(0)?;
        let op = reader.text(name)?;
        let arg = reader.parse(0)?;
        let nodes = &reader.nodes;
        inputs(nodes, 0, &vec![Input::Null; nodes.len()], &mut |items| {
            let start = Instant::now();
            let label = match op {
                "set" => {
                    let current = page.snapshot().map_err(error)?;
                    let values = slots(current.session.document(), reader.record(arg)?, items)?;
                    let events = values
                        .into_iter()
                        .map(|(slot, value)| Event::Set(slot, value))
                        .collect::<Vec<_>>();
                    page.step(&events, &[], surface, &mut Cells)
                        .map_err(error)?;
                    "update"
                }
                "scrollIfPresent" => {
                    let layout = page.snapshot().map_err(error)?.layout;
                    let target = scrollable(layout, layout.root(), viewport, 0.0, 0.0, true)
                        .ok_or("no scroll target")?;
                    let scroll = Scroll {
                        instance: layout.instance(target).ok_or("missing scroll instance")?,
                        distance: 240.0,
                    };
                    let result = page
                        .step(&[], &[scroll], surface, &mut Cells)
                        .map_err(error)?;
                    let duration = start.elapsed().as_nanos();
                    let e = result
                        .layout
                        .element(scroll.instance as usize)
                        .ok_or("lost scroll target")?;
                    if result.layout.layout.offset(e).y != 240.0 {
                        return Err("incorrect scroll distance".into());
                    }
                    println!("{index}\t{op}\t{duration}");
                    return Ok(());
                }
                "advance" => {
                    let Input::Double(time) = items[arg] else {
                        return Err("missing frame time".into());
                    };
                    page.step(&[Event::Clock(time)], &[], surface, &mut Cells)
                        .map_err(error)?;
                    "frame"
                }
                "observe" | "idle" => {
                    page.step(&[], &[], surface, &mut Cells).map_err(error)?;
                    op
                }
                _ => return Err(format!("unsupported benchmark operation {op}")),
            };
            let duration = start.elapsed().as_nanos();
            println!("{index}\t{label}\t{duration}");
            Ok(())
        })?;
    }
    Ok(())
}
