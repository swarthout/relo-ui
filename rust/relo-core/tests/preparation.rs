use relo_core::{
    document::{CompiledDocument, NativeContract, Registrations},
    icon,
    preparation::{PreparedSession, key},
    primitives::Theme,
};
use serde_json::{Value, json};

fn session(source: &str, data: Value) -> PreparedSession {
    PreparedSession::new(
        CompiledDocument::compile(source, data.as_object().unwrap().clone()).unwrap(),
        Registrations::default(),
        Default::default(),
    )
    .unwrap()
}
#[test]
fn android_document_acceptance_baseline() {
    let cases: Vec<Value> =
        serde_json::from_str(include_str!("../../../fixtures/core-parity.json")).unwrap();
    for case in cases.iter().filter(|case| case["kind"] == "document") {
        let result =
            CompiledDocument::compile(case["source"].as_str().unwrap(), Default::default())
                .and_then(|document| {
                    PreparedSession::new(document, Registrations::default(), Default::default())
                });
        assert_eq!(
            result.is_ok(),
            case["valid"] == true,
            "{}: {:?}",
            case["name"],
            result.err()
        );
    }
}
#[test]
fn candidate_commit_abort_and_failed_updates_are_transactional() {
    let mut s = session(
        "<Column state='{count:1}'><Text bind-text='data.title'/></Column>",
        json!({"title":"old"}),
    );
    let id = s.stage.graph.id.clone();
    s.stage
        .states
        .get_mut(&id)
        .unwrap()
        .insert("count".into(), json!(7));
    let original = s.stage.graph.clone();
    let candidate = s
        .prepare_update(json!({"title":"new"}).as_object().unwrap().clone(), false)
        .unwrap();
    assert_eq!(s.stage.graph, original);
    assert_eq!(s.data["title"], "old");
    s.abort();
    assert!(s.commit(candidate["token"].as_u64().unwrap()).is_err());
    let candidate = s
        .prepare_update(
            json!({"title":"accepted"}).as_object().unwrap().clone(),
            false,
        )
        .unwrap();
    assert!(
        s.prepare_update(json!({"title":3}).as_object().unwrap().clone(), false)
            .is_err()
    );
    assert!(s.commit(candidate["token"].as_u64().unwrap()).is_err());
    assert_eq!(s.stage.graph, original);
    let candidate = s
        .prepare_update(
            json!({"title":"accepted"}).as_object().unwrap().clone(),
            false,
        )
        .unwrap();
    s.commit(candidate["token"].as_u64().unwrap()).unwrap();
    assert_eq!(s.stage.states[&id]["count"], 7);
    let candidate = s
        .prepare_update(json!({"title":"reset"}).as_object().unwrap().clone(), true)
        .unwrap();
    s.commit(candidate["token"].as_u64().unwrap()).unwrap();
    assert_eq!(s.stage.states[&id]["count"].as_f64(), Some(1.0));
}
#[test]
fn keyed_reordering_keeps_state_and_removed_items_drop_it() {
    let mut s = session(
        "<Column><For each='item' in='data.items' key='item.id'><Text state='{value:0}' bind-text='item.title'/></For></Column>",
        json!({"items":[{"id":"a","title":"A"},{"id":"b","title":"B"}]}),
    );
    let a = s.stage.graph.children[0].id.clone();
    s.stage
        .states
        .get_mut(&a)
        .unwrap()
        .insert("value".into(), json!(9));
    let next = s
        .prepare_update(
            json!({"items":[{"id":"b","title":"B"},{"id":"a","title":"A"}]})
                .as_object()
                .unwrap()
                .clone(),
            false,
        )
        .unwrap();
    s.commit(next["token"].as_u64().unwrap()).unwrap();
    assert_eq!(s.stage.graph.children[1].id, a);
    assert_eq!(s.stage.states[&a]["value"], 9);
    let next = s
        .prepare_update(json!({"items":[]}).as_object().unwrap().clone(), false)
        .unwrap();
    s.commit(next["token"].as_u64().unwrap()).unwrap();
    assert!(s.stage.states.is_empty());
    assert!(
        s.prepare_update(
            json!({"items":[{"id":1,"title":"A"},{"id":1.0,"title":"B"}]})
                .as_object()
                .unwrap()
                .clone(),
            false
        )
        .is_err()
    );
    assert_eq!(key(&json!(-0.0)).unwrap(), key(&json!(0)).unwrap());
    assert_ne!(key(&json!("é")).unwrap(), key(&json!("e\u{301}")).unwrap());
}
#[test]
fn slots_use_caller_scope_and_template_props_are_isolated() {
    let s = session(
        "<UI><Component name='Card' props='title'><Column><Text bind-text='props.title'/><Slot/></Column></Component><Card title='Heading'><Text bind-text='data.body'/></Card></UI>",
        json!({"body":"Caller"}),
    );
    assert_eq!(s.stage.graph.children[0].props["text"], "Heading");
    assert_eq!(s.stage.graph.children[1].props["text"], "Caller");
    assert!(
        CompiledDocument::compile(
            "<UI><Component name='Bad'><Text bind-text='data.body'/></Component><Bad/></UI>",
            json!({"body":"x"}).as_object().unwrap().clone()
        )
        .and_then(|d| PreparedSession::new(d, Default::default(), Default::default()))
        .is_err()
    );
}
#[test]
fn custom_input_origin_survives_for_client_decode() {
    let document = CompiledDocument::compile(
        "<Map zoom='2' bind-center='data.center'/>",
        json!({"center":[1,2]}).as_object().unwrap().clone(),
    )
    .unwrap();
    let mut regs = Registrations::default();
    regs.components
        .insert("Map".into(), NativeContract::default());
    let s = PreparedSession::new(document, regs, Default::default()).unwrap();
    let inputs = &s.stage.native_inputs[&s.stage.graph.id];
    assert!(inputs["zoom"].literal);
    assert!(!inputs["center"].literal);
    let source = &s.stage.native_sources[&s.stage.graph.id];
    let literal = &source.attributes["zoom"];
    let binding = &source.attributes["bind-center"];
    assert_eq!(&s.document.source[literal.start..literal.end], "2");
    assert_eq!(
        &s.document.source[binding.start..binding.end],
        "data.center"
    );
    assert_eq!(source.location, "line 1, column 1");
}
#[test]
fn geometry_and_scoped_theme_inputs_are_checked() {
    let geometry = icon::parse(&["M0 0h10v10z".into()]).unwrap();
    assert_eq!(geometry.len(), 4);
    assert_eq!(geometry[1].values, vec![10.0, 0.0]);
    assert!(icon::parse(&["M0 0 A10 10 0 2 0 10 10".into()]).is_err());
    assert!(icon::parse(&["M0 0 L5000 0".into()]).is_err());
    assert!(
        Theme::default()
            .merging(json!({"unknown":{}}).as_object().unwrap())
            .is_err()
    );
    let s = session(
        "<Theme bind-tokens=\"{colors:{'rc-brand':'#abcdef'}}\"><Text text='Hi' class='text-rc-brand'/></Theme>",
        json!({}),
    );
    assert!(
        s.stage.graph.children[0]
            .theme
            .colors
            .contains_key("rc-brand")
    );
    assert!(
        CompiledDocument::compile(
            "<Text text='Hi' class='text-rc-missing'/>",
            Default::default()
        )
        .and_then(|d| PreparedSession::new(d, Default::default(), Default::default()))
        .is_err()
    );
}

