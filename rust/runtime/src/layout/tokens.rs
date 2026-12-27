use super::page::PageLayout;
use crate::display::Theme;
use crate::model::Value;
use crate::session::Session;
use crate::values::{Result, Values};

#[derive(Default)]
pub(super) struct Dress {
    base: Option<Theme>,
    worn: u64,
    tokens: Vec<(String, String)>,
}

fn collect(values: Values<'_>, value: Option<Value>, into: &mut Vec<(String, String)>) -> Result<()> {
    let Some(Value::Record(tokens)) = value else {
        return Ok(());
    };
    let (keys, fields) = values.record(tokens)?;
    for (&key, &field) in keys.iter().zip(fields) {
        if let Value::String(color) = field {
            into.push((values.string(key)?.into(), values.string(color)?.into()));
        }
    }
    Ok(())
}

fn requested(session: &Session<'_>) -> Result<Vec<(String, String)>> {
    let mut tokens = Vec::new();
    let values = session.values();
    let Some(Value::Record(meta)) = session.document().meta else {
        return Ok(tokens);
    };
    let (keys, fields) = values.record(meta)?;
    let mut slot = None;
    for (&key, &field) in keys.iter().zip(fields) {
        match (values.string(key)?, field) {
            ("tokens", tokens_of_page) => collect(values, Some(tokens_of_page), &mut tokens)?,
            ("tokensState", Value::String(name)) => slot = Some(values.string(name)?),
            _ => {}
        }
    }
    if let Some(name) = slot {
        collect(values, session.state_named(name), &mut tokens)?;
    }
    Ok(tokens)
}

impl Dress {
    fn put_on(&mut self, theme: Theme, tokens: Vec<(String, String)>) -> Theme {
        let dressed = theme.with_tokens(&tokens);
        self.worn = dressed.generation();
        self.base = (!tokens.is_empty()).then_some(theme);
        self.tokens = tokens;
        dressed
    }
}

impl PageLayout {
    pub(super) fn dressed(&mut self, theme: Theme, session: &Session<'_>) -> Result<Theme> {
        if self.without_tokens {
            return Ok(theme);
        }
        let tokens = requested(session)?;
        if tokens.is_empty() && self.dress.base.is_none() {
            return Ok(theme);
        }
        Ok(self.dress.put_on(theme, tokens))
    }

    pub(super) fn redress(&mut self, session: &Session<'_>) -> Result<bool> {
        if self.without_tokens {
            return Ok(false);
        }
        let tokens = requested(session)?;
        let replaced = self.theme.generation() != self.dress.worn;
        if tokens.is_empty() && self.dress.base.is_none() || !replaced && tokens == self.dress.tokens {
            return Ok(false);
        }
        let base = match self.dress.base.take() {
            Some(base) if !replaced => base,
            _ => self.theme.clone(),
        };
        self.theme = self.dress.put_on(base, tokens);
        Ok(true)
    }
}
