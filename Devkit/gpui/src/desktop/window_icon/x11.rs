use image::RgbaImage;
use x11rb::{
    connection::RequestConnection as _,
    errors::ReplyError,
    protocol::xproto::{AtomEnum, ConnectionExt as _, PropMode, Window},
    rust_connection::RustConnection,
    wrapper::ConnectionExt as _,
};

const SIDES: [u32; 5] = [16, 32, 48, 128, 256];
const REQUEST_HEADER: usize = 32;

pub type Icons = ();

pub fn set(window: Window, icon: Option<&RgbaImage>) -> Icons {
    if let Ok((connection, _)) = RustConnection::connect(None) {
        change(&connection, window, icon).ok();
    }
}

fn change(connection: &RustConnection, window: Window, icon: Option<&RgbaImage>) -> Result<(), ReplyError> {
    let property = connection.intern_atom(false, b"_NET_WM_ICON")?.reply()?.atom;
    let limit = connection.maximum_request_bytes().saturating_sub(REQUEST_HEADER);
    match icon {
        Some(icon) => connection.change_property32(PropMode::REPLACE, window, property, AtomEnum::CARDINAL, &pictures(icon, limit))?.check(),
        None => connection.delete_property(window, property)?.check(),
    }
}

fn pictures(icon: &RgbaImage, limit: usize) -> Vec<u32> {
    let mut pictures = Vec::new();
    for side in SIDES {
        let Some(pixels) = super::square(icon, side, super::straight).filter(|pixels| (pictures.len() + 2 + pixels.len()) * size_of::<u32>() <= limit) else { break };
        pictures.extend([side, side]);
        pictures.extend(pixels);
    }
    pictures
}

#[cfg(test)]
mod tests {
    use super::*;
    use image::Rgba;

    #[test]
    fn every_size_follows_its_width_and_height_as_far_as_the_request_allows() {
        let icon = RgbaImage::from_pixel(64, 64, Rgba([0, 0, 255, 255]));
        let sides = |limit: usize| {
            let (pictures, mut at, mut sides) = (pictures(&icon, limit), 0, Vec::new());
            while let Some(side) = pictures.get(at) {
                assert_eq!(pictures[at + 1], *side);
                assert!(pictures[at + 2..][..(side * side) as usize].iter().all(|pixel| *pixel == 0xff00_00ff));
                sides.push(*side);
                at += 2 + (side * side) as usize;
            }
            sides
        };
        assert_eq!(sides(usize::MAX), SIDES);
        assert_eq!(sides(u16::MAX as usize * 4 - REQUEST_HEADER), SIDES[..4]);
        assert!(sides(0).is_empty());
    }
}
