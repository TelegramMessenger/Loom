use super::{
    cache::{Cache, Fresh},
    table::{self, Kind, Slot},
};
use gpui::{
    BackdropEffect, Bounds, EffectBinding, EffectBlend, EffectContents, EffectFormat, EffectImage,
    EffectStep, EffectTarget, EffectTexture, ScaledPixels, point, size,
};
use std::rc::Rc;

pub const MAGIC: u32 = 0x4c47_4c31;
pub const MAX_BYTES: usize = 64 << 20;
pub const MAX_SIDE: u32 = 16384;
pub const MAX_TEXTURES: usize = 64;
pub const MAX_IMAGES: usize = 64;
pub const MAX_STEPS: usize = 256;
pub const MAX_TOTAL_STEPS: usize = 1024;
pub const MAX_TEXTURE_BYTES: u64 = 1 << 30;
const MAX_BINDINGS: usize = 9;
const MAX_UNIFORM: usize = 16384;
const MAX_STORAGE: usize = 1 << 16;
const MAX_WORKGROUPS: u32 = MAX_SIDE.div_ceil(8) + 1;
const MAX_COORDINATE: f32 = 1e6;
const MAX_ELEMENTS: f32 = 16.;
const ELEMENT_COUNT: usize = 130;
const MAX_SEGMENTS: f32 = 2048.;
const MAX_SIGMA: f32 = 32.;
const TEXTURE_BYTES: usize = 16;
const IMAGE_BYTES: usize = 32;
const STEP_BYTES: usize = 40;
const BINDING_BYTES: usize = 4;
struct Reader<'a> {
    rest: &'a [u8],
}

impl<'a> Reader<'a> {
    fn take(&mut self, length: usize) -> Option<&'a [u8]> {
        let (head, tail) = self.rest.split_at_checked(length)?;
        self.rest = tail;
        Some(head)
    }

    fn floats(data: &[u8]) -> Rc<[f32]> {
        data.as_chunks::<4>()
            .0
            .iter()
            .map(|word| f32::from_le_bytes(*word))
            .collect()
    }

    fn words<const N: usize>(&mut self) -> Option<[u32; N]> {
        let data = self.take(N * 4)?.as_chunks::<4>().0;
        Some(std::array::from_fn(|i| u32::from_le_bytes(data[i])))
    }

    fn word(&mut self) -> Option<u32> {
        Some(u32::from_le_bytes(self.take(4)?.try_into().ok()?))
    }

    fn wide(&mut self) -> Option<u64> {
        Some(u64::from_le_bytes(self.take(8)?.try_into().ok()?))
    }

    fn count(&mut self, limit: usize, record: usize) -> Option<usize> {
        let count = self.word()? as usize;
        self.fits(count, limit, record)
    }

    fn fits(&self, count: usize, limit: usize, record: usize) -> Option<usize> {
        (count <= limit && count * record <= self.rest.len()).then_some(count)
    }
}

#[derive(Default)]
struct Budget {
    steps: usize,
    texture_bytes: u64,
}

impl Budget {
    fn add_textures(&mut self, bytes: u64) -> Option<()> {
        self.texture_bytes = self.texture_bytes.checked_add(bytes)?;
        (self.texture_bytes <= MAX_TEXTURE_BYTES).then_some(())
    }

    fn texture(&mut self, texture: &EffectTexture) -> Option<u64> {
        let [width, height] = texture.size.map(u64::from);
        let texels: u64 = (0..texture.mip_levels)
            .map(|mip| (width >> mip).max(1) * (height >> mip).max(1))
            .sum();
        let bytes = texels * u64::from(texture.format.bytes_per_texel());
        self.add_textures(bytes)?;
        Some(bytes)
    }

    fn steps(&mut self, count: usize) -> Option<()> {
        self.steps = self.steps.checked_add(count)?;
        (self.steps <= MAX_TOTAL_STEPS).then_some(())
    }
}

