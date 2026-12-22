use safer_ffi::prelude::*;
use std::{
    collections::HashMap,
    num::NonZeroU32,
    sync::{Mutex, MutexGuard, PoisonError},
    thread,
};
use zbus::{
    blocking::{Connection, MessageIterator, connection::Builder, fdo::DBusProxy},
    message::{Message, Type},
    zvariant::{Fd, OwnedObjectPath, OwnedValue, Value},
};

const SERVICE: &str = "org.freedesktop.portal.Desktop";
const PATH: &str = "/org/freedesktop/portal/desktop";
const CHOOSER: &str = "org.freedesktop.portal.FileChooser";
const OPEN: &str = "org.freedesktop.portal.OpenURI";
const MANAGER: &str = "org.freedesktop.FileManager1";
const REQUEST: &str = "org.freedesktop.portal.Request";
const BODY_LIMIT: usize = 4 << 20;
const URI_LIMIT: usize = 32 << 10;
const COUNT_LIMIT: usize = 4096;

type Event = extern "C" fn(u32, u32, u32, char_p::Raw);
type Filter = (String, Vec<(u32, String)>);

struct Portal {
    connection: Connection,
    event: Event,
    owner: String,
    pending: HashMap<NonZeroU32, u32>,
    options: HashMap<String, Value<'static>>,
    filters: Vec<Filter>,
}

static PORTAL: Mutex<Option<Portal>> = Mutex::new(None);

fn lock() -> MutexGuard<'static, Option<Portal>> {
    PORTAL.lock().unwrap_or_else(PoisonError::into_inner)
}

fn portal<T>(f: impl FnOnce(&mut Portal) -> T) -> Option<T> {
    lock().as_mut().map(f)
}

fn emit(event: Event, kind: u32, id: u32, code: u32, text: &str) {
    if let Ok(text) = char_p::Box::try_from(text.to_owned()) {
        event(kind, id, code, text.as_ref().into());
    }
}

fn accepts(uri: &str) -> bool {
    uri.len() <= URI_LIMIT
        && uri.get(..7).is_some_and(|scheme| scheme.eq_ignore_ascii_case("file://"))
        && !uri.chars().any(char::is_control)
}

fn outcome(code: u32, mut results: HashMap<String, OwnedValue>) -> (u32, Vec<String>) {
    if code != 0 {
        return (code, Vec::new());
    }
    results
        .remove("uris")
        .and_then(|value| Vec::<String>::try_from(value).ok())
        .filter(|uris| !uris.is_empty() && uris.len() <= COUNT_LIMIT && uris.iter().all(|uri| accepts(uri)))
        .map_or((u32::MAX, Vec::new()), |uris| (0, uris))
}

fn receive(event: Event, message: &Message) {
    let header = message.header();
    let sender = header.sender().map(|name| name.as_str()).unwrap_or_default();
    match message.message_type() {
        kind @ (Type::MethodReturn | Type::Error) => {
            let Some(id) = header.reply_serial().and_then(|serial| portal(|p| p.pending.remove(&serial)).flatten()) else {
                return;
            };
            let handle = match kind {
                Type::MethodReturn => message.body().deserialize::<OwnedObjectPath>().ok(),
                _ => None,
            };
            emit(event, 1, id, handle.is_some() as u32, handle.as_ref().map_or("", |path| path.as_str()));
        }
        Type::Signal => match (header.interface().map(|name| name.as_str()), header.member().map(|name| name.as_str())) {
            (Some(REQUEST), Some("Response")) => {
                let Some(path) = header.path() else { return };
                if portal(|p| p.owner == sender) != Some(true) {
                    return;
                }
                let body = message.body();
                let parsed = (body.data().len() <= BODY_LIMIT)
                    .then(|| body.deserialize::<(u32, HashMap<String, OwnedValue>)>().ok())
                    .flatten();
                let (code, uris) = parsed.map_or((u32::MAX, Vec::new()), |(code, results)| outcome(code, results));
                for uri in &uris {
                    emit(event, 2, 0, 0, uri);
                }
                emit(event, 3, 0, code, path.as_str());
            }
            (Some("org.freedesktop.DBus"), Some("NameOwnerChanged")) if sender == "org.freedesktop.DBus" => {
                let Ok((name, old, new)) = message.body().deserialize::<(String, String, String)>() else {
                    return;
                };
                if name == SERVICE {
                    portal(|p| p.owner = new);
                    if !old.is_empty() {
                        emit(event, 4, 0, 0, "");
                    }
                }
            }
            _ => {}
        },
        _ => {}
    }
}

