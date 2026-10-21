use relo_core::{
    document::{CompiledDocument, Registrations},
    preparation::PreparedSession,
};
use serde_json::{Map, json};

fn candidate(source: &str) -> bool {
    let document =
        CompiledDocument::compile(source, json!({"tokens":{}}).as_object().unwrap().clone())
            .unwrap();
    let session = PreparedSession::new(document, Registrations::default(), Map::new()).unwrap();
    session.stage.graph.children[0].layout_only
}
#[test]
fn only_statically_safe_inert_containers_can_flatten() {
    assert!(candidate(
        r#"<Column><Row class="gap-2 p-3"><Text text="Static"/><Icon name="heart"/></Row></Column>"#
    ));
    for inner in [
        r#"<Row class="bg-surface"><Text text="Paint"/></Row>"#,
        r#"<Row bind-class="'gap-2'"><Text text="Dynamic"/></Row>"#,
        r#"<Row ref="row"><Text text="Ref"/></Row>"#,
        r#"<Row><TextField label="Editor" value="draft"/></Row>"#,
        r#"<Row><Button title="Action"/></Row>"#,
        r#"<Row><View if="false"><TextField label="Potential editor" value="draft"/></View></Row>"#,
        r#"<Row class="enter:opacity-0"><Text text="Presence"/></Row>"#,
        r#"<Row><Text text="Label" label="Explicit semantics"/></Row>"#,
    ] {
        assert!(!candidate(&format!("<Column>{inner}</Column>")), "{inner}");
    }
}
#[test]
fn named_component_roots_materialize_even_with_empty_invocation_classes() {
    assert!(!candidate(
        r#"<UI><Component name="Badge"><Row class="gap-2"><Text text="Badge"/></Row></Component><Column><Badge ref="badge"/></Column></UI>"#
    ));
}

#[test]
fn dynamic_theme_recipes_block_flattening_but_constant_themes_do_not() {
    assert!(!candidate(
        r#"<Theme bind-tokens="data.tokens"><Row class="gap-2"><Text text="Dynamic theme"/></Row></Theme>"#
    ));
    assert!(candidate(
        r#"<Theme bind-tokens="{}"><Row class="gap-2"><Text text="Constant theme"/></Row></Theme>"#
    ));
}
