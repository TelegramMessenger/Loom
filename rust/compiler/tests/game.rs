#![forbid(unsafe_code)]

use loom_compiler::{Options, Trust, compile_with_assets, libraries::Libraries};

#[test]
fn binary_assets_use_the_caller_resolver() {
    let libraries = Libraries::standard();
    let options = Options {
        trust: Trust::App,
        prelude: None,
        libraries: &libraries,
        resolver: None,
        source_id: Some("levels/main.loom"),
        lints: true,
        pixels: false,
    };
    let source = "spritesheet hero(aseprite: \"hero.ase\")\nSprite(\"hero\")";
    let load = |path: &str, importer: Option<&str>| {
        assert_eq!(path, "hero.ase");
        assert_eq!(importer, Some("levels/main.loom"));
        let mut bytes = vec![0u8; 144];
        for (offset, n) in
            [(0, 144u16), (4, 0xa5e0), (6, 1), (8, 2), (10, 2), (12, 32), (14, 3), (128, 16), (132, 0xf1fa), (136, 100)]
        {
            bytes[offset..offset + 2].copy_from_slice(&n.to_le_bytes());
        }
        Ok(bytes)
    };
    let compiled = compile_with_assets(source, &options, &|_| None, &load, None, false).unwrap();
    assert_eq!(compiled.document.nodes.len(), 1);
    let bad = compile_with_assets(source, &options, &|_| None, &|_, _| Ok(vec![0; 16]), None, false).err().unwrap();
    assert!(bad.message.starts_with("spritesheet aseprite: "));
    assert_eq!((bad.line, bad.column), (1, 13));
}

#[test]
fn sprite_atlases_resolve_declared_pixels_before_image_files() {
    let libraries = Libraries::standard();
    let options = Options {
        trust: Trust::Untrusted,
        prelude: None,
        libraries: &libraries,
        resolver: None,
        source_id: None,
        lints: false,
        pixels: false,
    };
    let source = r##"pixels art(size: [2, 1], palette: ["r": "#ff0000"], data: "rr")
spritesheet hero(image: "art.png", frame: 1)
Sprite("hero")"##;
    assert!(loom_compiler::compile(source, &options).is_ok());
    let invalid = source.replace("[2, 1]", "[513, 1]");
    assert_eq!(
        loom_compiler::compile(&invalid, &options).err().unwrap().message,
        "pixels size: is [width, height], each 1…512"
    );
}
