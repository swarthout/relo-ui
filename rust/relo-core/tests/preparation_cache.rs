use relo_core::{
    document::{CompiledDocument, Registrations},
    preparation::{PreparedSession, prepare},
};
use serde_json::json;
use std::sync::Arc;

#[test]
fn nested_for_and_list_bindings_share_base_props_without_shadowing_outer_items() {
    let source = r#"<UI><Component name="Rows" props="items,payload"><Column>
      <For each="row" in="props.items" key="row.id"><For each="cell" in="row.cells" key="cell.id">
        <Text bind-text="props.payload.title + row.name + cell.name"/>
      </For></For>
      <List bind-items="props.items"><Item name="row" key="row.id"><Text bind-text="row.name"/></Item></List>
    </Column></Component><Rows bind-items="data.items" bind-payload="data.payload"/></UI>"#;
    let data = json!({"items":[
      {"id":"one","name":"One","cells":[{"id":"a","name":"A"},{"id":"b","name":"B"}]},
      {"id":"two","name":"Two","cells":[{"id":"a","name":"A"},{"id":"b","name":"B"}]}
    ],"payload":{"title":"Title","large":(0..1000).collect::<Vec<_>>()}});
    let document = CompiledDocument::compile(source, data.as_object().unwrap().clone()).unwrap();
    let session =
        PreparedSession::new(document, Registrations::default(), Default::default()).unwrap();
    let children = &session.stage.graph.children;
    assert_eq!(
        children[..4]
            .iter()
            .map(|node| node.props["text"].as_str().unwrap())
            .collect::<Vec<_>>(),
        ["TitleOneA", "TitleOneB", "TitleTwoA", "TitleTwoB"]
    );
    let first = &session.stage.targets[&children[0].id].env;
    for child in children[..4].iter().chain(children[4].children.iter()) {
        assert!(Arc::ptr_eq(
            &first.values,
            &session.stage.targets[&child.id].env.values
        ));
    }
    let second = &session.stage.targets[&children[1].id].env;
    assert!(Arc::ptr_eq(
        &first.iteration_values["row"],
        &second.iteration_values["row"]
    ));
}

#[test]
fn isolated_graph_branches_share_storage_but_late_refs_resolve_to_current_targets() {
    let source = r#"<UI>
      <Component name="Static"><Column><Text text="1"/><Text text="2"/><Text text="3"/>
        <Text text="4"/><Text text="5"/><Text text="6"/><Text text="7"/></Column></Component>
      <Component name="Label"><Column><Text target="editor" text="Editor"/><Static/></Column></Component>
      <Column><Static/><Label/><TextField ref="editor" bind-key="data.key" value=""/></Column>
    </UI>"#;
    let document =
        CompiledDocument::compile(source, json!({"key":"first"}).as_object().unwrap().clone())
            .unwrap();
    let mut session =
        PreparedSession::new(document, Registrations::default(), Default::default()).unwrap();
    let old = session.stage.graph.clone();
    let candidate = session
        .prepare_update(json!({"key":"second"}).as_object().unwrap().clone(), false)
        .unwrap();
    session
        .commit(candidate["token"].as_u64().unwrap())
        .unwrap();
    let current = &session.stage.graph;
    assert!(Arc::ptr_eq(
        &old.children[0].children,
        &current.children[0].children
    ));
    assert_ne!(old.children[2].id, current.children[2].id);
    assert_eq!(
        old.children[1].children[0].label_target.as_ref(),
        Some(&old.children[2].id)
    );
    assert_eq!(
        current.children[1].children[0].label_target.as_ref(),
        Some(&current.children[2].id)
    );
}

#[test]
fn warm_primitive_preparation_matches_cold_and_revalidates_changed_inputs() {
    let source = r#"<Theme bind-tokens="data.tokens"><Column>
      <Text bind-text="data.title" bind-class="data.classes"/>
      <For each="item" in="data.items" key="item"><Icon bind-paths="data.paths"/></For>
      <TextField bind-enabled="data.enabled" label="Draft"/>
    </Column></Theme>"#;
    let base = json!({"tokens":{"colors":{"rc-brand":"#123456"}},"title":"First",
        "classes":"text-rc-brand", "items":[1,2], "paths":["M0 0L12 12"], "enabled":true});
    let document = CompiledDocument::compile(source, base.as_object().unwrap().clone()).unwrap();
    let registrations = Registrations::default();
    let mut session =
        PreparedSession::new(document.clone(), registrations.clone(), Default::default()).unwrap();
    for field in ["title", "paths", "items", "tokens", "classes"] {
        let mut data = base.clone();
        data[field] = match field {
            "title" => json!("Changed"),
            "paths" => json!(["M1 1L24 24"]),
            "items" => json!([2, 3, 1]),
            "tokens" => json!({"colors":{"rc-brand":"#654321"}}),
            _ => json!("text-rc-brand font-bold"),
        };
        let data = data.as_object().unwrap().clone();
        let cold = prepare(
            &document,
            &data,
            session.stage.states(),
            &registrations,
            session.host(),
        )
        .unwrap();
        let mut candidate = session.prepare_update(data, false).unwrap();
        let token = candidate
            .as_object_mut()
            .unwrap()
            .remove("token")
            .unwrap()
            .as_u64()
            .unwrap();
        assert_eq!(candidate, cold.public_value());
        session.commit(token).unwrap();
        assert_eq!(session.stage.retained_bytes(), cold.retained_bytes());
    }
    for (field, invalid) in [
        ("enabled", json!("true")),
        ("tokens", json!({})),
        ("paths", json!(["not a path"])),
    ] {
        let mut data = base.clone();
        data[field] = invalid;
        let previous = session.stage.public_value();
        assert!(
            session
                .prepare_update(data.as_object().unwrap().clone(), false)
                .is_err()
        );
        assert_eq!(session.stage.public_value(), previous);
    }
}

#[test]
fn reused_expansions_still_charge_document_icon_work() {
    let path = format!("M0 0{}", "L1 1".repeat(49));
    let icons = format!("<Icon bind-paths=\"['{path}']\"/>").repeat(8);
    let source = format!(
        "<UI><Component name='Group'><Column>{icons}</Column></Component><Column><For each='item' in='data.items' key='item'><Group/></For></Column></UI>"
    );
    let document = CompiledDocument::compile(
        &source,
        json!({"items":(0..20).collect::<Vec<_>>()})
            .as_object()
            .unwrap()
            .clone(),
    )
    .unwrap();
    let mut session =
        PreparedSession::new(document, Registrations::default(), Default::default()).unwrap();
    let error = session
        .prepare_update(
            json!({"items":(0..50).collect::<Vec<_>>()})
                .as_object()
                .unwrap()
                .clone(),
            false,
        )
        .unwrap_err();
    assert_eq!(error.code, "limitExceeded");
}
