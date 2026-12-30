use safer_ffi::prelude::*;
use serde::de::{Deserialize, Deserializer, Error, SeqAccess, Visitor};
use std::{
    cell::RefCell,
    collections::HashMap,
    sync::{Mutex, PoisonError},
};
use zbus::{
    blocking::{Connection, connection::Builder},
    fdo, interface,
    message::Header,
    zvariant::{Signature, Type, Value},
};

type Call = extern "C" fn(u64, u32, c_slice::Raw<u8>, c_slice::Raw<u8>);
type Meta = HashMap<&'static str, Value<'static>>;

struct Search {
    token: u64,
    call: Call,
}

static CONNECTION: Mutex<Option<Connection>> = Mutex::new(None);

thread_local! {
    static REPLY: RefCell<Vec<Item>> = const { RefCell::new(Vec::new()) };
}

struct Words<const COUNT: usize, const BYTES: usize>(Vec<u8>);
type Terms = Words<32, 1024>;
type Ids = Words<100, { 100 * 1024 }>;

impl<const COUNT: usize, const BYTES: usize> Type for Words<COUNT, BYTES> {
    const SIGNATURE: &'static Signature = <[&str]>::SIGNATURE;
}

impl<'de, const COUNT: usize, const BYTES: usize> Deserialize<'de> for Words<COUNT, BYTES> {
    fn deserialize<D: Deserializer<'de>>(deserializer: D) -> Result<Self, D::Error> {
        deserializer.deserialize_seq(Self(Vec::new()))
    }
}

impl<'de, const COUNT: usize, const BYTES: usize> Visitor<'de> for Words<COUNT, BYTES> {
    type Value = Self;

    fn expecting(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        write!(f, "at most {COUNT} search strings within {BYTES} bytes")
    }

    fn visit_seq<A: SeqAccess<'de>>(mut self, mut seq: A) -> Result<Self, A::Error> {
        let mut count = 0;
        while let Some(value) = seq.next_element::<&str>()? {
            if count == COUNT || value.len() > 1024 || self.0.len() - count + value.len() > BYTES || value.contains('\0') {
                return Err(A::Error::custom("Invalid search arguments"));
            }
            self.0.extend_from_slice(value.as_bytes());
            self.0.push(0);
            count += 1;
        }
        Ok(self)
    }
}

impl Search {
    async fn send(&self, connection: &zbus::Connection, header: &Header<'_>, kind: u32, ids: &[u8], terms: &[u8]) -> fdo::Result<()> {
        let bus = fdo::DBusProxy::new(connection).await?;
        let owner = bus.get_name_owner("org.gnome.Shell".try_into().map_err(zbus::Error::from)?).await;
        if let (Some(sender), Ok(owner)) = (header.sender(), owner) {
            if sender.as_str() == owner.as_str() {
                (self.call)(self.token, kind, c_slice::Ref::from(ids).into(), c_slice::Ref::from(terms).into());
                return Ok(());
            }
        }
        Err(fdo::Error::AccessDenied("Only GNOME Shell can search".into()))
    }
}

#[interface(name = "org.gnome.Shell.SearchProvider2")]
impl Search {
    async fn get_initial_result_set(
        &self,
        terms: Terms,
        #[zbus(connection)] connection: &zbus::Connection,
        #[zbus(header)] header: Header<'_>,
    ) -> fdo::Result<Vec<String>> {
        self.send(connection, &header, 0, &[], &terms.0).await?;
        Ok(result_ids())
    }

    async fn get_subsearch_result_set(
        &self,
        previous_results: Ids,
        terms: Terms,
        #[zbus(connection)] connection: &zbus::Connection,
        #[zbus(header)] header: Header<'_>,
    ) -> fdo::Result<Vec<String>> {
        self.send(connection, &header, 1, &previous_results.0, &terms.0).await?;
        Ok(result_ids())
    }

    async fn get_result_metas(
        &self,
        identifiers: Ids,
        #[zbus(connection)] connection: &zbus::Connection,
        #[zbus(header)] header: Header<'_>,
    ) -> fdo::Result<Vec<Meta>> {
        self.send(connection, &header, 2, &identifiers.0, &[]).await?;
        Ok(result_metas())
    }

    async fn activate_result(
        &self,
        identifier: &str,
        terms: Terms,
        _timestamp: u32,
        #[zbus(connection)] connection: &zbus::Connection,
        #[zbus(header)] header: Header<'_>,
    ) -> fdo::Result<()> {
        if identifier.len() > 1024 || identifier.contains('\0') {
            return Err(fdo::Error::InvalidArgs("Invalid search identifier".into()));
        }
        let mut id = identifier.as_bytes().to_vec();
        id.push(0);
        self.send(connection, &header, 3, &id, &terms.0).await
    }

    async fn launch_search(
        &self,
        terms: Terms,
        _timestamp: u32,
        #[zbus(connection)] connection: &zbus::Connection,
        #[zbus(header)] header: Header<'_>,
    ) -> fdo::Result<()> {
        self.send(connection, &header, 4, &[], &terms.0).await
    }
}

#[ffi_export]
pub fn loom_search_connect(name: char_p::Ref<'_>, path: char_p::Ref<'_>, token: u64, call: extern "C" fn(u64, u32, c_slice::Raw<u8>, c_slice::Raw<u8>)) {
    let connect = || {
        Builder::session()?
            .replace_existing_names(false)
            .allow_name_replacements(false)
            .name(name.to_str())?
            .serve_at(path.to_str(), Search { token, call })?
            .build()
    };
    *CONNECTION.lock().unwrap_or_else(PoisonError::into_inner) = connect().ok();
}

