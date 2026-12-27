#[path = "proof_pictures.rs"]
mod proof_pictures;
use super::{loom_image_session, runtime_samples::Samples, still, symbol};
use loom_render::{
    geometry::Affine,
    list::{Error, Revision},
    page_images::{ImageAsset, PageImages},
    page_paint::ImageRequest,
    runtime::{Size, Snapshot},
};
use safer_ffi::prelude::*;
use std::{cell::Cell, collections::HashSet};

#[derive_ReprC]
#[repr(C)]
#[derive(Clone, Copy, Default)]
pub struct HostPicture {
    pub id: u32,
    pub width: f64,
    pub height: f64,
    pub ticket: u64,
    pub template: bool,
    pub has_tint: bool,
    pub fallback_tint: u32,
}

type Resolve = extern "C" fn(char_p::Raw, char_p::Raw, f64, f64, f64, u32) -> HostPicture;
thread_local! { static RESOLVE: Cell<Option<Resolve>> = const { Cell::new(None) }; }

#[ffi_export]
pub fn loom_host_page_image_source(source: Option<Resolve>) {
    RESOLVE.set(source);
}

#[derive(Default)]
pub struct NamedPictures {
    session: u64,
    pub proof_appearance: Option<bool>,
    catalog: std::collections::HashMap<String, HostPicture>,
    symbols: Vec<u32>,
    owned: Vec<still::DerivedImage>,
    samples: Samples,
    reported: HashSet<String>,
    pub missing: std::collections::BTreeSet<String>,
    revision: Option<Revision>,
}

impl NamedPictures {
    fn release(&mut self) {
        if super::STORE
            .try_with(|s| s.borrow().generation == self.session)
            .unwrap_or(false)
        {
            for id in self.symbols.drain(..) {
                symbol::loom_image_symbol_close(id);
            }
            for image in self.owned.drain(..) {
                still::loom_image_close_derived(image);
            }
        } else {
            self.symbols.clear();
            self.owned.clear();
        }
    }

    pub fn prepare(&mut self, rows: &mut PageImages, page: &Snapshot<'_, '_>) -> Result<(), Error> {
        let revision = Revision::from(page);
        if self.revision != Some(revision) {
            self.release();
            self.catalog.clear();
            self.session = loom_image_session();
            self.samples.begin_frame();
            self.missing.clear();
        }
        rows.prepare(page, Affine::IDENTITY, |request| {
            self.resolve(request, page.layout.layout.scale)
        })?;
        self.revision = Some(revision);
        Ok(())
    }

    fn resolve(
        &mut self,
        request: &ImageRequest<'_>,
        scale: f64,
    ) -> Result<Option<ImageAsset>, Error> {
        if request.name.is_empty() {
            return Ok(None);
        }
        let frame = request.shape.frame;
        let name = char_p::Box::try_from(request.name.to_string()).ok();
        let mode = char_p::Box::try_from(request.mode.to_string()).ok();
        let mut image = RESOLVE
            .get()
            .zip(name.as_ref())
            .zip(mode.as_ref())
            .map(|((resolve, name), mode)| {
                resolve(
                    name.as_ref().into(),
                    mode.as_ref().into(),
                    frame.width,
                    frame.height,
                    scale,
                    request.current_rgba,
                )
            })
            .unwrap_or_default();
        if image.ticket != 0 {
            self.owned.push(still::DerivedImage {
                id: image.id,
                ticket: image.ticket,
            });
        }
        if image.id == 0 && let Some(dark) = self.proof_appearance {
            let name = request.name.as_ref();
            image = *self.catalog.entry(name.to_owned()).or_insert_with(|| {
                let picture = proof_pictures::picture(name, dark).unwrap_or_default();
                if picture.ticket != 0 {
                    self.owned.push(still::DerivedImage { id: picture.id, ticket: picture.ticket });
                }
                picture
            });
        }
        if image.id == 0
            && let Some(name) = name.as_ref()
        {
            let made = symbol::loom_image_symbol(
                name.as_ref(),
                (frame.width.min(frame.height) * 0.8) as f32,
                400.,
                scale as f32,
                false,
            );
            if made.id != 0 {
                self.symbols.push(made.id);
                image = HostPicture {
                    id: made.id,
                    width: made.w.into(),
                    height: made.h.into(),
                    template: true,
                    ..Default::default()
                };
            }
        }
        if image.id == 0 {
            let name = request.name.as_ref();
            self.missing.insert(name.to_owned());
            if self.reported.insert(name.to_owned()) {
                eprintln!("missing picture {name:?}");
            }
            return Ok(None);
        }
        let tint = request.tint_rgba.or_else(|| {
            (image.template && !request.original_colors).then_some(request.accent_rgba)
        }).or(image.has_tint.then_some(image.fallback_tint));
        let mut id = image.id;
        if request.grayscale && tint.is_none() {
            id = self.samples.gray(id).unwrap_or(id);
        }
        let id = self.samples.picture(
            id,
            request.sampling,
            [frame.width * scale, frame.height * scale],
        );
        Ok(Some(ImageAsset {
            handle: id,
            size: Size {
                width: image.width,
                height: image.height,
            },
            tint,
            time: 0.,
            grows: 1.,
            viewport: None,
        }))
    }
}

impl Drop for NamedPictures {
    fn drop(&mut self) {
        self.release();
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use loom_render::{Frame, list::BoxShape, text::Value};

    #[test]
    fn missing_images_leave_other_named_images_drawable() {
        let _guard = super::super::tests::exclusive();
        let mut images = NamedPictures::default();
        images.session = loom_image_session();
        let mut request = ImageRequest {
            identity: Default::default(),
            name: "not/a/known-picture".into(),
            shape: BoxShape {
                frame: Frame {
                    x: 0.,
                    y: 0.,
                    width: 24.,
                    height: 24.,
                },
                ..Default::default()
            },
            placement: Default::default(),
            sampling: Default::default(),
            mode: "".into(),
            tint_rgba: None,
            current_rgba: 0x000000ff,
            accent_rgba: 0x224466ff,
            tint: Value::Null,
            symbol: Value::Null,
            grayscale: false,
            original_colors: false,
        };
        assert!(images.resolve(&request, 1.).unwrap().is_none());
        assert!(images.resolve(&request, 1.).unwrap().is_none());
        assert_eq!(images.missing.len(), 1);
        request.name = "lock.fill".into();
        let asset = images.resolve(&request, 2.).unwrap().unwrap();
        assert_eq!(asset.tint, Some(0x224466ff));
        assert!(asset.size.width > 0. && asset.size.height > 0.);
    }
}
