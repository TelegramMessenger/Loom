use super::{Arg, ArgValue, Ast, Codegen, Location, Result, Scope, Value, error, voxels};

fn number(v: &Value, low: f64, high: f64, integral: bool) -> bool {
    v.as_double().is_some_and(|n| (low..=high).contains(&n) && (!integral || n.round() == n))
}

fn elevation(v: &Value) -> bool {
    number(v, -1024., 1024., false)
}

impl Codegen<'_> {
    fn terrain_height(
        &mut self,
        expression: &Ast,
        scope: &Scope,
        loc: Location,
        cap: usize,
    ) -> Result<Option<[usize; 2]>> {
        let failure = |s| error(s, Some(loc));
        let literals;
        let params = if let Ast::Record(v) = expression {
            v
        } else if let Some(v) = self.constant(expression, scope)? {
            let Value::Record(fields) = v else {
                return Err(failure("Terrain height takes .noise(...), .flat(h) or .grid(rows)"));
            };
            literals = fields.iter().map(|(name, v)| (name.to_string(), Ast::Literal(v.clone()))).collect();
            &literals
        } else {
            return Ok(None);
        };
        let (_, e) =
            params.iter().find(|(name, _)| name == "case").ok_or_else(|| failure("Terrain height needs a source"))?;
        let Some(kind) = self.constant(e, scope)? else { return Ok(None) };
        let kind = kind.as_str().unwrap_or("");
        let labels: &[&str] = if kind == "noise" { &["seed", "amplitude", "scale", "octaves"] } else { &["_0"] };
        let mut seen = std::collections::HashSet::new();
        if !matches!(kind, "flat" | "noise" | "grid")
            || (kind != "noise" && params.len() != 2)
            || !params.iter().all(|(k, _)| (k == "case" || labels.contains(&k.as_str())) && seen.insert(k.as_str()))
        {
            return Err(failure(
                "Terrain height takes .noise(seed:, amplitude:, scale:, octaves:), .flat(h) or .grid(rows)",
            ));
        }
        for (name, e) in params.iter().filter(|(k, _)| k != "case") {
            let Some(v) = self.constant(e, scope)? else {
                if kind == "grid"
                    && let Ast::List(rows) = e
                {
                    if !(2..=cap + 1).contains(&rows.len()) {
                        return Err(failure("Terrain grid exceeds its row limit"));
                    }
                    let mut columns = None;
                    for row in rows {
                        let Ast::List(cells) = row else { continue };
                        if !(2..=cap + 1).contains(&cells.len()) || columns.is_some_and(|n| n != cells.len()) {
                            return Err(failure("Terrain grid needs rectangular rows within its column limit"));
                        }
                        columns = Some(cells.len());
                        for cell in cells {
                            if self.constant(cell, scope)?.as_ref().is_some_and(|v| !elevation(v)) {
                                return Err(failure("Terrain grid height is out of range"));
                            }
                        }
                    }
                    return Ok(columns.map(|n| [n - 1, rows.len() - 1]));
                }
                continue;
            };
            let valid = match name.as_str() {
                "seed" => number(&v, i32::MIN as f64, i32::MAX as f64, true),
                "amplitude" => number(&v, 0., 1024., false),
                "scale" => number(&v, 0.01, 65536., false),
                "octaves" => number(&v, 1., 8., true),
                "_0" if kind == "grid" => {
                    if let Some(rows) = v.as_list()
                        && (2..=cap + 1).contains(&rows.len())
                        && let Some(first) = rows[0].as_list()
                        && (2..=cap + 1).contains(&first.len())
                        && rows.iter().all(|r| {
                            r.as_list().is_some_and(|cells| cells.len() == first.len() && cells.iter().all(elevation))
                        })
                    {
                        return Ok(Some([first.len() - 1, rows.len() - 1]));
                    }
                    return Err(error(
                        format!(
                            "Terrain grid needs rectangular rows of finite heights with 2…{} samples per side",
                            cap + 1
                        ),
                        Some(loc),
                    ));
                }
                _ => elevation(&v),
            };
            if !valid {
                return Err(error(format!("Terrain {kind} argument {name} is out of range"), Some(loc)));
            }
        }
        Ok(None)
    }

    pub(super) fn terrain(&mut self, args: &[Arg], scope: &Scope, call: Location) -> Result<Ast> {
        let cap = 128usize << self.trust as usize;
        let mut fields = Vec::new();
        let (mut size, mut grid) = (None, None);
        for arg in args {
            let loc = arg.loc.unwrap_or(call);
            let failure = |s| error(s, Some(loc));
            let key = arg.label.as_deref().unwrap_or("");
            let ArgValue::Expr(e) = &arg.value else { return Err(failure(ARGUMENTS)) };
            if !matches!(key, "size" | "cell" | "height" | "style" | "step" | "colors" | "steep")
                || fields.iter().any(|(k, _)| k == key)
            {
                return Err(failure(ARGUMENTS));
            }
            fields.push((key.to_owned(), e.clone()));
            if key == "height" {
                grid = self.terrain_height(e, scope, loc, cap)?;
                continue;
            }
            let Some(v) = self.constant(e, scope)? else {
                if let Ast::List(items) = e {
                    if key == "colors" {
                        if items.len() > 16 {
                            return Err(failure("Terrain takes at most 16 colour stops"));
                        }
                        for item in items {
                            let Ast::List(pair) = item else { continue };
                            let [h, c] = pair.as_slice() else {
                                return Err(failure("Terrain color stops are [height, hex color] pairs"));
                            };
                            if self.constant(h, scope)?.as_ref().is_some_and(|v| !elevation(v)) {
                                return Err(failure("Terrain color stop height is out of range"));
                            }
                            if self.constant(c, scope)?.as_ref().is_some_and(|v| voxels::color(v).is_none()) {
                                return Err(failure("Terrain color stop needs a hex color"));
                            }
                        }
                    } else if key == "size" {
                        if items.len() != 2 {
                            return Err(failure("Terrain size is [xCells, zCells]"));
                        }
                        for v in items {
                            if self.constant(v, scope)?.as_ref().is_some_and(|v| !number(v, 1., cap as f64, true)) {
                                return Err(failure("Terrain size exceeds the cell limit"));
                            }
                        }
                    }
                }
                continue;
            };
            match key {
                "size" => {
                    let dims = v
                        .as_list()
                        .filter(|a| a.len() == 2 && a.iter().all(|n| number(n, 1., cap as f64, true)))
                        .ok_or_else(|| {
                            error(
                                format!(
                                    "Terrain size is [xCells, zCells], each 1…{cap} at {} trust",
                                    self.trust.name()
                                ),
                                Some(loc),
                            )
                        })?;
                    size = Some(dims.iter().filter_map(Value::as_int).map(|n| n as usize).collect::<Vec<_>>());
                }
                "cell" | "step" if !number(&v, 0.01, 100., false) => {
                    return Err(error(format!("Terrain {key} must be 0.01…100"), Some(loc)));
                }
                "style" if !matches!(v.as_str(), Some("smooth" | "blocks")) => {
                    return Err(failure("Terrain style is .smooth or .blocks"));
                }
                "steep" if voxels::color(&v).is_none() => return Err(failure("Terrain steep takes a hex color")),
                "colors"
                    if !v.as_list().is_some_and(|s| {
                        s.len() <= 16
                            && s.iter().all(
                                |v| matches!(v.as_list(),Some([h,c]) if elevation(h) && voxels::color(c).is_some()),
                            )
                    }) =>
                {
                    return Err(failure("Terrain colors takes up to 16 [height, hex color] pairs"));
                }
                _ => {}
            }
        }
        if let (Some(size), Some(grid)) = (size, grid)
            && size != grid
        {
            return Err(error("Terrain grid needs one more sample than cells on each axis", Some(call)));
        }
        Ok(Ast::Record(fields))
    }
}

const ARGUMENTS: &str = "Terrain takes size:, cell:, height:, style:, step:, colors: and steep: once each";
