use super::legend::{CARD_HEIGHT, ERROR_HEIGHT, Legend};
use crate::access::named;
use crate::model::Value;
use crate::operations::character_count;
use crate::values::{Error, Result, Values};

const SERIES_LIMIT: usize = 256;
const BASE_DEPTH: usize = 32;
const PLACEHOLDER_LETTERS: u32 = 6;
const WAVE_MOTIONS: [(f64, f64); 3] = [(1.7, 1.0), (1.5, 0.55), (1.3, 0.0)];
const WAVE_SHADOW: f64 = 2.0 + 3.0 * 6.0 + 1.0 * 0.5;
const DISC_CENTRE: f64 = 0.45;

pub fn legend(values: Values<'_>, series: Value) -> Result<Legend> {
    let mut letters = Vec::new();
    if let Value::List(range) = series {
        for (index, &item) in values.list(range)?.iter().take(SERIES_LIMIT).enumerate() {
            if !matches!(item, Value::Record(_)) {
                continue;
            }
            let mut name = None;
            for key in ["name", "title", "id"] {
                if name.is_none()
                    && let Some(Value::String(found)) = named(values, item, key)?
                {
                    name = Some(character_count(values.string(found)?)?);
                }
            }
            let count = name.unwrap_or(2 + (index.max(1).ilog10() as i64));
            letters.push(u32::try_from(count).map_err(|_| Error::Limit("legend title"))?);
        }
    }
    Ok(Legend { above: 0.0, letters })
}

#[derive(Default)]
struct Stage {
    still: bool,
    failed: bool,
    loading: bool,
    series: usize,
}

fn stage(values: Values<'_>, options: Value, depth: usize) -> Result<Stage> {
    if depth > BASE_DEPTH {
        return Err(Error::Limit("chart options depth"));
    }
    let mut found = match named(values, options, "_base")? {
        Some(base) => stage(values, base, depth + 1)?,
        None => Stage::default(),
    };
    if let Some(Value::String(error)) = named(values, options, "error")? {
        found.failed = !values.string(error)?.is_empty();
    }
    if let Some(animated) = named(values, options, "animated")? {
        found.still = !values.truth(animated)?;
    }
    if let Some(loading) = named(values, options, "loading")? {
        found.loading = values.truth(loading)?;
    }
    if let Some(count) = named(values, options, "skeletonSeries")?.and_then(|v| values.integer(v)) {
        found.series = count.clamp(0, SERIES_LIMIT as i64) as usize;
    }
    Ok(found)
}

pub fn placeholder(values: Values<'_>, options: Value) -> Result<(Option<Legend>, Option<bool>)> {
    let found = stage(values, options, 0)?;
    let legend = if found.failed {
        Some(Legend {
            above: ERROR_HEIGHT,
            letters: Vec::new(),
        })
    } else if found.loading {
        Some(Legend {
            above: CARD_HEIGHT,
            letters: vec![PLACEHOLDER_LETTERS; found.series],
        })
    } else {
        None
    };
    Ok((legend, (found.loading && !found.failed).then_some(!found.still)))
}

pub fn wave(values: Values<'_>, spec: Value) -> Result<(f64, bool)> {
    let field = |name| -> Result<Option<f64>> {
        let found = named(values, spec, name)?.and_then(|v| values.double(v));
        Ok(found.filter(|v| v.is_finite()))
    };
    let number = |name, fallback: f64, low: f64, high: f64| -> Result<f64> {
        Ok(field(name)?.map_or(fallback, |v| v.clamp(low, high)))
    };
    if let Some(disc) = field("disc")?.filter(|v| *v > 0.0) {
        let root = 5.0f64.sqrt();
        let far = 0.45 * (1.0 + root) * (1.0 + root) / 4.0;
        let reach = disc.min(1024.0) / DISC_CENTRE * far * 1.05;
        return Ok((2.0 * (reach / 2.0 + WAVE_SHADOW).ceil(), true));
    }
    let crests = number("crests", 3.0, 1.0, 3.0)? as usize;
    let motions = &WAVE_MOTIONS[3 - crests..];
    let most = |of: fn(&(f64, f64)) -> f64| motions.iter().map(of).fold(0.0, f64::max);
    let amplitude = number("amplitude", 20.0, 0.01, 1024.0)?;
    let travel = number("travel", 16.0, 0.0, 1024.0)?;
    let deepest = amplitude * most(|m| m.0) * 0.25 * 1.3 + travel * most(|m| m.1);
    Ok((number("rest", 35.0, 1.0, 1024.0)? + (deepest + WAVE_SHADOW).ceil(), false))
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::binary::Constants;
    use crate::values::Arena;

    fn record(arena: &mut Arena, fields: &[(&str, Value)]) -> Value {
        let mut names = Vec::new();
        for (name, _) in fields {
            let Value::String(id) = arena.string((*name).to_owned()).unwrap() else {
                unreachable!()
            };
            names.push(id);
        }
        let values: Vec<Value> = fields.iter().map(|f| f.1).collect();
        arena.record(&Constants::default(), &names, &values).unwrap()
    }

    #[test]
    fn wave_heights_match_swift() {
        let constants = Constants::default();
        let mut arena = Arena::default();
        let two = record(&mut arena, &[("crests", Value::Int(2)), ("rest", Value::Double(1.0))]);
        let disc = record(&mut arena, &[("disc", Value::Int(100))]);
        let values = Values {
            constants: &constants,
            arena: &arena,
        };
        assert_eq!(wave(values, Value::Null).unwrap(), (83.0, false));
        assert_eq!(wave(values, two).unwrap(), (41.0, false));
        assert_eq!(wave(values, disc).unwrap(), (316.0, true));
    }
}
