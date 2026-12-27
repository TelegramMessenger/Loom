use super::*;
use loom_terrain_particles::Vertex;

const VERTICES: usize = 65_536;
const INDICES: usize = 196_608;
const VALUES: usize = INDICES * 4;

struct Geometry {
    positions: Vec<f32>,
    normals: Option<Vec<f32>>,
    colors: Option<Vec<f32>>,
    indices: Option<Vec<u32>>,
}

impl Geometry {
    fn packed(text: &str) -> Option<Self> {
        let encoded = text.strip_prefix("loom.mesh1:")?;
        if encoded.len() > (16 + 4 * (VERTICES * 10 + INDICES)).div_ceil(3) * 4 {
            return None;
        }
        let bytes = loom_wire_bytes::decode_base64(encoded.as_bytes())?;
        if bytes.len() % 4 != 0 {
            return None;
        }
        let mut words = bytes
            .chunks_exact(4)
            .map(|w| u32::from_le_bytes([w[0], w[1], w[2], w[3]]));
        let mut sizes = [None; 4];
        let mut total = 0;
        for (size, limit) in
            sizes
                .iter_mut()
                .zip([VERTICES * 3, VERTICES * 3, VERTICES * 4, INDICES])
        {
            let word = words.next()?;
            if word != u32::MAX {
                let n = word as usize;
                if n > limit {
                    return None;
                }
                total += n;
                *size = Some(n);
            }
        }
        if total != words.len() {
            return None;
        }
        let mut floats = |n| {
            words
                .by_ref()
                .take(n)
                .map(f32::from_bits)
                .collect::<Vec<_>>()
        };
        let positions = floats(sizes[0]?);
        let normals = sizes[1].map(&mut floats);
        let colors = sizes[2].map(floats);
        if !positions
            .iter()
            .chain(normals.iter().flatten())
            .chain(colors.iter().flatten())
            .all(|x| x.abs() <= 1e6)
        {
            return None;
        }
        Some(Self {
            positions,
            normals,
            colors,
            indices: sizes[3].map(|_| words.collect()),
        })
    }

    fn record(r: Record<'_>) -> Option<Self> {
        let floats = |name| -> Option<Vec<f32>> {
            let list = r.list(name)?;
            if list.len() > VALUES {
                return None;
            }
            list.iter()
                .map(|v| {
                    r.values
                        .double(*v)
                        .filter(|d| d.abs() <= 1e6)
                        .map(|d| d as f32)
                })
                .collect()
        };
        let indices = if let Some(list) = r.list("indices") {
            if list.len() > INDICES {
                return None;
            }
            Some(
                list.iter()
                    .map(|v| u32::try_from(r.values.integer(*v)?).ok())
                    .collect::<Option<_>>()?,
            )
        } else {
            None
        };
        Some(Self {
            positions: floats("positions")?,
            normals: floats("normals"),
            colors: floats("colors"),
            indices,
        })
    }

    fn mesh(self) -> Option<Mesh> {
        let count = self.positions.len() / 3;
        if count == 0
            || count > VERTICES
            || self.positions.len() != count * 3
            || self.normals.as_ref().is_some_and(|n| n.len() != count * 3)
            || self.colors.as_ref().is_some_and(|c| c.len() != count * 4)
        {
            return None;
        }
        let indices = self.indices.unwrap_or_else(|| (0..count as u32).collect());
        if indices.is_empty()
            || indices.len() > INDICES
            || indices.len() % 3 != 0
            || indices.iter().any(|&i| i as usize >= count)
        {
            return None;
        }
        let xyz = |a: &[f32], i: usize| [a[3 * i], a[3 * i + 1], a[3 * i + 2]];
        let point = |i| xyz(&self.positions, i);
        let normals = self.normals.unwrap_or_else(|| {
            let mut smooth = vec![0.; count * 3];
            for tri in indices.chunks_exact(3) {
                let [a, b, c] = [tri[0], tri[1], tri[2]].map(|i| i as usize);
                let n = cross(sub(point(b), point(a)), sub(point(c), point(a)));
                for i in [a, b, c] {
                    for j in 0..3 {
                        smooth[i * 3 + j] += n[j];
                    }
                }
            }
            smooth
        });
        let vertices = normals
            .chunks_exact(3)
            .enumerate()
            .map(|(i, n)| {
                let len = (n[0] * n[0] + n[1] * n[1] + n[2] * n[2]).sqrt();
                let normal = if len > 0. {
                    [n[0] / len, n[1] / len, n[2] / len]
                } else {
                    [0., 1., 0.]
                };
                let color = self.colors.as_ref().map_or(u32::MAX, |c| {
                    u32::from_le_bytes(std::array::from_fn(|j| {
                        (c[i * 4 + j].clamp(0., 1.) * 255.).round() as u8
                    }))
                });
                Vertex::new(point(i), normal, color)
            })
            .collect();
        let mut mesh = Mesh {
            vertices,
            indices,
            ..Default::default()
        };
        mesh.compute_bounds();
        mesh.is_valid_for_upload().then_some(mesh)
    }
}

pub(super) fn custom(r: Record<'_>) -> Option<Mesh> {
    match r.get("geometry")? {
        Value::String(id) => Geometry::packed(r.values.string(id).ok()?)?,
        v @ Value::Record(_) => Geometry::record(Record::new(r.values, v))?,
        _ => return None,
    }
    .mesh()
}