#[test]
fn existing_examples_prepare_with_live_registrations() {
    let root = std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join("../..");
    let mut regs = Registrations {
        navigation: true,
        ..Default::default()
    };
    for name in [
        "settings.save",
        "feed.like",
        "cart.add",
        "hotels.search",
        "chat.send",
        "favorites.save",
    ] {
        regs.actions.insert(name.into());
    }
    regs.bindings.insert("favorites".into());
    regs.components.insert(
        "Map".into(),
        NativeContract {
            commands: ["fit".into()].into(),
            ..Default::default()
        },
    );
    regs.components.insert(
        "NativeRating".into(),
        NativeContract {
            events: ["change".into()].into(),
            ..Default::default()
        },
    );
    for path in std::fs::read_dir(root.join("android/relo-core/src/test/resources/examples"))
        .unwrap()
        .map(|p| p.unwrap().path())
        .chain([
            root.join("fixtures/horizontal-paging.json"),
            root.join("fixtures/composed-media-controls.json"),
        ])
    {
        if path.extension().is_none_or(|ext| ext != "json") {
            continue;
        }
        let input = std::fs::read_to_string(&path).unwrap();
        let result = CompiledDocument::decode(&input).and_then(|d| {
            PreparedSession::new(
                d,
                regs.clone(),
                json!({"favorites":{}}).as_object().unwrap().clone(),
            )
        });
        assert!(result.is_ok(), "{}: {:?}", path.display(), result.err());
    }
}

#[test]
fn motion_policy_inherits_restrictions_and_observed_events_reach_native_views() {
    let s = session(
        r#"<Theme bind-tokens="{}" motion="off"><Theme bind-tokens="{}" motion="system"><Scroll on-scroll="emit intent with event"><Text text="Value"/></Scroll></Theme></Theme>"#,
        json!({}),
    );
    let scroll = &s.stage.graph.children[0].children[0];
    assert_eq!(scroll.theme.motion, relo_core::motion::Policy::Off);
    assert_eq!(scroll.observed_events, ["scroll"]);
    assert_eq!(
        scroll.children[0].theme.motion,
        relo_core::motion::Policy::Off
    );
}
