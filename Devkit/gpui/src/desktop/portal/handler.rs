use super::URI_LIMIT;
use std::{
    ffi::OsStr,
    fs,
    os::unix::fs::PermissionsExt,
    path::Path,
    process::{Command, Stdio},
    thread,
};

const PROGRAM: &str = "xdg-open";
const SCHEMES: [&str; 4] = ["http:", "https:", "mailto:", "tel:"];
const ERRORS: &str = "org.freedesktop.DBus.Error.";

pub fn is_missing(error: &zbus::Error) -> bool {
    let zbus::Error::MethodError(name, ..) = error else { return false };
    name.starts_with("org.freedesktop.systemd1.") || name.as_str().strip_prefix(ERRORS).is_some_and(|name| {
        matches!(name, "ServiceUnknown" | "NameHasNoOwner" | "UnknownObject" | "UnknownInterface" | "UnknownMethod") || name.starts_with("Spawn.")
    })
}

pub fn link(uri: &str) -> Option<&OsStr> {
    let allowed = uri.len() <= URI_LIMIT
        && !uri.chars().any(char::is_control)
        && SCHEMES.iter().any(|scheme| uri.get(..scheme.len()).is_some_and(|start| start.eq_ignore_ascii_case(scheme)));
    allowed.then(|| OsStr::new(uri))
}

fn starts_a_program(path: &Path) -> bool {
    path.extension().is_some_and(|extension| extension.eq_ignore_ascii_case("desktop"))
}

pub fn file(path: &Path, reveal: bool) -> Option<&OsStr> {
    if !path.is_absolute() {
        return None;
    }
    if reveal {
        return path.parent().map(Path::as_os_str);
    }
    let found = fs::metadata(path).ok()?;
    let program = found.is_file()
        && (found.permissions().mode() & 0o111 != 0
            || starts_a_program(path)
            || starts_a_program(&fs::canonicalize(path).ok()?));
    (found.is_dir() || found.is_file() && !program).then(|| path.as_os_str())
}

pub fn open(target: &OsStr, token: Option<&str>) -> bool {
    let mut command = Command::new(PROGRAM);
    command.arg(target).stdin(Stdio::null());
    if let Some(token) = token {
        command.env("XDG_ACTIVATION_TOKEN", token).env("DESKTOP_STARTUP_ID", token);
    }
    let waiting = thread::Builder::new().name("loom-xdg-open".into());
    let Ok(mut child) = command.spawn() else { return false };
    _ = waiting.spawn(move || child.wait());
    true
}
