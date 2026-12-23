use safer_ffi::prelude::*;
use std::sync::{Mutex, MutexGuard, PoisonError};

mod store;

const COUNT_LIMIT: usize = 4096;
const BYTE_LIMIT: usize = 4 << 20;

#[derive(Default)]
struct Exchange {
    arguments: Vec<Vec<u8>>,
    results: Vec<Vec<u8>>,
}

static EXCHANGE: Mutex<Exchange> = Mutex::new(Exchange { arguments: Vec::new(), results: Vec::new() });

fn exchange() -> MutexGuard<'static, Exchange> {
    EXCHANGE.lock().unwrap_or_else(PoisonError::into_inner)
}

fn fits(values: &[Vec<u8>]) -> bool {
    values.len() <= COUNT_LIMIT && values.iter().map(Vec::len).sum::<usize>() <= BYTE_LIMIT
}

#[ffi_export]
pub fn loom_secrets_argument(bytes: c_slice::Ref<'_, u8>) {
    exchange().arguments.push(bytes.to_vec());
}

#[ffi_export]
pub fn loom_secrets_call(operation: u32) -> bool {
    let arguments = std::mem::take(&mut exchange().arguments);
    let results = if fits(&arguments) { store::call(operation, arguments) } else { None };
    let results = results.filter(|results| fits(results));
    let answered = results.is_some();
    exchange().results = results.unwrap_or_default();
    answered
}

#[ffi_export]
pub fn loom_secrets_count() -> usize {
    exchange().results.len()
}

#[ffi_export]
pub fn loom_secrets_size(index: usize) -> usize {
    exchange().results.get(index).map_or(0, Vec::len)
}

#[ffi_export]
pub fn loom_secrets_read(index: usize, mut bytes: c_slice::Mut<'_, u8>) -> bool {
    let exchange = exchange();
    let result = exchange.results.get(index).filter(|result| result.len() == bytes.len());
    if let Some(result) = result {
        bytes.copy_from_slice(result);
    }
    result.is_some()
}

#[ffi_export]
pub fn loom_secrets_finish() {
    *exchange() = Exchange::default();
}