fn texture(reader: &mut Reader, budget: &mut Budget) -> Option<(EffectTexture, u64)> {
    let [width, height, format, mip_levels] = reader.words()?;
    let size = [width, height];
    let format = match format {
        0 => EffectFormat::Rgba8Unorm,
        1 => EffectFormat::Rgba16Float,
        2 => EffectFormat::R32Float,
        3 => EffectFormat::R8Unorm,
        _ => return None,
    };
    let sized = size.iter().all(|side| (1..=MAX_SIDE).contains(side));
    let chain = 32 - size[0].max(size[1]).leading_zeros();
    if !sized || !(1..=chain).contains(&mip_levels) {
        return None;
    }
    let texture = EffectTexture {
        size,
        format,
        mip_levels,
    };
    let bytes = budget.texture(&texture)?;
    Some((texture, bytes))
}

fn textures(reader: &mut Reader, count: usize, budget: &mut Budget) -> Option<Vec<EffectTexture>> {
    let mut textures = Vec::with_capacity(count);
    for _ in 0..count {
        textures.push(texture(reader, budget)?.0);
    }
    Some(textures)
}

struct Scope<'a> {
    textures: &'a [EffectTexture],
    images: &'a [Rc<EffectImage>],
    image: Option<EffectFormat>,
}

fn steps(
    reader: &mut Reader,
    count: usize,
    scope: &Scope,
    budget: &mut Budget,
    used_slots: &mut u64,
) -> Option<Vec<EffectStep>> {
    budget.steps(count)?;
    if count == 0 {
        return Some(Vec::new());
    }
    let mut steps = Vec::with_capacity(count);
    for _ in 0..count {
        steps.push(step(reader, scope, used_slots)?);
    }
    Some(steps)
}

fn step(reader: &mut Reader, scope: &Scope, used_slots: &mut u64) -> Option<EffectStep> {
    let [
        kind,
        shader_number,
        entry_number,
        target_kind,
        target_index,
        target_mip,
    ] = reader.words()?;
    let entry = table::entry(shader_number, entry_number)?;
    let shader = table::shader(shader_number)?;
    let (target, written) = match (target_kind, target_index, target_mip) {
        (0, 0, 0) if scope.image.is_none() => (EffectTarget::Frame, None),
        (1, index, mip) => {
            let tex = scope.textures.get(index as usize)?;
            if mip >= tex.mip_levels {
                return None;
            }
            (
                EffectTarget::Texture {
                    index: index as usize,
                    mip,
                },
                Some(tex.format),
            )
        }
        (2, 0, 0) if scope.image.is_some() => (EffectTarget::Image, scope.image),
        _ => return None,
    };
    match (kind, entry.kind) {
        (0, Kind::Compute(name)) => {
            let [wg_x, wg_y, binding_count] = reader.words()?;
            if written.is_none()
                || !(1..=MAX_WORKGROUPS).contains(&wg_x)
                || !(1..=MAX_WORKGROUPS).contains(&wg_y)
                || reader.fits(binding_count as usize, MAX_BINDINGS, BINDING_BYTES)?
                    != entry.slots.len()
            {
                return None;
            }
            let bindings = bindings(
                reader,
                scope,
                entry.slots,
                (target, written),
                name == "blur_cs",
                used_slots,
            )?;
            Some(EffectStep::Compute {
                shader,
                entry: name,
                bindings,
                target,
                workgroups: [wg_x, wg_y],
            })
        }
        (1, Kind::Draw(vertex, fragment)) => {
            let [
                blend,
                first,
                count,
                has_area,
                x,
                y,
                width,
                height,
                binding_count,
            ] = reader.words()?;
            let blend = match blend {
                0 => EffectBlend::Replace,
                1 => EffectBlend::SourceOver,
                _ => return None,
            };
            let area = match has_area {
                0 => None,
                1 => Some(bounds([
                    f32::from_bits(x),
                    f32::from_bits(y),
                    f32::from_bits(width),
                    f32::from_bits(height),
                ])?),
                _ => return None,
            };
            let drawable = matches!(
                written,
                None | Some(EffectFormat::Rgba8Unorm | EffectFormat::Rgba16Float)
            );
            if !drawable
                || first > 4
                || !(1..=4).contains(&count)
                || (written.is_none() && area.is_none())
                || reader.fits(binding_count as usize, MAX_BINDINGS, BINDING_BYTES)?
                    != entry.slots.len()
            {
                return None;
            }
            let bindings = bindings(
                reader,
                scope,
                entry.slots,
                (target, written),
                false,
                used_slots,
            )?;
            let vertices = first..first + count;
            Some(EffectStep::Draw {
                shader,
                vertex,
                fragment,
                bindings,
                target,
                blend,
                vertices,
                area,
            })
        }
        _ => None,
    }
}

