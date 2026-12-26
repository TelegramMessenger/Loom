use gpui::{
    Bounds, DevicePixels, Font, FontData, FontId, FontMetrics, FontRun, GenericFontFamily, GlyphId, Hsla, LineLayout, MissingGlyphSink, Pixels, PlatformTextSystem, RenderGlyphParams, SharedString,
    Size, TextRenderingMode,
};
use gpui_renderer_wgpu::CosmicTextSystem;
use memmap2::Mmap;
use std::{
    borrow::Cow,
    fs::{self, File},
    path::Path,
    sync::{Arc, OnceLock},
};

const FOLDER: &str = "/system/fonts";
const FAMILY: &str = "Roboto";
const MONOSPACED: &str = "Droid Sans Mono";
const SERIF: &str = "Noto Serif";
const FIRST: [&str; 5] = ["Roboto-Regular.ttf", "DroidSansMono.ttf", "NotoSerif-Regular.ttf", "NotoColorEmoji.ttf", "NotoColorEmojiFlags.ttf"];

struct AndroidTextSystem(CosmicTextSystem);

impl PlatformTextSystem for AndroidTextSystem {
    fn add_fonts(&self, fonts: Vec<Cow<'static, [u8]>>) -> anyhow::Result<()> {
        self.0.add_fonts(fonts)
    }

    fn set_missing_glyph_sink(&self, sink: Option<Arc<dyn MissingGlyphSink>>) {
        self.0.set_missing_glyph_sink(sink);
    }

    fn all_font_names(&self) -> Vec<String> {
        self.0.all_font_names()
    }

    fn font_id(&self, font: &Font) -> anyhow::Result<FontId> {
        let named = |family: &'static str| self.0.font_id(&Font { family: family.into(), ..font.clone() });
        match font.family.as_ref() {
            ".AppleSystemUIFontMonospaced" => named(MONOSPACED),
            ".AppleSystemUIFontSerif" => named(SERIF),
            _ => self.0.font_id(font),
        }
        .or_else(|_| named(FAMILY))
    }

    fn generic_font_family(&self, family: GenericFontFamily) -> Option<SharedString> {
        self.0.generic_font_family(family)
    }

    fn font_data(&self, font: FontId) -> Option<FontData> {
        self.0.font_data(font)
    }

    fn fallback_font(&self, font: FontId, character: char, excluded: &[FontId]) -> Option<FontId> {
        self.0.fallback_font(font, character, excluded)
    }

    fn prewarm_fonts(&self, fonts: &[FontId]) {
        self.0.prewarm_fonts(fonts);
    }

    fn font_metrics(&self, font: FontId) -> FontMetrics {
        self.0.font_metrics(font)
    }

    fn typographic_bounds(&self, font: FontId, glyph: GlyphId) -> anyhow::Result<Bounds<f32>> {
        self.0.typographic_bounds(font, glyph)
    }

    fn advance(&self, font: FontId, glyph: GlyphId) -> anyhow::Result<Size<f32>> {
        self.0.advance(font, glyph)
    }

    fn glyph_for_char(&self, font: FontId, character: char) -> Option<GlyphId> {
        self.0.glyph_for_char(font, character)
    }

    fn glyph_raster_size(&self, params: &RenderGlyphParams) -> Pixels {
        self.0.glyph_raster_size(params)
    }

    fn glyph_raster_bounds(&self, params: &RenderGlyphParams) -> anyhow::Result<Bounds<DevicePixels>> {
        self.0.glyph_raster_bounds(params)
    }

    fn rasterize_glyph(&self, params: &RenderGlyphParams, bounds: Bounds<DevicePixels>) -> anyhow::Result<(Size<DevicePixels>, Vec<u8>)> {
        self.0.rasterize_glyph(params, bounds)
    }

    fn layout_line(&self, text: &str, size: Pixels, runs: &[FontRun]) -> LineLayout {
        self.0.layout_line(text, size, runs)
    }

    fn recommended_rendering_mode(&self, font: FontId, size: Pixels) -> TextRenderingMode {
        self.0.recommended_rendering_mode(font, size)
    }

    fn glyph_dilation_for_color(&self, color: Hsla) -> u8 {
        self.0.glyph_dilation_for_color(color)
    }
}

fn is_fallback(name: &str) -> bool {
    name.starts_with("NotoSans") || name.starts_with("NotoNaskhArabicUI") || name.starts_with("NotoNaskhArabic-")
}

fn map(path: &Path) -> std::io::Result<&'static [u8]> {
    let file = File::open(path)?;
    let bytes = unsafe { Mmap::map(&file)? };
    Ok(Box::leak(Box::new(bytes)))
}

fn load() -> Arc<dyn PlatformTextSystem> {
    let system = Arc::new(AndroidTextSystem(CosmicTextSystem::new_without_system_fonts(FAMILY)));
    let folder = Path::new(FOLDER);
    let listed = fs::read_dir(folder).into_iter().flatten().flatten().filter_map(|entry| entry.file_name().into_string().ok());
    let mut others: Vec<String> = listed.filter(|name| is_fallback(name)).collect();
    others.sort();
    let names = FIRST.into_iter().map(str::to_owned).chain(others);
    let fonts: Vec<Cow<'static, [u8]>> = names.filter_map(|name| map(&folder.join(name)).ok().map(Cow::Borrowed)).collect();
    log::info!("{} fonts", fonts.len());
    if let Err(error) = system.add_fonts(fonts) {
        log::error!("fonts: {error:#}");
    }
    system
}

pub fn system() -> Arc<dyn PlatformTextSystem> {
    static SYSTEM: OnceLock<Arc<dyn PlatformTextSystem>> = OnceLock::new();
    SYSTEM.get_or_init(load).clone()
}
