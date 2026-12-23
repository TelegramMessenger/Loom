use super::programs;
use gpui::Window;
use raw_window_handle::{HasWindowHandle, RawWindowHandle};
use std::{
    collections::HashSet,
    sync::{Mutex, PoisonError},
    time::{Duration, Instant},
};

const LIFETIME: Duration = Duration::from_secs(5);

static CLICK: Mutex<Option<Click>> = Mutex::new(None);

struct Click {
    time: u32,
    received: Instant,
}

impl Click {
    fn new(token: &str, received: Instant) -> Option<Self> {
        let time = token.rsplit_once("_TIME")?.1.parse().ok().filter(|time| *time != 0)?;
        Some(Self { time, received })
    }

    fn time(&self, now: Instant) -> Option<u32> {
        (now.saturating_duration_since(self.received) < LIFETIME).then_some(self.time)
    }
}

#[derive(Default)]
pub struct Alerts {
    shown: HashSet<u32>,
    token: Option<(u32, String)>,
}

impl Alerts {
    pub fn show(&mut self, id: u32) {
        self.shown.insert(id);
    }

    pub fn close(&mut self, id: u32) {
        self.shown.remove(&id);
        self.token.take_if(|(owner, _)| *owner == id);
    }

    pub fn offer(&mut self, id: u32, token: String) {
        if self.shown.contains(&id) {
            self.token = Some((id, token));
        }
    }

    pub fn invoke(&mut self, id: u32) -> Option<String> {
        self.token.take_if(|(owner, _)| *owner == id).map(|(_, token)| token)
    }
}

pub fn clicked(token: &str) {
    *CLICK.lock().unwrap_or_else(PoisonError::into_inner) = Click::new(token, Instant::now());
}

pub fn raise(window: &Window) {
    let click = CLICK.lock().unwrap_or_else(PoisonError::into_inner).take();
    let Some(time) = click.and_then(|click| click.time(Instant::now())) else { return };
    let id = match HasWindowHandle::window_handle(window).map(|handle| handle.as_raw()) {
        Ok(RawWindowHandle::Xcb(handle)) => handle.window.get(),
        Ok(RawWindowHandle::Xlib(handle)) => handle.window as u32,
        _ => return,
    };
    programs::raise(id, time);
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_startup_id_ends_with_the_time_of_the_click() {
        let time = |token| Click::new(token, Instant::now()).map(|click| click.time);
        assert_eq!(time("host;1766512345;678901;2215_TIME4123456"), Some(4123456));
        assert_eq!(time("my_TIME1-host_TIME4294967295"), Some(u32::MAX));
        for token in ["", "4123456", "host_TIME", "host_TIME0", "host_TIME-1", "host_TIME4294967296", "kwin-7"] {
            assert_eq!(time(token), None, "{token}");
        }
    }

    #[test]
    fn a_click_counts_for_a_few_seconds() {
        let start = Instant::now();
        let click = Click::new("host_TIME7", start).unwrap();
        assert_eq!(click.time(start + LIFETIME - Duration::from_millis(1)), Some(7));
        assert_eq!(click.time(start + LIFETIME), None);
    }

    #[test]
    fn a_token_belongs_to_the_clicked_alert_of_this_app() {
        let mut alerts = Alerts::default();
        alerts.offer(1, "of another app".into());
        assert_eq!(alerts.invoke(1), None);

        alerts.show(2);
        alerts.show(3);
        alerts.offer(2, "two".into());
        assert_eq!(alerts.invoke(3), None);
        assert_eq!(alerts.invoke(2).as_deref(), Some("two"));
        assert_eq!(alerts.invoke(2), None);

        alerts.offer(3, "three".into());
        alerts.close(3);
        assert_eq!(alerts.invoke(3), None);
        alerts.offer(3, "late".into());
        assert_eq!(alerts.invoke(3), None);
    }
}
