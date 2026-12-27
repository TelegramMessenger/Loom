#![forbid(unsafe_code)]

#[allow(dead_code)]
#[path = "../session.rs"]
mod session;

use loom_gpui::runtime_render::{Capture, NativePage};
use std::{
    io::{self, Write},
    path::Path,
};

fn main() -> Result<(), String> {
    let args: Vec<_> = std::env::args_os().collect();
    let [_, bundle, hosts, scale] = &args[..] else {
        return Err("expected BUNDLE HOSTS SCALE".into());
    };
    let scale: u32 = scale
        .to_str()
        .and_then(|s| s.parse().ok())
        .filter(|s| [1, 2].contains(s))
        .ok_or("invalid scale")?;
    let mut window = None;
    let mut page = NativePage::default();
    let mut viewport = None;
    let mut out = io::stdout().lock();
    session::project::replay(
        Path::new(bundle),
        "project",
        Path::new(hosts),
        scale.into(),
        Some(&mut |step, size, snapshot| {
            if viewport != Some(size) {
                window = Some(
                    Capture::open(size.width as f32, size.height as f32, scale as f32)
                        .map_err(|e| format!("open: {e:?}"))?,
                );
                viewport = Some(size);
            }
            let capture = window.as_mut().ok_or("no capture surface")?;
            let scene = page.proof_scene(snapshot).map_err(|cause| format!("frame {step}: {cause}"))?;
            let picture = match capture
                .render(scene.revision(), scene.frame())
                .map_err(|e| {
                    if e == loom_render::list::Error::Effect
                        && let Some(drawing) = snapshot.display.drawing()
                    {
                        if drawing.guarded {
                            return format!("frame {step}: guarded display");
                        }
                        if let Some(&(element, property)) = drawing.missing.first() {
                            return format!("frame {step}: missing display property {property} on element {element}");
                        }
                    }
                    format!("frame {step}: gpui display presentation: {e:?}")
                })?
            {
                Some(image) => image,
                None => capture.expose().map_err(|e| format!("expose: {e:?}"))?,
            };
            let dimensions = [(size.width, picture.width()), (size.height, picture.height())];
            for (points, pixels) in dimensions {
                let extent = points * f64::from(scale);
                if !(extent.floor()..=extent.ceil()).contains(&f64::from(pixels)) {
                    return Err(format!("frame {step} dimensions differ from the requested viewport"));
                }
            }
            let mut header = Vec::from(*b"LPX1");
            for n in [
                u32::try_from(step).map_err(|_| "too many steps")?,
                scale,
                picture.width(),
                picture.height(),
            ] {
                header.extend_from_slice(&n.to_le_bytes());
            }
            out.write_all(&header)
                .and_then(|_| out.write_all(picture.as_raw()))
                .map_err(|e| e.to_string())
        }),
    )?;
    Ok(())
}
