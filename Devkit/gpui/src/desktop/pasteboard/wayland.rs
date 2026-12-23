use super::{Changes, Clipboard};

const OWN: &str = "application/x-loom-pasteboard";

macro_rules! data_control {
    ($name:ident, $protocol:path, $manager_file:ident::$manager:ident, $device_file:ident::$device:ident, $source_file:ident::$source:ident, $offer_file:ident::$offer:ident) => {
        mod $name {
            use super::super::{Changes, Clipboard, Contents, FORMAT_LIMIT, locked, receive, send};
            use super::OWN;
            use std::{
                mem,
                os::{fd::AsFd, unix::net::UnixStream},
                sync::{Arc, Mutex},
                thread,
            };
            use wayland_client::{
                Connection, Dispatch, Proxy, QueueHandle, event_created_child,
                protocol::{
                    wl_registry::{self, WlRegistry},
                    wl_seat::{self, WlSeat},
                },
            };
            use $protocol::{
                $device_file::{self, $device},
                $manager_file::{self, $manager},
                $offer_file::{self, $offer},
                $source_file::{self, $source},
            };

            type Formats = Mutex<Vec<String>>;

            #[derive(Default)]
            struct Selection {
                own: Option<$source>,
                foreign: Option<$offer>,
                lost: bool,
                started: bool,
            }

            struct State {
                seat: Option<WlSeat>,
                manager: Option<$manager>,
                selection: Arc<Mutex<Selection>>,
                changes: Changes,
            }

            struct Desktop {
                connection: Connection,
                queue: QueueHandle<State>,
                manager: $manager,
                device: $device,
                selection: Arc<Mutex<Selection>>,
            }

            fn formats(offer: Option<&$offer>) -> Vec<String> {
                offer.and_then(|offer| offer.data::<Formats>()).map(|formats| locked(formats).clone()).unwrap_or_default()
            }

            impl State {
                fn select(&self, offer: Option<$offer>) {
                    let found = formats(offer.as_ref());
                    let mut selection = locked(&self.selection);
                    if found.iter().any(|format| format == OWN) {
                        return offer.iter().for_each($offer::destroy);
                    }
                    let old = mem::replace(&mut selection.foreign, offer);
                    old.iter().for_each($offer::destroy);
                    if selection.own.is_none() && selection.started && (mem::take(&mut selection.lost) || old.is_some() || selection.foreign.is_some()) {
                        drop(selection);
                        self.changes.publish(&found);
                    }
                }

                fn lose(&self, source: &$source) {
                    let mut selection = locked(&self.selection);
                    source.destroy();
                    if selection.own.as_ref() != Some(source) {
                        return;
                    }
                    selection.own = None;
                    let foreign = selection.foreign.clone();
                    selection.lost = foreign.is_none();
                    drop(selection);
                    if foreign.is_some() {
                        self.changes.publish(&formats(foreign.as_ref()));
                    }
                }
            }

            impl Dispatch<WlRegistry, ()> for State {
                fn event(state: &mut Self, registry: &WlRegistry, event: wl_registry::Event, _: &(), _: &Connection, queue: &QueueHandle<Self>) {
                    let wl_registry::Event::Global { name, interface, .. } = event else { return };
                    if interface == WlSeat::interface().name && state.seat.is_none() {
                        state.seat = Some(registry.bind(name, 1, queue, ()));
                    } else if interface == $manager::interface().name {
                        state.manager = Some(registry.bind(name, 1, queue, ()));
                    }
                }
            }

            impl Dispatch<WlSeat, ()> for State {
                fn event(_: &mut Self, _: &WlSeat, _: wl_seat::Event, _: &(), _: &Connection, _: &QueueHandle<Self>) {}
            }

            impl Dispatch<$manager, ()> for State {
                fn event(_: &mut Self, _: &$manager, _: $manager_file::Event, _: &(), _: &Connection, _: &QueueHandle<Self>) {}
            }

            impl Dispatch<$device, ()> for State {
                fn event(state: &mut Self, _: &$device, event: $device_file::Event, _: &(), _: &Connection, _: &QueueHandle<Self>) {
                    match event {
                        $device_file::Event::Selection { id } => state.select(id),
                        $device_file::Event::PrimarySelection { id: Some(offer) } => offer.destroy(),
                        _ => {}
                    }
                }

                event_created_child!(State, $device, [$device_file::EVT_DATA_OFFER_OPCODE => ($offer, Formats::default())]);
            }

            impl Dispatch<$offer, Formats> for State {
                fn event(_: &mut Self, _: &$offer, event: $offer_file::Event, formats: &Formats, _: &Connection, _: &QueueHandle<Self>) {
                    if let $offer_file::Event::Offer { mime_type } = event {
                        let mut formats = locked(formats);
                        if formats.len() < FORMAT_LIMIT {
                            formats.push(mime_type);
                        }
                    }
                }
            }

            impl Dispatch<$source, Contents> for State {
                fn event(state: &mut Self, source: &$source, event: $source_file::Event, contents: &Contents, _: &Connection, _: &QueueHandle<Self>) {
                    match event {
                        $source_file::Event::Send { mime_type, fd } => {
                            if let Some((_, data)) = contents.iter().find(|(format, _)| *format == mime_type) {
                                let data = Arc::clone(data);
                                let _ = thread::Builder::new().name("loom-copy".into()).spawn(move || send(fd.into(), &data));
                            }
                        }
                        $source_file::Event::Cancelled => state.lose(source),
                        _ => {}
                    }
                }
            }

            impl Clipboard for Desktop {
                fn formats(&self) -> Vec<String> {
                    formats(locked(&self.selection).foreign.as_ref())
                }

                fn read(&self, format: &str, limit: usize) -> Option<Vec<u8>> {
                    let offer = locked(&self.selection).foreign.clone().filter(|offer| formats(Some(offer)).iter().any(|offered| offered == format))?;
                    let (reader, writer) = UnixStream::pair().ok()?;
                    offer.receive(format.into(), writer.as_fd());
                    self.connection.flush().ok()?;
                    drop(writer);
                    receive(reader, limit).filter(|_| offer.is_alive())
                }

                fn offer(&self, contents: Contents) -> bool {
                    let mut selection = locked(&self.selection);
                    selection.lost = false;
                    selection.foreign.take().iter().for_each($offer::destroy);
                    selection.own = (!contents.is_empty()).then(|| {
                        let formats: Vec<_> = contents.iter().map(|(format, _)| format.clone()).collect();
                        let source = self.manager.create_data_source(&self.queue, contents);
                        formats.into_iter().chain([OWN.into()]).for_each(|format| source.offer(format));
                        source
                    });
                    self.device.set_selection(selection.own.as_ref());
                    self.connection.flush().is_ok()
                }
            }

            pub fn connect(connection: &Connection, changes: Changes) -> Option<Box<dyn Clipboard>> {
                let mut events = connection.new_event_queue();
                let queue = events.handle();
                connection.display().get_registry(&queue, ());
                let mut state = State { seat: None, manager: None, selection: Arc::default(), changes };
                events.roundtrip(&mut state).ok()?;
                let manager = state.manager.clone()?;
                let device = manager.get_data_device(state.seat.as_ref()?, &queue, ());
                events.roundtrip(&mut state).ok()?;
                let selection = Arc::clone(&state.selection);
                locked(&selection).started = true;
                let follow = move || while events.blocking_dispatch(&mut state).is_ok() {};
                thread::Builder::new().name("loom-pasteboard".into()).spawn(follow).ok()?;
                Some(Box::new(Desktop { connection: connection.clone(), queue, manager, device, selection }))
            }
        }
    };
}

data_control!(
    ext,
    wayland_protocols::ext::data_control::v1::client,
    ext_data_control_manager_v1::ExtDataControlManagerV1,
    ext_data_control_device_v1::ExtDataControlDeviceV1,
    ext_data_control_source_v1::ExtDataControlSourceV1,
    ext_data_control_offer_v1::ExtDataControlOfferV1
);
data_control!(
    wlr,
    wayland_protocols_wlr::data_control::v1::client,
    zwlr_data_control_manager_v1::ZwlrDataControlManagerV1,
    zwlr_data_control_device_v1::ZwlrDataControlDeviceV1,
    zwlr_data_control_source_v1::ZwlrDataControlSourceV1,
    zwlr_data_control_offer_v1::ZwlrDataControlOfferV1
);

pub fn connect(changes: Changes) -> Option<Box<dyn Clipboard>> {
    let connection = wayland_client::Connection::connect_to_env().ok()?;
    ext::connect(&connection, changes).or_else(|| wlr::connect(&connection, changes))
}
