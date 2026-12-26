use crate::{Record, Value, docs::quote};

pub fn object<const N: usize>(fields: [(&str, Value); N]) -> Value {
    Value::Record(Record::from_pairs(
        fields.into_iter().map(|(k, v)| (k.into(), v)),
    ))
}

pub trait Fields {
    fn field(&self, name: &str) -> &Value;
    fn string(&self, name: &str) -> Option<&str>;
    fn integer(&self, name: &str) -> Option<i64>;
    fn contains(&self, name: &str) -> bool;
}

impl Fields for Value {
    fn field(&self, name: &str) -> &Value {
        self.as_record()
            .and_then(|r| r.get(name))
            .unwrap_or(&Value::Null)
    }
    fn string(&self, name: &str) -> Option<&str> {
        self.field(name).as_str()
    }
    fn integer(&self, name: &str) -> Option<i64> {
        match self.field(name) {
            Value::Int(n) => Some(*n),
            Value::Double(n)
                if n.is_finite()
                    && n.fract() == 0.
                    && *n >= i64::MIN as f64
                    && *n < -(i64::MIN as f64) =>
            {
                Some(*n as i64)
            }
            _ => None,
        }
    }
    fn contains(&self, name: &str) -> bool {
        self.as_record().is_some_and(|r| r.get(name).is_some())
    }
}

pub fn encode(value: &Value) -> String {
    fn write(v: &Value, out: &mut String) {
        match v {
            Value::Null => out.push_str("null"),
            Value::Bool(v) => out.push_str(if *v { "true" } else { "false" }),
            Value::Int(i) => out.push_str(&i.to_string()),
            Value::Double(d) => out.push_str(&d.to_string()),
            Value::String(s) => out.push_str(&quote(s)),
            Value::List(items) => {
                out.push('[');
                for (i, v) in items.iter().enumerate() {
                    if i > 0 {
                        out.push(',')
                    }
                    write(v, out)
                }
                out.push(']')
            }
            Value::Record(fields) => {
                out.push('{');
                for (i, (k, v)) in fields.iter().enumerate() {
                    if i > 0 {
                        out.push(',')
                    }
                    out.push_str(&quote(k));
                    out.push(':');
                    write(v, out)
                }
                out.push('}')
            }
            Value::LongList(_) => out.push_str("null"),
        }
    }
    let mut out = String::new();
    write(value, &mut out);
    out
}