fn bounds([x, y, width, height]: [f32; 4]) -> Option<Bounds<ScaledPixels>> {
    let placed = x.abs() <= MAX_COORDINATE && y.abs() <= MAX_COORDINATE;
    let sized = (0. ..=MAX_COORDINATE).contains(&width) && (0. ..=MAX_COORDINATE).contains(&height);
    (placed && sized).then(|| {
        Bounds::new(
            point(ScaledPixels(x), ScaledPixels(y)),
            size(ScaledPixels(width), ScaledPixels(height)),
        )
    })
}

fn bindings(
    reader: &mut Reader,
    scope: &Scope,
    slots: &[Slot],
    (target, written): (EffectTarget, Option<EffectFormat>),
    check_blur: bool,
    used_slots: &mut u64,
) -> Option<Vec<EffectBinding>> {
    let mut bindings = Vec::with_capacity(slots.len());
    for (slot_index, &slot) in slots.iter().enumerate() {
        let binding = match slot {
            Slot::Sampled | Slot::Loaded => match reader.word()? {
                0 if scope.image.is_none() => EffectBinding::Frame,
                1 => {
                    let index = reader.word()? as usize;
                    let tex = scope.textures.get(index)?;
                    if (slot == Slot::Sampled && tex.format == EffectFormat::R32Float)
                        || matches!(target, EffectTarget::Texture { index: written, .. } if written == index)
                    {
                        return None;
                    }
                    EffectBinding::Texture(index)
                }
                2 => {
                    let [index, mip] = reader.words()?;
                    let index = index as usize;
                    let tex = scope.textures.get(index)?;
                    if mip >= tex.mip_levels
                        || (slot == Slot::Sampled && tex.format == EffectFormat::R32Float)
                        || target == (EffectTarget::Texture { index, mip })
                    {
                        return None;
                    }
                    EffectBinding::TextureMip(index, mip)
                }
                3 => {
                    let img_slot = reader.word()? as usize;
                    let image = scope.images.get(img_slot)?;
                    if slot == Slot::Sampled && image.texture.format == EffectFormat::R32Float {
                        return None;
                    }
                    *used_slots |= 1u64 << img_slot;
                    EffectBinding::Image(image.clone())
                }
                _ => return None,
            },
            Slot::Sampler => {
                if reader.word()? != 4 {
                    return None;
                }
                EffectBinding::LinearSampler
            }
            Slot::Uniform(length) => {
                let [tag, count] = reader.words()?;
                let count = count as usize;
                if tag != 5 || count < length || count > MAX_UNIFORM || !count.is_multiple_of(4) {
                    return None;
                }
                let data = reader.take(count * 4)?;
                if count > ELEMENT_COUNT {
                    let elements =
                        f32::from_le_bytes(data[ELEMENT_COUNT * 4..].first_chunk().copied()?);
                    if !(0. ..=MAX_ELEMENTS).contains(&elements) {
                        return None;
                    }
                }
                if check_blur && slot_index == 0 {
                    let sigma = f32::from_le_bytes(data.get(8..)?.first_chunk().copied()?);
                    if !(0. ..=MAX_SIGMA).contains(&sigma) {
                        return None;
                    }
                }
                EffectBinding::Uniform(Reader::floats(data))
            }
            Slot::Storage(length) => {
                let [tag, count] = reader.words()?;
                let count = count as usize;
                if tag != 6
                    || count == 0
                    || count < length
                    || count > MAX_STORAGE
                    || !count.is_multiple_of(4)
                {
                    return None;
                }
                let data = reader.take(count * 4)?;
                let segments = f32::from_le_bytes(data.first_chunk().copied()?);
                if !(0. ..=MAX_SEGMENTS).contains(&segments) {
                    return None;
                }
                EffectBinding::Storage(Reader::floats(data))
            }
            Slot::Output(format) => {
                if reader.word()? != 7 || written != Some(format) {
                    return None;
                }
                EffectBinding::Target
            }
        };
        bindings.push(binding);
    }
    Some(bindings)
}

