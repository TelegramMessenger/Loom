#![forbid(unsafe_code)]

use crate::{LoomBridgeAnswer, bytes, find, keep};
use loom_shader_program::{Input, Kind, Machine, Program, Sampler, Value};
use std::sync::{Arc, Mutex, OnceLock, Weak};

type Cpu = Machine<8>;
type Shader = Arc<Prepared>;

struct Worker {
    cpu: Mutex<Cpu>,
    _program: Shader,
}
const MAX_WORDS: usize = 2 << 20;
pub(crate) const MAX_PIXELS: usize = 16 << 20;
const MAX_WORK: f64 = 600_000_000.;

struct Prepared {
    program: Program,
    work: OnceLock<Option<f64>>,
    machine: OnceLock<Result<Cpu, String>>,
}

struct Words<'a>(&'a [u64]);

impl Words<'_> {
    fn take(&mut self) -> Option<u64> {
        let (word, tail) = self.0.split_first()?;
        self.0 = tail;
        Some(*word)
    }

    fn value(&mut self, depth: usize) -> Option<Value<'static>> {
        if depth > 264 {
            return None;
        }
        let tag = self.take()?;
        Some(match tag {
            0..=0xffff_ffff => Value::Int(tag as i64),
            0x1_0000_0000..=0x1_0010_0000 => {
                let n = tag as u32 as usize;
                if n > self.0.len() {
                    return None;
                }
                let mut list = Vec::with_capacity(n.min(1024));
                for _ in 0..n {
                    list.push(self.value(depth + 1)?);
                }
                Value::List(list)
            }
            0x2_0000_0000 => Value::Int(self.take()? as i64),
            0x2_0000_0001 => Value::Double(f64::from_bits(self.take()?)),
            0x2_0000_0002 => Value::Bool(false),
            0x2_0000_0003 => Value::Bool(true),
            0x2_0000_0004 => Value::Null,
            0x2_0000_0005 if depth == 1 => Value::Record(vec![
                ("p", self.value(2)?),
                ("l", self.value(2)?),
                ("r", self.value(2)?),
                ("b", self.value(2)?),
            ]),
            _ => return None,
        })
    }

    fn program(&mut self) -> Option<Value<'static>> {
        let name = Kind::ALL.get(usize::try_from(self.take()?).ok()?)?.name();
        let value = Value::Record(vec![
            ("v", Value::Int(Program::VERSION)),
            ("kind", Value::String(name)),
            ("g", self.value(0)?),
            ("gv", self.value(0)?),
            ("f", self.value(0)?),
        ]);
        self.0.is_empty().then_some(value)
    }
}

struct Entry {
    words: Box<[u64]>,
    mode: u8,
    shader: Weak<Prepared>,
}

fn share(words: &[u64], mode: u8, new: Option<Shader>) -> Option<Shader> {
    static RECENT: Mutex<Vec<Entry>> = Mutex::new(Vec::new());
    if words.len() > 4096 || mode > 1 {
        return new;
    }
    let mut recent = RECENT.lock().unwrap_or_else(|e| e.into_inner());
    recent.retain(|e| e.shader.strong_count() != 0);
    for entry in recent.iter().rev() {
        if entry.mode == mode
            && entry.words.as_ref() == words
            && let Some(shader) = entry.shader.upgrade()
        {
            return Some(shader);
        }
    }
    new.inspect(|shader| {
        if recent.len() == 8 {
            recent.remove(0);
        }
        recent.push(Entry {
            words: words.into(),
            mode,
            shader: Arc::downgrade(shader),
        });
    })
}

pub(crate) fn program(words: Option<&[u64]>, mode: u8) -> LoomBridgeAnswer {
    let Some(words) = words.filter(|w| w.len() <= MAX_WORDS) else {
        return bytes(|| None);
    };
    if let Some(shader) = share(words, mode, None) {
        return keep(|_| 0, || Some(shader));
    }
    let Some(value) = Words(words).program() else {
        return bytes(|| None);
    };
    let made = match mode {
        0 => Program::from_value(&value),
        1 | 2 => Program::from_typed_value(&value, mode == 2),
        _ => return bytes(|| None),
    };
    match made {
        Ok(program) => keep(
            |_| 0,
            || {
                let shader = Prepared {
                    program,
                    work: OnceLock::new(),
                    machine: OnceLock::new(),
                };
                share(words, mode, Some(Arc::new(shader)))
            },
        ),
        Err(reason) => bytes(|| Some(reason.into_bytes())),
    }
}

