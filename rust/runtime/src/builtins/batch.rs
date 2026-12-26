use super::call;
use crate::binary::Constants;
use crate::model::Value;
use crate::values::{Arena, COLLECTION_LIMIT, Error, Result, STATE_BYTES, Values};

#[derive(Clone, Copy)]
pub(crate) struct Request<'a> {
    pub(crate) opcode: u8,
    pub(crate) arguments: &'a [Value],
}
pub(crate) trait Host {
    fn provides_localization(&self) -> bool;
    fn observes_seeds(&self) -> bool;
    fn resolve(
        &mut self,
        constants: &Constants<'_>,
        arena: &mut Arena,
        requests: &[Request<'_>],
        answers: &mut Vec<Value>,
    ) -> Result<()>;
}
pub(crate) fn evaluate(
    constants: &Constants<'_>,
    arena: &mut Arena,
    calls: &[Request<'_>],
    host: &mut impl Host,
    output: &mut Vec<Value>,
) -> Result<()> {
    if calls.len() > COLLECTION_LIMIT {
        return Err(Error::Limit("builtin batch"));
    }
    let mut result = Vec::with_capacity(calls.len());
    let mut pending = Vec::new();
    let mut positions = Vec::new();
    for (i, &req) in calls.iter().enumerate() {
        if req.arguments.len() > u8::MAX as usize {
            return Err(Error::Limit("builtin arity"));
        }
        let bound = matches!(req.opcode, 13 | 61) && host.provides_localization()
            || req.opcode == 40 && host.observes_seeds();
        if !bound {
            match call(constants, arena, req.opcode, req.arguments) {
                Ok(v) => {
                    result.push(v);
                    continue;
                }
                Err(Error::Unsupported(_)) if matches!(req.opcode,0..=5|11|19|20|24|31..=33|41|46|47|49|55..=60 | 63|65..=67|74|81..=87|96|101..=103|105..=108|112) => {
                    ()
                }
                Err(e) => return Err(e),
            }
        }
        positions.push(i);
        pending.push(req);
        result.push(Value::Null);
    }
    if !pending.is_empty() {
        let mut answers = Vec::with_capacity(pending.len());
        host.resolve(constants, arena, &pending, &mut answers)?;
        if answers.len() != pending.len() {
            return Err(Error::InvalidReference);
        }
        let mut remaining = STATE_BYTES;
        let values = Values { constants, arena };
        for (index, answer) in positions.into_iter().zip(answers) {
            values.charge_state(answer, &mut remaining, 0)?;
            result[index] = answer;
        }
    }
    *output = result;
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::model::Value::*;
    #[derive(Default)]
    struct Recorder {
        packets: usize,
        seen: Vec<u8>,
        missing: bool,
    }
    impl Host for Recorder {
        fn provides_localization(&self) -> bool {
            true
        }
        fn observes_seeds(&self) -> bool {
            false
        }
        fn resolve(
            &mut self,
            _: &Constants<'_>,
            _: &mut Arena,
            calls: &[Request<'_>],
            answers: &mut Vec<Value>,
        ) -> Result<()> {
            self.packets += 1;
            for call in calls {
                self.seen.push(call.opcode);
                if !self.missing {
                    answers.push(Int(self.seen.len() as i64))
                }
            }
            Ok(())
        }
    }
    #[test]
    fn sends_independent_host_reads_together_and_retains_call_order() {
        let c = Constants::default();
        let mut a = Arena::default();
        let mut host = Recorder::default();
        let calls = [
            Request {
                opcode: 55,
                arguments: &[Int(2)],
            },
            Request {
                opcode: 89,
                arguments: &[Int(13), Int(7)],
            },
            Request {
                opcode: 60,
                arguments: &[Int(74)],
            },
            Request {
                opcode: 60,
                arguments: &[Int(-1)],
            },
        ];
        let mut output = vec![];
        evaluate(&c, &mut a, &calls, &mut host, &mut output).unwrap();
        assert_eq!(host.packets, 1);
        assert_eq!(host.seen, [55, 60]);
        assert_eq!(output, [Int(1), Int(5), Int(2), Null]);
        host.missing = true;
        assert_eq!(
            evaluate(&c, &mut a, &calls, &mut host, &mut output),
            Err(Error::InvalidReference)
        );
        assert_eq!(output, [Int(1), Int(5), Int(2), Null]);
    }
}