struct Images<'a> {
    cache: &'a Cache,
    decoded: &'a mut Vec<Rc<EffectImage>>,
    ids: &'a mut Vec<u64>,
    fresh: &'a mut Vec<Fresh>,
    id_table: Option<[u8; MAX_IMAGES * 2]>,
}

impl Images<'_> {
    fn insert_unique_id(&mut self, id: u64) -> bool {
        if let Some(table) = &mut self.id_table {
            let mut slot = Cache::mix_id(id) & (table.len() - 1);
            loop {
                let idx = table[slot];
                if idx == u8::MAX {
                    table[slot] = self.ids.len() as u8;
                    return true;
                }
                if self.ids[idx as usize] == id {
                    return false;
                }
                slot = (slot + 1) & (table.len() - 1);
            }
        }
        !self.ids.contains(&id)
    }

    fn read(&mut self, reader: &mut Reader, budget: &mut Budget) -> Option<()> {
        let id = reader.wide()?;
        if !self.insert_unique_id(id) {
            return None;
        }
        let start = reader.rest;
        if start.get(TEXTURE_BYTES..TEXTURE_BYTES + 4)? == 1u32.to_le_bytes()
            && let Some(cached) = self.cache.find_cached_steps(id, start, self.decoded)
        {
            budget.add_textures(cached.texture_bytes)?;
            budget.steps(cached.step_count)?;
            reader.rest = &start[cached.definition_len..];
            self.ids.push(id);
            self.decoded.push(cached.image);
            return Some(());
        }
        let textures_before = budget.texture_bytes;
        let (description, texture_bytes) = texture(reader, budget)?;
        let mut used_slots = 0u64;
        let (contents, definition, total_texture_bytes, step_count) = match reader.word()? {
            0 => {
                let length = reader.word()? as usize;
                if description.mip_levels != 1 || length as u64 != texture_bytes {
                    return None;
                }
                let (pixels, padding) = reader.take(length.next_multiple_of(4))?.split_at(length);
                (Err(pixels), padding, 0, 0)
            }
            1 => {
                let count = reader.count(MAX_TEXTURES, TEXTURE_BYTES)?;
                let textures = textures(reader, count, budget)?;
                let count = reader.count(MAX_STEPS, STEP_BYTES)?;
                let scope = Scope {
                    textures: &textures,
                    images: self.decoded,
                    image: Some(description.format),
                };
                let step_list = steps(reader, count, &scope, budget, &mut used_slots)?;
                let total_texture_bytes = budget.texture_bytes - textures_before;
                let step_count = step_list.len();
                (
                    Ok((textures, step_list)),
                    &start[..start.len() - reader.rest.len()],
                    total_texture_bytes,
                    step_count,
                )
            }
            _ => return None,
        };
        let cached = match &contents {
            Err(pixels) => self.cache.find_pixels(id, description, pixels, definition),
            Ok(_) => None,
        };
        let image = cached.unwrap_or_else(|| {
            let dependencies = (0..used_slots.count_ones())
                .map(|_| {
                    let slot = used_slots.trailing_zeros() as usize;
                    used_slots &= used_slots - 1;
                    (slot, self.decoded[slot].clone())
                })
                .collect();
            let contents = match contents {
                Err(pixels) => EffectContents::Pixels(pixels.to_vec()),
                Ok((textures, steps)) => EffectContents::Steps { textures, steps },
            };
            let image = Rc::new(EffectImage {
                texture: description,
                contents,
            });
            self.fresh.push(Fresh {
                id,
                definition: definition.into(),
                dependencies,
                texture_bytes: total_texture_bytes,
                step_count,
                cost: (start.len() - reader.rest.len()) as u64 + texture_bytes,
                image: image.clone(),
            });
            image
        });
        self.ids.push(id);
        self.decoded.push(image);
        Some(())
    }
}