pub(crate) fn work(id: u64) -> Option<f64> {
    let shader = find::<Shader>(id)?;
    *shader.work.get_or_init(|| shader.program.work().ok())
}

pub(crate) fn source(id: u64, name: Option<&[u8]>) -> LoomBridgeAnswer {
    bytes(|| {
        let shader = find::<Shader>(id)?;
        let source = match name {
            Some(name) => shader.program.metal_source(std::str::from_utf8(name).ok()?),
            None => shader.program.wgsl_source(),
        };
        source.ok().map(String::into_bytes)
    })
}

pub(crate) fn fields(id: u64) -> LoomBridgeAnswer {
    fn write(v: &Value<'_>, out: &mut Vec<u8>) -> Option<()> {
        let word = match v {
            Value::Bool(b) => u32::from(*b),
            Value::Int(i) => *i as u32,
            Value::Double(x) => (*x as f32).to_bits(),
            Value::Record(fields) => {
                for (_, value) in fields {
                    write(value, out)?;
                }
                return Some(());
            }
            Value::List(items) => {
                out.extend((items.len() as u32).to_le_bytes());
                for item in items {
                    write(item, out)?;
                }
                return Some(());
            }
            Value::String(_) => return Some(()),
            Value::Null => return None,
        };
        out.extend(word.to_le_bytes());
        Some(())
    }
    bytes(|| {
        let mut out = Vec::new();
        write(&find::<Shader>(id)?.program.value().ok()?, &mut out)?;
        Some(out)
    })
}

pub(crate) fn machine(id: u64) -> LoomBridgeAnswer {
    keep(
        |_| 0,
        || {
            let shader = find::<Shader>(id)?;
            let prototype = shader
                .machine
                .get_or_init(|| Cpu::new(&shader.program))
                .as_ref()
                .ok()?;
            Some(Worker {
                cpu: Mutex::new(prototype.clone()),
                _program: Arc::clone(&shader),
            })
        },
    )
}

pub(crate) fn info(id: u64, out: &mut [u64]) -> bool {
    let Some(worker) = find::<Worker>(id) else {
        return false;
    };
    let Ok(m) = worker.cpu.try_lock() else {
        return false;
    };
    let [cost, used, size] = out else {
        return false;
    };
    *cost = m.cost().to_bits();
    *used = Input::ALL
        .iter()
        .fold(0, |mask, &i| mask | (u64::from(m.uses(i)) << (i as u8)));
    *size = m.register_bytes() as u64;
    true
}

fn set(m: &mut Cpu, mut changes: u64, values: &[f32]) -> bool {
    let (slots, tail) = values.as_chunks::<4>();
    if slots.len() != 8 + Input::ALL.len() * 4 + 5
        || !tail.is_empty()
        || changes >> (8 + Input::ALL.len()) != 0
    {
        return false;
    }
    while changes != 0 {
        let bit = changes.trailing_zeros() as usize;
        changes &= changes - 1;
        if bit < 8 {
            m.set_argument(bit, slots[bit]);
        } else {
            let i = bit - 8;
            let input = Input::ALL[i];
            let at = 8 + 4 * i;
            let mut lanes = [[0.; 8]; 9];
            let rows = &mut lanes[..input.ty().components()];
            for (row, v) in rows.iter_mut().zip(&slots[at..]) {
                row[..4].copy_from_slice(v);
                row[4..].copy_from_slice(v);
            }
            m.set_lanes(input, rows);
        }
    }
    true
}

pub(crate) fn run(
    id: u64,
    changes: u64,
    slots: &[f32],
    mode: u32,
    out: &mut [f32],
    sample: &mut Sampler<'_>,
) -> bool {
    let Some(worker) = find::<Worker>(id) else {
        return false;
    };
    let Ok(mut m) = worker.cpu.try_lock() else {
        return false;
    };
    let Some(result) = out.first_chunk_mut::<16>() else {
        return false;
    };
    if mode > 16
        || !allowed(m.cost(), mode.count_ones() as usize, MAX_WORK)
        || !set(&mut m, changes, slots)
    {
        return false;
    }
    if mode == 16 {
        let Some(v) = m.place() else { return false };
        *result = v;
    } else {
        for (channel, v) in result
            .as_chunks_mut::<4>()
            .0
            .iter_mut()
            .zip(m.run_with(mode, sample))
        {
            channel.copy_from_slice(&v[..4]);
        }
    }
    true
}

