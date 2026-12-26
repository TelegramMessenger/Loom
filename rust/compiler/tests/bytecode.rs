#![forbid(unsafe_code)]

use loom_compiler::{
    Options, compile,
    libraries::{Libraries, Library},
};

#[test]
fn omitted_parameters_mean_zero_arguments() {
    let lib = Library::from_json(r#"{"name":"skin","functions":[{"name":"account","kind":"source"}]}"#).unwrap();
    assert_eq!(lib.functions[0].arity(), 0..=0);
    for value in ["false", "0", "{}", "null"] {
        let json = format!(r#"{{"name":"skin","functions":[{{"name":"account","parameters":{value}}}]}}"#);
        assert!(Library::from_json(&json).is_err());
    }
}

#[test]
fn swift_wire_format() {
    let libraries = Libraries::standard();
    let options = Options {
        trust: loom_compiler::Trust::App,
        prelude: None,
        libraries: &libraries,
        resolver: None,
        source_id: None,
        lints: true,
        pixels: false,
    };
    let cases = [
        ("Text(\"Hi\")\n", "4c4f4f4d0400020002486900000000000103000100000501000000000700"),
        ("VStack {}\n", "4c4f4f4d04000100000000000001000000000000000700"),
        ("state x = -7\nText(str(x))\n", "4c4f4f4d040002000178000101030d00010201000901010001030001000100000000000700"),
        (
            "state x = [a: 1, b: true]\nText(str(x.a))\n",
            "4c4f4f4d0600040001780161016201020203000101080003020200010301000302090101000103000100010000000000070000",
        ),
        (
            "state x = false\nToggle(\"x\", $x)\n",
            "4c4f4f4d0400020001780001010100000002030001000005010008000125020001000100000700",
        ),
        (
            "state x = \"\"\nText(x).onTap { x = \"done\" }\n",
            "4c4f4f4d04000300017804646f6e650001010500000201010001000502010100000101030002000100230300000000000700",
        ),
        (
            "Text(\"Hi\").pixelSnap(false).hitThrough()\n",
            "4c4f4f4d0600030002486909706978656c536e617001010200000000000103000300000501fc0001e200020000000008000200",
        ),
        ("Text(\"Hi\").busy(true)\n", "4c4f4f4d09000200024869000000000000010300020000050103040200000000070000"),
        (
            "state t = 1\nText(formatDate(t))\n",
            "4c4f4f4d0700020001740000010103020001020100093901000103000100010000000000070000",
        ),
        (
            "state x = 1\nText(str(x > 0 && x < 3))\n",
            "4c4f4f4d0a000200017800000101030200010801000003000609120b0701000003060607090101000103000100010000000000070000",
        ),
        (
            "import text\nstate s = \"\"\nText(str(text.measure(s)))\n",
            "4c4f4f4d0400030001730c746578742e6d65617375726500010105000102010301000d00010901010001030001000100000000000700",
        ),
        (
            "Text(\"a\")\nText(\"b\")\n",
            "4c4f4f4d0400030001610162000000000003030001000005010003000100000502000000000200010200000700",
        ),
        ("Text(\"😀\")\n", "4c4f4f4d0400020004f09f988000000000000103000100000501000000000700"),
        (
            "Text(\"ok\").onAppear { emit(\"shown\") }\n",
            "4c4f4f4d090003000573686f776e026f6b0000000000010104010001030002000005020b070000000000070000",
        ),
        (
            "inline for x, i in [\"a\",\"b\"] { Text(x + str(i)) }\n",
            "4c4f4f4d04000300026130026231000000000003030001000005010003000100000502000000000200010200000700",
        ),
        (
            "inline for r in [[xs: [1,2]],[xs: [3]]] { inline for x in r.xs { Text(str(x)) } }\n",
            "4c4f4f4d04000400013101320133000000000004030001000005010003000100000502000300010000050300000000030001020300000700",
        ),
        (
            "inline for r, i in [[name: \"first\"], [value: \"second\"]] { if r.name != nil { Text(r.name) } else { Text(r.value) } }\n",
            "4c4f4f4d04000300056669727374067365636f6e64000000000003030001000005010003000100000502000000000200010200000700",
        ),
        (
            "Text(\"a\").glass(4).glassGroup().aboveNatives(true, inScroll: false)\n",
            "4c4f4f4d060007000161086d6174657269616c0672616469757305676c61737308696e5363726f6c6c0576616c756502020203020506000000000001030004000005015700080005040308c7000300c9000801010200000000070000",
        ),
        (
            "Text(\"test\").markdown().hardEdges().selectable().zIndex(2)\n",
            "4c4f4f4d04000200047465737400000000000103000500000501430002960002380002ae000304000000000700",
        ),
        (
            "InfiniteProgress(nil).backdrop(material: \"menu\", blur: 2)\n",
            "4c4f4f4d0600040004626c7572086d6174657269616c046d656e7501020102000000000001200002760000570008000304050300000000070000",
        ),
        (
            "Text(\"x\").mask(shape: \"circle\")\n",
            "4c4f4f4d04000300017806636972636c65000000000001030002000005014f000502000000000700",
        ),
        (
            "Text(\"a\").mask { Circle() }\n",
            "4c4f4f4d04000300016107636f6e74656e7400000000000403000100000501001200000002000161000201010200014f0005020200020300000700",
        ),
        (
            "inline for x in [[values: [1, 2, 3]]] { if any(slice(x.values, 0, 2), v => v == 2) { Text(str(x.values.count)) } }\n",
            "4c4f4f4d04000200013300000000000103000100000501000000000700",
        ),
        (
            "state text = \"\"\ncomponent Field(row) { TextField(text: row.input) }\nField(row: [input: $text])\n",
            "4c4f4f4d040002000474657874000101050000000001090001250200000000000700",
        ),
        (
            "state text = \"\"\ncomponent Field(items) { TextField(text: items[0].input) }\nField(items: [[input: $text]])\n",
            "4c4f4f4d040002000474657874000101050000000001090001250200000000000700",
        ),
        (
            "state x = 0\nText(str(x)).onChange(of: x) { emit(\"changed\", newValue, oldValue) }\n",
            "4c4f4f4d090003000178076368616e6765640000010103000004020100090101010100010200010201010104020202030103000300010014050115070000000000070000",
        ),
        (
            "Text(\"x\").kerning(2).preventsCapture(true)\n",
            "4c4f4f4d09000200017800000000000001030003000005010f040304a4000200000000070000",
        ),
        ("StepSlider(1)\n", "4c4f4f4d040001000000000000011600011e000302000000000700"),
        (
            "Text(color(\"accent\", setAlpha: 0.25))\n",
            "4c4f4f4d040002000c616363656e74403d302e323500000000000103000100000501000000000700",
        ),
        (
            "state list = []\non add(data) { for x in data { list.append(x) } }\nText(\"a\")\n",
            "4c4f4f4d08000400046c6973740161036164640000010106000006030202000302060001020304020202010900010607030201020204020200096f010100030003030a01040a02050f01010702030a03030100010f0200020a02000f01010300010000050200000103010000070000",
        ),
        (
            "state modal = true\nmeta presentation = modal ? \"modal\" : \"push\"\nText(\"ok\")\n",
            "4c4f4f4d06000600056d6f64616c04707573680c70726573656e746174696f6e026f6b0b6f70656e696e674d657461010103000101020001050100080400050107050005020101040301000103000100000504000001050000000800050100",
        ),
        (
            "state tag = \"x\"\nmeta analytics = tag\nmeta presentation = tag + \".view\"\nText(tag)\n",
            "4c4f4f4d06000800037461670178052e7669657709616e616c79746963730c70726573656e746174696f6e0b6f70656e696e674d65746106782e766965770102040500010105020002010100030100000503060001020404010004050101010300010001000000010600000008000502050700",
        ),
        (
            "Particles(image: \"star\", shape: \"circle\", mode: \"surface\", birthRate: 4)\n",
            "4c4f4f4d060008000962697274685261746505696d616765046d6f64650573686170650473746172077375726661636506636972636c6501040102030400000000000119000152000800030805050506050700000000070000",
        ),
        (
            "Text(\"x\").accessibility(role: \"radioGroup\")\n",
            "4c4f4f4d0400030001780a726164696f47726f75700000000000010300020000050145000502000000000700",
        ),
        ("Text(\"🏻\")\n", "4c4f4f4d0400020004f09f8fbb00000000000103000100000501000000000700"),
        ("Text(\"́a\")\n", "4c4f4f4d0400020003cc816100000000000103000100000501000000000700"),
        ("Text(\"hey\\(1)🏻\")\n", "4c4f4f4d040002000868657931f09f8fbb00000000000103000100000501000000000700"),
    ];
    for (source, expected) in cases {
        let result = compile(source, &options).unwrap();
        let bytes = result.document.encoded().unwrap();
        let hex: String = bytes.iter().map(|b| format!("{b:02x}")).collect();
        assert_eq!(hex, expected, "{source}");
    }
}
