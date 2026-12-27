use crate::builtins::spans::{emphasis, markdown};
use crate::model::Value;
use crate::values::{Arena, Error, Result, Values};

impl Values<'_> {
    pub fn with_markdown_runs<T>(
        self,
        style: Value,
        text: String,
        spans: Value,
        paint: impl FnOnce(String, Value, Values<'_>) -> T,
    ) -> Result<T> {
        let (mode, ink, link) = match style {
            Value::Null | Value::Bool(false) => return Ok(paint(text, spans, self)),
            Value::Bool(true) => ("semibold".into(), Value::Null, String::new()),
            Value::Record(_) => {
                let weight = self.lookup(style, "weight")?;
                let mode = if self.truth(self.lookup(style, "links")?)? {
                    "links".into()
                } else if weight == Value::Null {
                    "semibold".into()
                } else {
                    self.text(weight)?
                };
                let link = self.lookup(style, "link")?;
                let link = if link == Value::Null {
                    String::new()
                } else {
                    self.text(link)?
                };
                (mode, self.lookup(style, "color")?, link)
            }
            other => (self.text(other)?, Value::Null, String::new()),
        };
        if mode.is_empty() {
            return Ok(paint(text, spans, self));
        }
        let mut arena = Arena::default();
        let c = self.constants;
        let ink = self.transfer(ink, &mut arena, 0)?;
        let parsed = if spans == Value::Null {
            let Value::String(id) = arena.string(text)? else {
                return Err(Error::InvalidReference);
            };
            if mode == "rich" {
                emphasis::parse(c, &mut arena, id)?
            } else {
                let plain = arena.store_spans(c, id, &[], true)?;
                markdown::compose(c, &mut arena, plain, &mode, ink, &link)?
            }
        } else {
            let input = self.transfer(spans, &mut arena, 0)?;
            markdown::compose(c, &mut arena, input, &mode, ink, &link)?
        };
        let Value::Spans(id) = parsed else {
            return Err(Error::InvalidReference);
        };
        let values = Values {
            constants: c,
            arena: &arena,
        };
        let text = values.string(values.spans(id)?.text)?.to_owned();
        Ok(paint(text, parsed, values))
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::binary::Constants;

    #[test]
    fn displayed_link_keeps_its_target_and_weight() {
        let constants = Constants::default();
        let mut arena = Arena::default();
        let Value::String(link) = arena.push_text("link").unwrap() else {
            panic!()
        };
        let medium = arena.push_text("medium").unwrap();
        let style = arena.record(&constants, &[link], &[medium]).unwrap();
        let values = Values {
            constants: &constants,
            arena: &arena,
        };
        values
            .with_markdown_runs(
                style,
                "[More 😀](info)".into(),
                Value::Null,
                |text, spans, values| {
                    assert_eq!(text, "More 😀");
                    let Value::Spans(id) = spans else { panic!() };
                    let runs = values.spans(id).unwrap().runs;
                    assert_eq!(runs.len(), 1);
                    assert_eq!(runs[0].length, 7);
                    for (key, expected) in [("link", "info"), ("weight", "medium")] {
                        assert_eq!(
                            values
                                .text(values.lookup(runs[0].attributes, key).unwrap())
                                .unwrap(),
                            expected
                        );
                    }
                },
            )
            .unwrap();
    }
}
