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
    static METAS: RefCell<Vec<Meta>> = const { RefCell::new(Vec::new()) };
    static RESULTS: RefCell<Vec<String>> = const { RefCell::new(Vec::new()) };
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
        Ok(RESULTS.take())
    }

    async fn get_subsearch_result_set(
        &self,
        previous_results: Ids,
        terms: Terms,
        #[zbus(connection)] connection: &zbus::Connection,
        #[zbus(header)] header: Header<'_>,
    ) -> fdo::Result<Vec<String>> {
        self.send(connection, &header, 1, &previous_results.0, &terms.0).await?;
        Ok(RESULTS.take())
    }

    async fn get_result_metas(
        &self,
        identifiers: Ids,
        #[zbus(connection)] connection: &zbus::Connection,
        #[zbus(header)] header: Header<'_>,
    ) -> fdo::Result<Vec<Meta>> {
        self.send(connection, &header, 2, &identifiers.0, &[]).await?;
        Ok(METAS.take())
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

#[ffi_export]
pub fn loom_search_result(id: char_p::Ref<'_>) {
    RESULTS.with_borrow_mut(|results| results.push(id.to_str().to_owned()));
}

#[ffi_export]
pub fn loom_search_meta(id: char_p::Ref<'_>, name: char_p::Ref<'_>, description: char_p::Ref<'_>) {
    METAS.with_borrow_mut(|metas| {
        metas.push(HashMap::from([
            ("id", id.to_str().to_owned().into()),
            ("name", name.to_str().to_owned().into()),
            ("description", description.to_str().to_owned().into()),
        ]))
    });
}

#[ffi_export]
pub fn loom_search_icon(width: i32, height: i32, stride: i32, alpha: bool, bits: i32, channels: i32, pixels: c_slice::Ref<'_, u8>) {
    METAS.with_borrow_mut(|metas| {
        if let Some(meta) = metas.last_mut() {
            meta.insert("icon-data", Value::from((width, height, stride, alpha, bits, channels, pixels.to_vec())));
        }
    });
}
