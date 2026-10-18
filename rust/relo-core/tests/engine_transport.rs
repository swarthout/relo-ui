use relo_core::{decode_engine_value, decode_value};

#[test]
fn engine_tree_transport_has_its_own_bounded_depth() {
    let nested = |depth: usize| format!("{}0{}", "[".repeat(depth), "]".repeat(depth));
    assert!(decode_value(&nested(64)).is_ok());
    assert!(decode_value(&nested(65)).is_err());
    assert!(decode_engine_value(&nested(256)).is_ok());
    assert!(decode_engine_value(&nested(513)).is_err());
    assert!(decode_engine_value(r#"{"x":1,"x":2}"#).is_err());
}

#[test]
fn binding_preflight_inspects_code_in_inactive_branches_but_not_strings() {
    use relo_core::document::CompiledDocument;
    use serde_json::{Map, json};
    let source = r#"<Column><Text text="host.literal"/><View if="false"><Text bind-text="host.required"/></View><Button title="Literal" on-press="let message be 'host.quoted'"/></Column>"#;
    let document = CompiledDocument::compile(source, Map::new()).unwrap();
    let requirements = document.validate(None).unwrap();
    assert_eq!(
        requirements.bindings.into_iter().collect::<Vec<_>>(),
        ["required"]
    );
    let source = r#"<Toggle model="host.enabled"/><Text/>"#;
    assert!(CompiledDocument::compile(source, Map::new()).is_err());
    let document = CompiledDocument::compile(r#"<Column><Toggle model="host.enabled"/><Button title="Write" on-press="set host.name to 'Ada'"/><Text bind-text="host['indexed']"/></Column>"#, json!({}).as_object().unwrap().clone()).unwrap();
    let requirements = document.validate(None).unwrap();
    assert_eq!(
        requirements.bindings.into_iter().collect::<Vec<_>>(),
        ["enabled", "indexed", "name"]
    );
}

#[test]
fn component_expansion_cannot_create_a_tree_deeper_than_the_renderers_accept() {
    use relo_core::{
        document::{CompiledDocument, Registrations},
        preparation::PreparedSession,
    };
    use serde_json::Map;
    let definitions = (0..130)
        .map(|index| {
            let child = if index == 129 {
                r#"<Text text="Leaf"/>"#.to_string()
            } else {
                format!("<Level{}/>", index + 1)
            };
            format!(r#"<Component name="Level{index}"><Column>{child}</Column></Component>"#)
        })
        .collect::<String>();
    let source = format!("<UI>{definitions}<Level0/></UI>");
    let result = CompiledDocument::compile(&source, Map::new())
        .and_then(|document| PreparedSession::new(document, Registrations::default(), Map::new()));
    assert!(matches!(result, Err(error) if error.code == "limitExceeded"));
}