fn decode_with(
    bytes: &[u8],
    cache: &Cache,
    decoded: &mut Vec<Rc<EffectImage>>,
    ids: &mut Vec<u64>,
    fresh: &mut Vec<Fresh>,
) -> Option<BackdropEffect> {
    let mut reader = Reader { rest: bytes };
    let [
        magic,
        x,
        y,
        width,
        height,
        texture_count,
        image_count,
        step_count,
    ] = reader.words()?;
    if magic != MAGIC {
        return None;
    }
    let area = bounds([
        f32::from_bits(x),
        f32::from_bits(y),
        f32::from_bits(width),
        f32::from_bits(height),
    ])?;
    if !(area.size.width.0 > 0.
        && area.size.width.0 <= MAX_SIDE as f32
        && area.size.height.0 > 0.
        && area.size.height.0 <= MAX_SIDE as f32)
    {
        return None;
    }
    let texture_count = reader.fits(texture_count as usize, MAX_TEXTURES, TEXTURE_BYTES)?;
    let image_count = reader.fits(image_count as usize, MAX_IMAGES, IMAGE_BYTES)?;
    let step_count = reader.fits(step_count as usize, MAX_STEPS, STEP_BYTES)?;
    let mut budget = Budget::default();
    let textures = textures(&mut reader, texture_count, &mut budget)?;
    if image_count > 0 {
        decoded.reserve(image_count);
        ids.reserve(image_count);
        let mut images = Images {
            cache,
            decoded,
            ids,
            fresh,
            id_table: (image_count > 8).then_some([u8::MAX; MAX_IMAGES * 2]),
        };
        for _ in 0..image_count {
            images.read(&mut reader, &mut budget)?;
        }
    }
    let scope = Scope {
        textures: &textures,
        images: decoded,
        image: None,
    };
    let mut unused_slots = 0u64;
    let steps = steps(
        &mut reader,
        step_count,
        &scope,
        &mut budget,
        &mut unused_slots,
    )?;
    if !reader.rest.is_empty() {
        return None;
    }
    Some(BackdropEffect {
        bounds: area,
        textures,
        steps,
    })
}

pub fn decode(bytes: &[u8], cache: &mut Cache) -> Option<BackdropEffect> {
    if bytes.len() > MAX_BYTES {
        return None;
    }
    let (mut decoded, mut ids, mut fresh) = cache.take_scratch();
    let result = decode_with(bytes, cache, &mut decoded, &mut ids, &mut fresh);
    if result.is_some() {
        cache.commit(&ids, &mut fresh);
    }
    cache.restore_scratch(decoded, ids, fresh, MAX_IMAGES);
    result
}

#[cfg(test)]
mod tests {
    use super::*;

    fn push_words(out: &mut Vec<u8>, words: &[u32]) {
        for &w in words {
            out.extend_from_slice(&w.to_le_bytes());
        }
    }

    fn push_floats(out: &mut Vec<u8>, values: &[f32]) {
        for &v in values {
            out.extend_from_slice(&v.to_bits().to_le_bytes());
        }
    }

    fn push_uniform(out: &mut Vec<u8>, count: u32) {
        push_words(out, &[5, count]);
        out.resize(out.len() + count as usize * 4, 0);
    }