fn allowed(cost: f64, pixels: usize, budget: f64) -> bool {
    budget.is_finite() && cost.is_finite() && cost * pixels as f64 <= budget.min(MAX_WORK)
}

pub(crate) fn draw(
    id: u64,
    changes: u64,
    slots: &[f32],
    width: usize,
    out: &mut [f32],
    budget: f64,
    sample: &mut Sampler<'_>,
) -> bool {
    let Some(worker) = find::<Worker>(id) else {
        return false;
    };
    let Ok(mut m) = worker.cpu.try_lock() else {
        return false;
    };
    let (pixels, tail) = out.as_chunks_mut::<4>();
    if !(1..=16384).contains(&width)
        || pixels.is_empty()
        || !tail.is_empty()
        || pixels.len() > MAX_PIXELS
        || !pixels.len().is_multiple_of(width)
        || pixels.len() / width > 16384
        || m.kind() != Kind::Fill
        || !allowed(m.cost(), pixels.len(), budget)
        || !set(&mut m, changes, slots)
    {
        return false;
    }
    for (y, row) in pixels.chunks_exact_mut(width).enumerate() {
        m.row(0.5, y as f32 + 0.5, 1., row, sample)
    }
    true
}

use loom_shader_program::{Coverage, PlacedLayer, Placement, Target};

type Layer = Mutex<PlacedLayer>;
type Check = Mutex<Coverage<8>>;

pub(crate) fn layer(width: usize, height: usize) -> LoomBridgeAnswer {
    keep(|_| 0, || PlacedLayer::new(width, height).map(Mutex::new))
}

pub(crate) fn tiles(id: u64, visit: impl FnMut(usize, usize, &[[f32; 4]])) -> bool {
    let Some(layer) = find::<Layer>(id) else {
        return false;
    };
    let Ok(layer) = layer.try_lock() else {
        return false;
    };
    layer.for_each_tile(visit);
    true
}

pub(crate) fn allocated(id: u64) -> Option<usize> {
    Some(find::<Layer>(id)?.try_lock().ok()?.allocated_pixels())
}

pub(crate) fn coverage(width: usize, height: usize, size: [f32; 2]) -> LoomBridgeAnswer {
    keep(
        |_| 0,
        || Coverage::<8>::new(width, height, size).map(Mutex::new),
    )
}

pub(crate) fn add(id: u64, placer: u64, count: usize, time: f32, args: &[f32]) -> bool {
    let Some((check, worker)) = find::<Check>(id).zip(find::<Worker>(placer)) else {
        return false;
    };
    let (Ok(mut coverage), Ok(mut placer)) = (check.try_lock(), worker.cpu.try_lock()) else {
        return false;
    };
    let (args, tail) = args.as_chunks::<4>();
    tail.is_empty()
        && allowed(placer.cost(), count, MAX_WORK)
        && coverage.add(&mut placer, count, time, args)
}

pub(crate) struct Sprites {
    pub(crate) fragment: u64,
    pub(crate) placer: u64,
    pub(crate) count: usize,
    pub(crate) width: usize,
    pub(crate) height: usize,
    pub(crate) size: [f32; 2],
    pub(crate) time: f32,
}

impl Sprites {
    pub(crate) fn draw(&self, args: &[f32], target: Target<'_>, sample: &mut Sampler<'_>) -> bool {
        let Some((f, p)) = find::<Worker>(self.fragment).zip(find::<Worker>(self.placer)) else {
            return false;
        };
        let (Ok(mut fragment), Ok(mut placer)) = (f.cpu.try_lock(), p.cpu.try_lock()) else {
            return false;
        };
        let (arguments, tail) = args.as_chunks::<4>();
        let Self {
            width,
            height,
            count,
            time,
            size,
            ..
        } = *self;
        if !tail.is_empty()
            || fragment.kind() != Kind::Instance
            || count > 16_384
            || !allowed(placer.cost(), count * 2, MAX_WORK)
            || !fragment.cost().is_finite()
        {
            return false;
        }
        let budget = MAX_WORK - placer.cost() * (count * 2) as f64;
        // Sprites can cover the same storage many times.
        let coverage_limit = width.saturating_mul(height).saturating_mul(512);
        let limit = ((budget / fragment.cost().max(1.)) as usize).min(coverage_limit);
        let Some(mut coverage) = Coverage::for_draw(width, height, size, limit) else {
            return false;
        };
        if let Target::Layer(layer) = &target
            && !coverage.limit_layer(layer, MAX_PIXELS)
        {
            return false;
        }
        if !coverage.add(&mut placer, count, time, arguments) {
            return false;
        }
        let job = Placement {
            width,
            height,
            count,
            time,
            size,
            arguments,
        };
        job.draw(&mut fragment, &mut placer, target, sample);
        true
    }

