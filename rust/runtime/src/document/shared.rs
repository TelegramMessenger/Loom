use super::*;
use std::hash::{BuildHasher, RandomState};
use std::sync::{Arc, LazyLock, Mutex, Weak};

#[derive(Clone, Copy, PartialEq)]
struct Mark {
    size: usize,
    bundled: bool,
    hashes: [u64; 2],
}

struct Known {
    keys: [RandomState; 2],
    documents: Mutex<Vec<(Mark, Weak<Document<'static>>)>>,
}

static KNOWN: LazyLock<Known> = LazyLock::new(|| Known {
    keys: std::array::from_fn(|_| RandomState::new()),
    documents: Mutex::default(),
});

pub(crate) fn shared(bytes: &[u8], profile: DecodeProfile) -> Result<Arc<Document<'static>>> {
    let bundled = matches!(profile, DecodeProfile::Bundled);
    let mark = Mark {
        size: bytes.len(),
        bundled,
        hashes: KNOWN.keys.each_ref().map(|key| key.hash_one(bytes)),
    };
    let documents = || KNOWN.documents.lock().unwrap_or_else(|e| e.into_inner());
    let known = documents()
        .iter()
        .find(|(known, _)| *known == mark)
        .and_then(|(_, document)| document.upgrade());
    if let Some(document) = known {
        return Ok(document);
    }
    let limits = if bundled {
        VectorLimits::APP
    } else {
        VectorLimits::UNTRUSTED
    };
    let document = Arc::new(decode_with_vector_limits(bytes, profile, limits)?.into_owned());
    let mut documents = documents();
    documents.retain(|(known, document)| *known != mark && document.strong_count() > 0);
    documents.push((mark, Arc::downgrade(&document)));
    Ok(document)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn bytes(fixture: &str) -> Vec<u8> {
        let hex = fixture.trim().as_bytes();
        let digit = |c: u8| (c as char).to_digit(16).unwrap() as u8;
        hex.chunks(2).map(|c| digit(c[0]) << 4 | digit(c[1])).collect()
    }

    #[test]
    fn a_document_is_shared_while_a_page_holds_it() {
        let one = bytes(include_str!("../../tests/fixtures/kept-rows.txt"));
        let two = bytes(include_str!("../../tests/fixtures/row-facts.txt"));
        let first = shared(&one, DecodeProfile::Bundled).unwrap();
        let again = shared(&one.clone(), DecodeProfile::Bundled).unwrap();
        assert!(Arc::ptr_eq(&first, &again));
        let other = shared(&two, DecodeProfile::Bundled).unwrap();
        let limited = shared(&one, DecodeProfile::Standard).unwrap();
        assert!(!Arc::ptr_eq(&first, &other));
        assert!(!Arc::ptr_eq(&first, &limited));
        assert_eq!(format!("{:?}", first.program.expressions), format!("{:?}", limited.program.expressions));
        assert_ne!(format!("{:?}", first.program.expressions), format!("{:?}", other.program.expressions));
        let gone = Arc::downgrade(&first);
        drop((first, again));
        assert!(gone.upgrade().is_none());
        let new = shared(&one, DecodeProfile::Bundled).unwrap();
        assert_eq!(Arc::strong_count(&new), 1);
        assert!(shared(&one[..one.len() - 1], DecodeProfile::Bundled).is_err());
    }
}