fn connect(connection: Connection, event: Event) -> zbus::Result<()> {
    let messages = MessageIterator::from(&connection);
    let bus = DBusProxy::new(&connection)?;
    let rules = [
        format!("type='signal',sender='{SERVICE}',interface='{REQUEST}',member='Response'"),
        format!("type='signal',sender='org.freedesktop.DBus',interface='org.freedesktop.DBus',member='NameOwnerChanged',arg0='{SERVICE}'"),
    ];
    for rule in &rules {
        bus.add_match_rule(rule.as_str().try_into()?)?;
    }
    let owner = bus.get_name_owner(SERVICE.try_into()?).map(|name| name.to_string()).unwrap_or_default();
    let name = connection.unique_name().map(|name| name.to_string()).unwrap_or_default();
    *lock() = Some(Portal { connection, event, owner, pending: HashMap::new(), options: HashMap::new(), filters: Vec::new() });
    emit(event, 0, 0, 0, &name);
    thread::Builder::new().name("loom-portal".into()).spawn(move || {
        for message in messages {
            match message {
                Ok(message) => receive(event, &message),
                Err(_) => break,
            }
        }
        lock().take();
        emit(event, 4, 1, 0, "");
    })?;
    Ok(())
}

#[ffi_export]
pub fn loom_portal_connect(event: extern "C" fn(u32, u32, u32, char_p::Raw)) -> bool {
    lock().is_none()
        && Builder::session()
            .and_then(|builder| builder.method_timeout(std::time::Duration::from_secs(3)).build())
            .and_then(|connection| connect(connection, event))
            .is_ok()
}

fn open(member: &str, target: impl serde::Serialize + zbus::zvariant::Type) -> bool {
    let Some(connection) = portal(|p| p.connection.clone()) else { return false };
    let options = HashMap::<&str, Value>::new();
    connection
        .call_method(Some(SERVICE), PATH, Some(OPEN), member, &("", target, options))
        .is_ok_and(|reply| reply.body().deserialize::<OwnedObjectPath>().is_ok())
}

#[ffi_export]
pub fn loom_portal_open_uri(uri: char_p::Ref<'_>) -> bool {
    open("OpenURI", uri.to_str())
}

#[ffi_export]
pub fn loom_portal_open_file(path: char_p::Ref<'_>, reveal: bool) -> bool {
    let Ok(file) = std::fs::File::open(path.to_str()) else { return false };
    open(if reveal { "OpenDirectory" } else { "OpenFile" }, Fd::from(&file))
}

#[ffi_export]
pub fn loom_portal_show_items(uris: char_p::Ref<'_>) -> bool {
    let Some(connection) = portal(|p| p.connection.clone()) else { return false };
    let items: Vec<_> = uris.to_str().lines().collect();
    connection
        .call_method(Some(MANAGER), "/org/freedesktop/FileManager1", Some(MANAGER), "ShowItems", &(items, ""))
        .is_ok()
}

#[ffi_export]
pub fn loom_portal_text(name: char_p::Ref<'_>, text: char_p::Ref<'_>) {
    portal(|p| p.options.insert(name.to_string(), Value::from(text.to_string())));
}

#[ffi_export]
pub fn loom_portal_flag(name: char_p::Ref<'_>, on: bool) {
    portal(|p| p.options.insert(name.to_string(), Value::from(on)));
}

#[ffi_export]
pub fn loom_portal_path(name: char_p::Ref<'_>, path: char_p::Ref<'_>) {
    portal(|p| p.options.insert(name.to_string(), Value::from(path.to_bytes_with_null().to_vec())));
}