    pub(crate) fn layer(&self, args: &[f32], id: u64, sample: &mut Sampler<'_>) -> bool {
        let Some(layer) = find::<Layer>(id) else {
            return false;
        };
        let Ok(mut layer) = layer.try_lock() else {
            return false;
        };
        self.draw(args, Target::Layer(&mut layer), sample)
    }
}

pub(crate) fn records(
    id: u64,
    size: [f32; 2],
    width: usize,
    params: &[f32],
    packed: &[f32],
    out: &mut [f32],
    sample: &mut Sampler<'_>,
) -> bool {
    let Some(worker) = find::<Worker>(id) else {
        return false;
    };
    let Ok(mut fragment) = worker.cpu.try_lock() else {
        return false;
    };
    let Some((&time, args)) = params.split_first() else {
        return false;
    };
    let (arguments, tail) = args.as_chunks::<4>();
    let (pixels, remainder) = out.as_chunks_mut::<4>();
    if !tail.is_empty()
        || !remainder.is_empty()
        || !(1..=16384).contains(&width)
        || !pixels.len().is_multiple_of(width)
        || arguments.len() > 8
        || !packed.len().is_multiple_of(20)
        || packed.len() > 20 * 16384
    {
        return false;
    }
    let height = pixels.len() / width;
    let count = packed.len() / 20;
    let scale = [width as f32 / size[0], height as f32 / size[1]];
    if !(1..=16384).contains(&height) || !scale.iter().all(|x| x.is_finite() && *x > 0.) {
        return false;
    }
    // Match InstanceRaster.pixels: scan the box, shade only the turned quad.
    let mut boxes = 0usize;
    let mut covered = 0.;
    for i in 0..count {
        if let Some(q) = loom_shader_program::Quad::unpack(packed, i)
            && let Some([x, y]) = q.bounds(width, height, scale)
        {
            let pixels = x.len() * y.len();
            let w = f64::from((q.size[0] * scale[0]).abs());
            let h = f64::from((q.size[1] * scale[1]).abs());
            boxes = boxes.saturating_add(pixels);
            covered += (pixels as f64).min(w * h + w + h + 1.);
        }
    }
    let work = fragment.cost() * covered;
    if boxes > MAX_PIXELS || !work.is_finite() || work > MAX_WORK {
        return false;
    }
    Placement {
        width,
        height,
        count,
        time,
        size,
        arguments,
    }
    .records(&mut fragment, packed, pixels, sample)
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::free;

    #[test]
    fn identical_live_records_share_code_but_never_own_the_last_reference() {
        const L: u64 = 1 << 32;
        let words = [
            3,
            L,
            L,
            L + 1,
            2 * L + 5,
            0,
            L,
            48,
            L + 1,
            L + 2,
            3,
            L + 3,
            13,
            48,
            L + 2,
            0,
            22,
        ];
        let first = program(Some(&words), 0);
        let second = program(Some(&words), 0);
        let typed = program(Some(&words), 1);
        let a = find::<Shader>(first.id).unwrap();
        let b = find::<Shader>(second.id).unwrap();
        assert!(Arc::ptr_eq(a.as_ref(), b.as_ref()));
        assert!(!Arc::ptr_eq(
            a.as_ref(),
            find::<Shader>(typed.id).unwrap().as_ref()
        ));
        let weak = Arc::downgrade(a.as_ref());
        let worker = machine(first.id);
        drop((a, b));
        for id in [first.id, second.id, typed.id] {
            assert!(free(id));
        }
        assert!(weak.upgrade().is_some());
        assert!(free(worker.id));
        assert!(weak.upgrade().is_none());
    }
}