    fn push_compute(
        out: &mut Vec<u8>,
        entry: [u32; 2],
        target: [u32; 3],
        wg: [u32; 2],
        bindings: &[Vec<u8>],
    ) {
        push_words(
            out,
            &[
                0,
                entry[0],
                entry[1],
                target[0],
                target[1],
                target[2],
                wg[0],
                wg[1],
                bindings.len() as u32,
            ],
        );
        for b in bindings {
            out.extend_from_slice(b);
        }
    }

    fn push_clear_image(out: &mut Vec<u8>, id: u32, side: u32, step_count: u32) {
        push_words(out, &[id, 0, side, side, 1, 1, 1, 0, step_count]);
        for _ in 0..step_count {
            let mut u = Vec::new();
            push_uniform(&mut u, 16);
            push_compute(
                out,
                [6, 18],
                [2, 0, 0],
                [1, 1],
                &[u, 7u32.to_le_bytes().to_vec()],
            );
        }
    }

    fn push_border_image(out: &mut Vec<u8>, id: u32, dep_slot: u32) {
        push_words(out, &[id, 0, 8, 8, 1, 1, 1, 0, 1]);
        let mut u = Vec::new();
        push_uniform(&mut u, 16);
        let mut dep = Vec::new();
        push_words(&mut dep, &[3, dep_slot]);
        push_compute(
            out,
            [6, 20],
            [2, 0, 0],
            [1, 1],
            &[u, 7u32.to_le_bytes().to_vec(), dep],
        );
    }

    fn push_draw_image(out: &mut Vec<u8>, slot: u32) {
        push_words(out, &[1, 7, 22, 0, 0, 0, 1, 0, 3, 1]);
        push_floats(out, &[0., 0., 8., 8.]);
        push_words(out, &[3, 0, 3, slot]);
        push_uniform(out, 4);
    }

    fn dependency_program(pixel_value: u8) -> Vec<u8> {
        let mut out = Vec::new();
        push_words(&mut out, &[MAGIC]);
        push_floats(&mut out, &[0., 0., 64., 64.]);
        push_words(&mut out, &[0, 4, 3]);
        push_words(&mut out, &[10, 0, 2, 3, 3, 1, 0, 6]);
        out.extend_from_slice(&[pixel_value, 2, 3, 4, 5, 6, 0, 0]);
        push_clear_image(&mut out, 20, 8, 2);
        push_border_image(&mut out, 30, 0);
        push_border_image(&mut out, 40, 2);
        push_draw_image(&mut out, 1);
        push_draw_image(&mut out, 2);
        push_draw_image(&mut out, 3);
        out
    }

    fn step_image(effect: &BackdropEffect, index: usize) -> Rc<EffectImage> {
        match &effect.steps[index].bindings()[1] {
            EffectBinding::Image(image) => image.clone(),
            _ => panic!("expected image binding"),
        }
    }

    #[test]
    fn cached_steps_fast_path_reuses_images_scratch_and_invalidates_on_dependency_change() {
        let mut cache = Cache::default();
        let first_bytes = dependency_program(1);
        let first = decode(&first_bytes, &mut cache).unwrap();
        let caps_after_first = cache.scratch_capacities();
        assert!(caps_after_first.0 >= 4 && caps_after_first.1 >= 4 && caps_after_first.2 >= 4);
        assert!(caps_after_first.0 <= MAX_IMAGES && caps_after_first.1 <= MAX_IMAGES);

        let second = decode(&first_bytes, &mut cache).unwrap();
        assert_eq!(cache.scratch_capacities(), caps_after_first);
        assert!(Rc::ptr_eq(&step_image(&first, 0), &step_image(&second, 0)));
        assert!(Rc::ptr_eq(&step_image(&first, 1), &step_image(&second, 1)));
        assert!(Rc::ptr_eq(&step_image(&first, 2), &step_image(&second, 2)));

        let mut trailing = first_bytes.clone();
        trailing.push(0);
        assert!(decode(&trailing, &mut cache).is_none());
        assert_eq!(cache.scratch_capacities(), caps_after_first);

        let changed = decode(&dependency_program(9), &mut cache).unwrap();
        assert!(Rc::ptr_eq(&step_image(&first, 0), &step_image(&changed, 0)));
        assert!(!Rc::ptr_eq(
            &step_image(&first, 1),
            &step_image(&changed, 1)
        ));
        assert!(!Rc::ptr_eq(
            &step_image(&first, 2),
            &step_image(&changed, 2)
        ));

        let rebuilt = decode(&dependency_program(9), &mut cache).unwrap();
        assert!(Rc::ptr_eq(
            &step_image(&changed, 1),
            &step_image(&rebuilt, 1)
        ));
        assert!(Rc::ptr_eq(
            &step_image(&changed, 2),
            &step_image(&rebuilt, 2)
        ));
    }

