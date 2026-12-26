use super::*;

pub(super) fn float(v: f32) -> String {
    if !v.is_finite() {
        return if v.is_nan() {
            "nan.0f"
        } else if v.is_sign_negative() {
            "-inf.0f"
        } else {
            "inf.0f"
        }
        .into();
    }
    let short = format!("{v:e}");
    let (mantissa, e) = short.split_once('e').unwrap_or((&short, "0"));
    let digits = mantissa.split_once('.').map_or(0, |(_, frac)| frac.len());
    let exponent = e.parse::<i32>().unwrap_or(0);
    if exponent >= -4 && v.abs() <= 16777216. {
        let places = digits as i32 - exponent;
        if places <= 0 { format!("{v:.1}f") } else { format!("{v:.prec$}f", prec = places as usize) }
    } else {
        let rounded = format!("{v:.digits$e}");
        let (m, _) = rounded.split_once('e').unwrap_or((mantissa, e));
        format!("{m}e{exponent:+03}f")
    }
}

impl Emitter<'_> {
    fn type_of(&self, e: &Expr) -> Type {
        self.program.type_of(e, self.index).unwrap_or(Type::FLOAT)
    }
    pub(super) fn swizzle(&mut self, c: &[u8]) -> fmt::Result {
        self.write_char('.')?;
        for &i in c {
            self.write_char(component(i))?
        }
        Ok(())
    }
    pub(super) fn subscript(&mut self, e: &Expr, n: usize) -> fmt::Result {
        let suffix = self.suffix();
        match e {
            Expr::Int(x) if *x >= 0 && (*x as usize) < n => write!(self, "[{x}]"),
            Expr::Uint(x) if (*x as usize) < n => write!(self, "[{x}]"),
            _ => {
                let t = if self.wgsl() { "i32" } else { "int" };
                write!(self, "[clamp({t}(")?;
                self.expr(e)?;
                write!(self, "), 0{suffix}, {}{suffix})]", n - 1)
            }
        }
    }
    pub(super) fn args(&mut self, args: &[Expr]) -> fmt::Result {
        for (i, e) in args.iter().enumerate() {
            if i > 0 {
                self.write_str(", ")?
            }
            self.expr(e)?
        }
        Ok(())
    }
    fn input(&mut self, i: Input) -> fmt::Result {
        let wgsl = self.wgsl();
        match i {
            Input::Position => self.write_str(if wgsl { "loom_position" } else { "position" }),
            Input::Color => self.write_str(if wgsl { "loom_color" } else { "float4(color)" }),
            _ => {
                let name = i.name();
                if let Some((object, field)) =
                    ["instance", "surface"].into_iter().find_map(|k| name.strip_prefix(k).map(|v| (k, v)))
                {
                    if wgsl {
                        self.write_str("loom_")?
                    }
                    let field = match field {
                        "UV" => "uv".into(),
                        _ => format!("{}{}", field[..1].to_ascii_lowercase(), &field[1..]),
                    };
                    write!(self, "{object}.{field}")
                } else {
                    write!(self, "u.{name}")
                }
            }
        }
    }
    pub(super) fn expr(&mut self, e: &Expr) -> fmt::Result {
        match e {
            Expr::Float(v) => self.write_str(&float(*v)),
            Expr::Int(i32::MIN) => self.write_str(if self.wgsl() { "i32(-2147483648)" } else { "(-2147483647 - 1)" }),
            Expr::Int(i) => {
                let s = self.suffix();
                write!(self, "{i}{s}")
            }
            Expr::Uint(i) => write!(self, "{i}u"),
            Expr::Bool(v) => write!(self, "{v}"),
            Expr::Local(i) => write!(self, "v{i}"),
            Expr::Global(i) => self.symbol('g', *i),
            Expr::Input(i) => self.input(*i),
            Expr::Argument(i) => {
                self.write_str("u.args")?;
                self.subscript(i, 8)
            }
            Expr::Unary(op, a) => {
                self.write_str(match op {
                    Unary::Negate => "(-",
                    Unary::Not => "(!",
                    Unary::BitNot => "(~",
                })?;
                self.expr(a)?;
                self.write_char(')')
            }
            Expr::Binary(op, a, b) => self.binary(*op, a, b),
            Expr::Select(c, a, b) => {
                if self.wgsl() {
                    self.write_str("select(")?;
                    self.expr(b)?;
                    self.write_str(", ")?;
                    self.expr(a)?;
                    self.write_str(", ")?;
                    self.expr(c)?;
                } else {
                    self.write_char('(')?;
                    self.expr(c)?;
                    self.write_str(" ? ")?;
                    self.expr(a)?;
                    self.write_str(" : ")?;
                    self.expr(b)?;
                }
                self.write_char(')')
            }
            Expr::Call(i, args) => {
                self.symbol('f', *i)?;
                self.write_char('(')?;
                self.args(args)?;
                if !self.wgsl() {
                    if !args.is_empty() {
                        self.write_str(", ")?
                    }
                    self.write_str(self.handles().1)?
                }
                self.write_char(')')
            }
            Expr::Intrinsic(k, args) => self.intrinsic(*k, args),
            Expr::Construct(t, args) => {
                self.write_str(&self.ty(*t))?;
                self.write_char('(')?;
                if self.wgsl() && t.is_matrix() && args.len() == 1 {
                    for i in 0..t.components() {
                        if i != 0 {
                            self.write_str(", ")?
                        }
                        if i % (t.size as usize + 1) == 0 { self.expr(&args[0])? } else { self.write_str("0.0f")? }
                    }
                } else {
                    self.args(args)?
                }
                self.write_char(')')
            }
            Expr::Convert(s, a) => {
                self.write_str(&self.ty(Type { scalar: *s, ..self.type_of(a) }))?;
                self.write_char('(')?;
                self.expr(a)?;
                self.write_char(')')
            }
            Expr::Swizzle(a, c) => {
                self.expr(a)?;
                self.swizzle(c)
            }
            Expr::Index(a, i) => {
                self.expr(a)?;
                self.subscript(i, self.type_of(a).len_for_index())
            }
            Expr::Sample(tex, uv, lod) => self.sample(*tex, uv, lod.as_deref()),
        }
    }
    fn symbol(&mut self, letter: char, i: usize) -> fmt::Result {
        if self.out.len() + self.prefix.len() > MAX_SOURCE {
            return Err(fmt::Error);
        }
        self.out.push_str(&self.prefix);
        write!(self, "{letter}{i}")
    }
    fn binary(&mut self, op: Binary, a: &Expr, b: &Expr) -> fmt::Result {
        self.write_char('(')?;
        self.expr(a)?;
        write!(self, " {} ", op.name())?;
        match op {
            Binary::Divide | Binary::Remainder if !self.wgsl() && self.type_of(b).is_integer() => {
                let ty = self.ty(self.type_of(b));
                self.write_str("select(")?;
                self.expr(b)?;
                write!(self, ", {ty}(1), ")?;
                self.expr(b)?;
                write!(self, " == {ty}(0))")?
            }
            Binary::ShiftLeft | Binary::ShiftRight => {
                let t = self.type_of(b);
                self.write_char('(')?;
                if self.wgsl() {
                    let ty = self.ty(Type { scalar: Scalar::Uint, ..t });
                    write!(self, "{ty}(")?;
                    self.expr(b)?;
                    if t.size > 1 { write!(self, ") & {ty}(31u))")? } else { self.write_str(") & 31u)")? }
                } else {
                    self.expr(b)?;
                    let ty = self.ty(t);
                    write!(self, " & {ty}(31))")?
                }
            }
            _ => self.expr(b)?,
        }
        self.write_char(')')
    }
    fn intrinsic(&mut self, k: Intrinsic, args: &[Expr]) -> fmt::Result {
        use Intrinsic::*;
        let name = match (self.wgsl(), k) {
            (true, Rsqrt) => "inverseSqrt",
            (true, Dfdx) => "dpdx",
            (true, Dfdy) => "dpdy",
            (true, Faceforward) => "faceForward",
            (true, Round) => {
                self.write_str("(sign(")?;
                self.expr(&args[0])?;
                self.write_str(") * floor(abs(")?;
                self.expr(&args[0])?;
                return self.write_str(") + 0.5f))");
            }
            (false, Radians | Degrees) => {
                self.write_char('(')?;
                self.expr(&args[0])?;
                return self.write_str(if k == Radians { " * 0.017453292f)" } else { " * 57.29578f)" });
            }
            (_, Mod) | (true, Fmod) => {
                self.write_char('(')?;
                self.expr(&args[0])?;
                self.write_str(" - ")?;
                self.expr(&args[1])?;
                self.write_str(if k == Mod { " * floor(" } else { " * trunc(" })?;
                self.expr(&args[0])?;
                self.write_str(" / ")?;
                self.expr(&args[1])?;
                return self.write_str("))");
            }
            _ => k.name(),
        };
        write!(self, "{name}(")?;
        self.args(args)?;
        self.write_char(')')
    }
    fn sample(&mut self, tex: Image, uv: &Expr, lod: Option<&Expr>) -> fmt::Result {
        let end = if self.wgsl() {
            match tex {
                Image::Input0 | Image::Input1 => {
                    self.write_str(if lod.is_some() { "textureSampleLevel(" } else { "textureSample(" })?;
                    self.write_str(if tex == Image::Input0 {
                        "loom_first, loom_sampler0, "
                    } else {
                        "loom_second, loom_sampler1, "
                    })?;
                    ")"
                }
                Image::Source => {
                    self.write_str("loom_pixel(loom_source, ")?;
                    ", u.sourceScale)"
                }
                Image::Layer => {
                    self.write_str("loom_pixel(loom_content, ")?;
                    ", u.contentScale)"
                }
            }
        } else {
            self.write_str(match tex {
                Image::Input0 => "float4(inputs.sample0(",
                Image::Input1 => "float4(inputs.sample1(",
                Image::Layer => "float4(layer.sample(",
                Image::Source => "float4(inputs.source(",
            })?;
            "))"
        };
        self.expr(uv)?;
        if let Some(lod) = lod {
            self.write_str(", ")?;
            self.expr(lod)?;
        }
        self.write_str(end)
    }
}