#[ffi_export]
pub fn loom_search_disconnect() {
    CONNECTION.lock().unwrap_or_else(PoisonError::into_inner).take();
}

#[derive_ReprC]
#[repr(C)]
#[derive(Clone, Copy, Default)]
pub struct LoomSearchRow {
    id: usize,
    name: usize,
    detail: usize,
    pixels: usize,
    width: i32,
    height: i32,
    stride: i32,
    bits: i32,
    channels: i32,
    alpha: bool,
    has_icon: bool,
}

struct Item {
    id: String,
    name: String,
    detail: String,
    icon: Option<Value<'static>>,
}

fn result_ids() -> Vec<String> {
    REPLY.take().into_iter().map(|item| item.id).collect()
}

fn result_metas() -> Vec<Meta> {
    REPLY.take().into_iter().map(|item| {
        let mut meta = HashMap::from([("id", item.id.into()), ("name", item.name.into()), ("description", item.detail.into())]);
        if let Some(icon) = item.icon {
            meta.insert("icon-data", icon);
        }
        meta
    }).collect()
}

fn decode(rows: &[LoomSearchRow], mut bytes: &[u8]) -> Option<Vec<Item>> {
    let text = |data: &[u8]| {
        let value = std::str::from_utf8(data).ok()?;
        Some(value.chars().take(4096).take_while(|&c| c != '\0').collect())
    };
    let mut items = Vec::with_capacity(rows.len().min(100));
    for row in rows.iter().take(100) {
        let id = bytes.split_off(..row.id)?;
        let name = bytes.split_off(..row.name)?;
        let detail = bytes.split_off(..row.detail)?;
        let pixels = bytes.split_off(..row.pixels)?;
        if id.len() > 1024 || id.contains(&0) {
            continue;
        }
        let icon = (row.has_icon && pixels.len() <= 64 * 64 * 4)
            .then(|| Value::from((row.width, row.height, row.stride, row.alpha, row.bits, row.channels, pixels.to_vec())));
        items.push(Item { id: std::str::from_utf8(id).ok()?.to_owned(), name: text(name)?, detail: text(detail)?, icon });
    }
    Some(items)
}

#[ffi_export]
pub fn loom_search_reply(rows: c_slice::Ref<'_, LoomSearchRow>, bytes: c_slice::Ref<'_, u8>) {
    REPLY.set(decode(&rows, &bytes).unwrap_or_default());
}

#[cfg(test)]
mod tests {
    use super::*;

    fn reply(rows: &[LoomSearchRow], bytes: &[u8]) {
        loom_search_reply(rows.into(), bytes.into());
    }

    #[test]
    fn ids_keep_order_and_apply_the_count_limit_before_filtering() {
        let mut rows = [LoomSearchRow { id: 1, ..Default::default() }; 101];
        rows[0].id = 1024;
        rows[1].id = 1025;
        rows[2].id = 0;
        let id = "😀".repeat(256);
        let mut bytes = id.as_bytes().to_vec();
        bytes.extend_from_slice(id.as_bytes());
        bytes.extend_from_slice(b"x\0");
        bytes.extend([b'a'; 96]);
        bytes.push(b'z');
        reply(&rows, &bytes);
        let mut expected = vec![id, String::new()];
        expected.extend(vec!["a".to_owned(); 96]);
        assert_eq!(result_ids(), expected);
        assert!(result_ids().is_empty());
    }

    #[test]
    fn metadata_preserves_scalar_boundaries_and_icon_ownership() {
        let text = "😀".repeat(4096);
        let row = LoomSearchRow {
            id: 1, name: 3, detail: text.len() + 1, pixels: 16384,
            width: 64, height: 64, stride: 256, bits: 8, channels: 4, alpha: true, has_icon: true,
        };
        let mut bytes = format!("1a\0b{text}x").into_bytes();
        bytes.extend([42; 16384]);
        bytes.push(b'2');
        bytes.extend([7; 16385]);
        bytes.push(b'3');
        let plain = LoomSearchRow { id: 1, ..Default::default() };
        reply(&[row, LoomSearchRow { name: 0, detail: 0, pixels: 16385, ..row }, plain], &bytes);
        let metas = result_metas();
        assert_eq!(metas.len(), 3);
        assert_eq!(metas[0]["name"], Value::from("a"));
        assert_eq!(metas[0]["description"], Value::from(text));
        assert_eq!(metas[0]["icon-data"], Value::from((64, 64, 256, true, 8, 4, vec![42u8; 16384])));
        assert_eq!(metas[1]["id"], Value::from("2"));
        assert_eq!(metas[2]["id"], Value::from("3"));
        assert!(!metas[1].contains_key("icon-data"));
        assert!(!metas[2].contains_key("icon-data"));
    }

    #[test]
    fn malformed_batches_never_publish_a_partial_or_previous_reply() {
        let row = LoomSearchRow { id: 1, ..Default::default() };
        reply(&[row], b"x");
        reply(&[row, row], b"a");
        assert!(result_ids().is_empty());
        reply(&[row, row], b"a\xff");
        assert!(result_ids().is_empty());
        reply(&[LoomSearchRow { pixels: usize::MAX, ..row }], b"x");
        assert!(result_metas().is_empty());
        reply(&[], &[]);
        assert!(result_metas().is_empty());
    }
}
