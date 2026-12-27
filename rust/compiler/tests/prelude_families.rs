#![forbid(unsafe_code)]

use loom_compiler::Prelude;

#[test]
fn build_inputs_include_core_and_transitive_family_dependencies_in_declaration_order() {
    let core = "component Core() { Required() }";
    let required = "component Required() { Text(\"needed\") }\n";
    let unused = "component Unused() { Text(\"unused\") }";
    let first = "component First() { Second() }";
    let second = "component Second() { First() }\n";
    let source = format!("{core}\n//@family base family\n{required}\n//@family unused\n{unused}\n//@family first \n{first}\n//@family second\n{second}");
    let prelude = Prelude::parse(&source).unwrap();
    assert_eq!(prelude.families_referencing(["Text(\"plain\")"]), [("base family", required)]);
    assert_eq!(
        prelude.families_referencing(["Text(\"plain\")", "First() Second()"]),
        [("base family", required), ("first ", first), ("second", second)]
    );
}