    #[test]
    fn cached_steps_fast_path_enforces_texture_and_step_budgets() {
        let mut cache = Cache::default();
        let mut many_steps = Vec::new();
        push_words(&mut many_steps, &[MAGIC]);
        push_floats(&mut many_steps, &[0., 0., 64., 64.]);
        push_words(&mut many_steps, &[0, 4, 0]);
        for id in 1..=4 {
            push_clear_image(&mut many_steps, id, 8, MAX_STEPS as u32);
        }
        assert!(decode(&many_steps, &mut cache).is_some());
        assert!(decode(&many_steps, &mut cache).is_some());

        let mut over_steps = Vec::new();
        push_words(&mut over_steps, &[MAGIC]);
        push_floats(&mut over_steps, &[0., 0., 64., 64.]);
        push_words(&mut over_steps, &[0, 4, 1]);
        for id in 1..=4 {
            push_clear_image(&mut over_steps, id, 8, MAX_STEPS as u32);
        }
        push_draw_image(&mut over_steps, 0);
        assert!(decode(&over_steps, &mut cache).is_none());

        let mut tex_cache = Cache::default();
        let mut big_image = Vec::new();
        push_words(&mut big_image, &[MAGIC]);
        push_floats(&mut big_image, &[0., 0., 64., 64.]);
        push_words(&mut big_image, &[0, 1, 0]);
        push_words(&mut big_image, &[50, 0, 8192, 8192, 1, 1, 1, 2]);
        push_words(&mut big_image, &[8192, 8192, 1, 1, 8192, 8192, 1, 1, 0]);
        assert!(decode(&big_image, &mut tex_cache).is_none());

        let mut medium_image = Vec::new();
        push_words(&mut medium_image, &[MAGIC]);
        push_floats(&mut medium_image, &[0., 0., 64., 64.]);
        push_words(&mut medium_image, &[0, 1, 0]);
        push_words(&mut medium_image, &[51, 0, 4096, 4096, 1, 1, 1, 1]);
        push_words(&mut medium_image, &[4096, 4096, 1, 1, 0]);
        assert!(decode(&medium_image, &mut tex_cache).is_some());

        let mut exact_textures = Vec::new();
        push_words(&mut exact_textures, &[MAGIC]);
        push_floats(&mut exact_textures, &[0., 0., 64., 64.]);
        push_words(&mut exact_textures, &[6, 1, 0]);
        for _ in 0..6 {
            push_words(&mut exact_textures, &[4096, 4096, 1, 1]);
        }
        push_words(&mut exact_textures, &[51, 0, 4096, 4096, 1, 1, 1, 1]);
        push_words(&mut exact_textures, &[4096, 4096, 1, 1, 0]);
        assert!(decode(&exact_textures, &mut tex_cache).is_some());

        let mut over_textures = Vec::new();
        push_words(&mut over_textures, &[MAGIC]);
        push_floats(&mut over_textures, &[0., 0., 64., 64.]);
        push_words(&mut over_textures, &[7, 1, 0]);
        for _ in 0..7 {
            push_words(&mut over_textures, &[4096, 4096, 1, 1]);
        }
        push_words(&mut over_textures, &[51, 0, 4096, 4096, 1, 1, 1, 1]);
        push_words(&mut over_textures, &[4096, 4096, 1, 1, 0]);
        assert!(decode(&over_textures, &mut tex_cache).is_none());
    }
}