#[ffi_export]
pub fn loom_portal_filter(name: char_p::Ref<'_>) {
    portal(|p| p.filters.push((name.to_string(), Vec::new())));
}

#[ffi_export]
pub fn loom_portal_rule(kind: u32, pattern: char_p::Ref<'_>) {
    portal(|p| {
        if let Some((_, rules)) = p.filters.last_mut() {
            rules.push((kind, pattern.to_string()));
        }
    });
}

#[ffi_export]
pub fn loom_portal_send(id: u32, member: char_p::Ref<'_>, parent: char_p::Ref<'_>, title: char_p::Ref<'_>) {
    let failed = portal(|p| {
        let mut options = std::mem::take(&mut p.options);
        let filters = std::mem::take(&mut p.filters);
        if !filters.is_empty() {
            options.insert("filters".into(), Value::from(filters));
        }
        let message = Message::method_call(PATH, member.to_str())
            .and_then(|call| call.destination(SERVICE))
            .and_then(|call| call.interface(CHOOSER))
            .and_then(|call| call.build(&(parent.to_str(), title.to_str(), options)));
        let Ok(message) = message else { return Some(p.event) };
        let serial = message.primary_header().serial_num();
        p.pending.insert(serial, id);
        if p.connection.send(&message).is_ok() {
            return None;
        }
        p.pending.remove(&serial).map(|_| p.event)
    });
    if let Some(Some(event)) = failed {
        emit(event, 1, id, 0, "");
    }
}

#[ffi_export]
pub fn loom_portal_close(handle: char_p::Ref<'_>) {
    portal(|p| {
        let message = Message::method_call(handle.to_str(), "Close")
            .and_then(|call| call.destination(SERVICE))
            .and_then(|call| call.interface(REQUEST))
            .and_then(|call| call.with_flags(zbus::message::Flags::NoReplyExpected))
            .and_then(|call| call.build(&()));
        message.and_then(|message| p.connection.send(&message))
    });
}

#[cfg(test)]
mod tests {
    use super::*;

    fn results(uris: &[&str]) -> HashMap<String, OwnedValue> {
        let uris: Vec<String> = uris.iter().map(|uri| uri.to_string()).collect();
        HashMap::from([("uris".into(), OwnedValue::try_from(Value::from(uris)).unwrap())])
    }

    #[test]
    fn chosen_files_keep_their_order() {
        assert_eq!(outcome(0, results(&["file:///b", "FILE:///a%20b"])), (0, vec!["file:///b".into(), "FILE:///a%20b".into()]));
    }

    #[test]
    fn dismissal_ignores_the_results() {
        assert_eq!(outcome(1, results(&["file:///a"])), (1, Vec::new()));
        assert_eq!(outcome(2, HashMap::new()), (2, Vec::new()));
    }

    #[test]
    fn invalid_results_fail() {
        let rejected = (u32::MAX, Vec::new());
        assert_eq!(outcome(0, HashMap::new()), rejected);
        assert_eq!(outcome(0, results(&[])), rejected);
        assert_eq!(outcome(0, results(&["file:///a", "https://example.com"])), rejected);
        assert_eq!(outcome(0, results(&["file:///a\n"])), rejected);
        assert_eq!(outcome(0, results(&["é"])), rejected);
        assert_eq!(outcome(0, results(&[&format!("file:///{}", "a".repeat(URI_LIMIT))])), rejected);
        assert_eq!(outcome(0, results(&vec!["file:///a"; COUNT_LIMIT + 1])), rejected);
        let text = HashMap::from([("uris".into(), OwnedValue::try_from(Value::from("file:///a")).unwrap())]);
        assert_eq!(outcome(0, text), rejected);
    }

    #[test]
    fn filters_have_the_portal_signature() {
        let filters: Vec<Filter> = vec![("*.txt".into(), vec![(0, "*.txt".into())])];
        assert_eq!(Value::from(filters).value_signature().to_string(), "a(sa(us))");
    }
}
