use relo_core::{
    document::{CompiledDocument, Registrations},
    preparation::PreparedSession,
};
use serde_json::{Value, json};

fn expand(value: &mut Value, previous: &Value) {
    let themes = value["themes"].as_array().unwrap().clone();
    fn find<'a>(node: &'a Value, id: &str) -> Option<&'a Value> {
        if node["id"] == id {
            return Some(node);
        }
        node["children"]
            .as_array()
            .unwrap()
            .iter()
            .find_map(|child| find(child, id))
    }
    fn visit(node: &mut Value, themes: &[Value], previous: &Value) {
        if let Some(id) = node["reuse"].as_str() {
            *node = find(&previous["graph"], id).unwrap().clone();
            return;
        }
        node["theme"] = themes[node["theme"].as_u64().unwrap() as usize].clone();
        for child in node["children"].as_array_mut().unwrap() {
            visit(child, themes, previous);
        }
    }
    visit(&mut value["graph"], &themes, previous);
    value.as_object_mut().unwrap().remove("themes");
}

#[test]
fn compact_host_themes_round_trip_scopes_and_transactional_updates() {
    let document = CompiledDocument::decode(&json!({"source":
        "<Column><Theme bind-tokens=\"{colors:{brand:'#123456'}}\"><Column><Text bind-text=\"data.title\"/><Theme bind-tokens=\"{colors:{brand:'#654321'}}\"><Text text=\"Nested\"/></Theme><Text text=\"Sibling\"/></Column></Theme><Text text=\"Outside\"/></Column>",
        "data":{"title":"Before"}}).to_string()).unwrap();
    let mut session =
        PreparedSession::new(document, Registrations::default(), Default::default()).unwrap();
    let native = session.stage.public_value();
    let mut compact = session.stage.compact_value();
    assert_eq!(compact["themes"].as_array().unwrap().len(), 3);
    expand(&mut compact, &native);
    assert_eq!(compact, native);
    session.compact_transport = true;
    let mut candidate = session
        .prepare_update(json!({"title":"After"}).as_object().unwrap().clone(), false)
        .unwrap();
    let token = candidate["token"].as_u64().unwrap();
    assert_eq!(session.stage.public_value(), native);
    expand(&mut candidate, &native);
    candidate.as_object_mut().unwrap().remove("token");
    session.commit(token).unwrap();
    assert_eq!(candidate, session.stage.public_value());
    assert!(session.stage.public_value().get("themes").is_none());
    // Compaction must not lower the existing retained-value limit's accounting.
    let payload = session.stage.public_value();
    let expected: usize = ["graph", "native_inputs", "native_sources"]
        .iter()
        .map(|key| payload[key].to_string().len())
        .sum();
    assert_eq!(session.stage.retained_bytes(), expected);
    let state = json!({"draft":"quotes: \"; unicode: é🚀; newline: \n"});
    session
        .stage
        .states
        .insert("mutable-state".into(), state.as_object().unwrap().clone());
    assert_eq!(
        session.stage.retained_bytes(),
        expected + state.to_string().len()
    );
}
