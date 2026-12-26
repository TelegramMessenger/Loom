use loom_compiler::{Builtin, PropKey};

pub const VIEWS: &[&str] = &[
    "VStack",
    "HStack",
    "ZStack",
    "Text",
    "Image",
    "Spacer",
    "Divider",
    "Button",
    "Toggle",
    "TextField",
    "SearchField",
    "TokenField",
    "Slider",
    "Progress",
    "ScrollView",
    "Pager",
    "List",
    "LazyGrid",
    "Grid",
    "Rect",
    "Circle",
    "Path",
    "MetalView",
    "Group",
    "Wrap",
    "Spinner",
    "StepSlider",
    "Media",
    "Scene3D",
    "Particles",
    "Segments",
    "ViewThatFits",
    "RadialProgress",
    "InfiniteProgress",
    "VoiceBlob",
    "PieChart",
    "Chart",
    "ChartPreview",
    "ChartLegend",
    "Svg",
    "Span",
    "Physics",
    "Mesh",
    "Light",
    "Voxels",
    "Terrain",
    "Model",
    "GlyphGrass",
    "Particles3D",
    "Emitter3D",
    "Sprites3D",
    "NavGrid",
    "Panel3D",
    "FireTimer",
    "TimePicker",
    "ColorPicker",
    "CodeField",
    "KeyEntry",
    "GlassWave",
];
pub const KEYWORDS: &[&str] = &[
    "after",
    "animate",
    "async",
    "await",
    "catch",
    "component",
    "content",
    "debounce",
    "else",
    "emit",
    "enum",
    "every",
    "exclusive",
    "false",
    "for",
    "from",
    "func",
    "id",
    "if",
    "import",
    "in",
    "key",
    "let",
    "meta",
    "nil",
    "pixels",
    "requires",
    "return",
    "shader",
    "slot",
    "spritesheet",
    "state",
    "throttle",
    "tilemap",
    "title",
    "true",
    "try",
    "type",
    "var",
    "voxels",
    "withAnimation",
];

pub fn reference() -> String {
    let mut out = format!(
        "# Loom reference (generated from the running engine)\n\n## Views\n\n{}\n\n",
        VIEWS.join(", ")
    );
    let mut props: Vec<_> = PropKey::ALL
        .iter()
        .filter(|p| !p.is_internal())
        .map(|p| p.name())
        .collect();
    props.sort_unstable();
    out.push_str(&format!(
        "## Properties (use as `.name(value)` or `name:`)\n\n{}\n\n",
        props.join(", ")
    ));
    let mut aliases: Vec<_> = PropKey::aliases()
        .iter()
        .map(|(a, p)| format!("{a} → {}", p.name()))
        .collect();
    aliases.sort();
    out.push_str(&format!("Aliases: {}\n\n", aliases.join(", ")));
    out.push_str("Shorthand modifiers: bold(), fillWidth(), fillHeight(), grow(), border(), shadow(), animation(), padding(h:v:top:bottom:leading:trailing:), margin(h:v:top:bottom:leading:trailing:), lineHeight(n)/lineHeight(points:), cornerRadius(topLeading:topTrailing:bottomLeading:bottomTrailing:), border(color, top:bottom:leading:trailing:), border(color, width, dash:), frame(width:height:min…:max…:), offset(x:y:), font(size:weight:)\n\n");
    let functions: Vec<_> = Builtin::ALL
        .iter()
        .filter(|b| b.name() != "entries")
        .map(|b| b.name())
        .collect();
    out.push_str(&format!("## Functions\n\n{} (aliases: len, string, tr, sorted, reversed, where)\n\nWith a lambda (`x => e`, `(x, i) => e`): map, filter, sum, sortBy, any, all, count, first, findIndex, minBy, maxBy, reduce, groupBy, find\n\n",functions.join(", ")));
    out.push_str(&format!("## Keywords\n\n{}\n\n", KEYWORDS.join(", ")));
    out
}
