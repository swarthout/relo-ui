use crate::{
    document::{CompiledDocument, Registrations},
    preparation::{PreparedSession, prepare},
};
use serde_json::{Value, json};

fn session(source: &str, data: Value, host: Value) -> PreparedSession {
    PreparedSession::new(
        CompiledDocument::compile(source, data.as_object().unwrap().clone()).unwrap(),
        Registrations {
            bindings: host.as_object().unwrap().keys().cloned().collect(),
            ..Default::default()
        },
        host.as_object().unwrap().clone(),
    )
    .unwrap()
}
fn update(session: &mut PreparedSession, data: Value) {
    let old_states = session.stage.states().clone();
    let candidate = session
        .prepare_update(data.as_object().unwrap().clone(), false)
        .unwrap();
    let full = prepare(
        &session.document,
        data.as_object().unwrap(),
        &old_states,
        &session.registrations,
        session.host(),
    )
    .unwrap();
    session
        .commit(candidate["token"].as_u64().unwrap())
        .unwrap();
    assert_eq!(session.stage.public_value(), full.public_value());
    assert_eq!(session.stage.states(), full.states());
    assert_eq!(
        session.stage.work.charged_instances,
        full.work.charged_instances
    );
    assert_eq!(
        session.stage.work.charged_expression_work,
        full.work.charged_expression_work
    );
    assert_eq!(session.stage.retained_bytes(), full.retained_bytes());
    let public = session.stage.public_value();
    let bytes = ["graph", "native_inputs", "native_sources"]
        .into_iter()
        .map(|field| serde_json::to_vec(&public[field]).unwrap().len())
        .sum::<usize>()
        + session
            .stage
            .states()
            .values()
            .map(|state| serde_json::to_vec(state).unwrap().len())
            .sum::<usize>();
    assert_eq!(session.stage.retained_bytes(), bytes);
}
#[test]
fn numeric_representation_changes_preserve_full_evaluation_accounting() {
    let source = r#"<Column><Column><Text bind-text="data.n == 0 ? 'Zero' : 'Other'"/><Range label="Value" bind-value="data.n"/><Text text="a"/><Text text="b"/><Text text="c"/><Text text="d"/><Text text="e"/><Text text="f"/></Column></Column>"#;
    let mut session = session(source, json!({"n":-0.0}), json!({}));
    update(&mut session, json!({"n":0.0}));
}
#[test]
fn executed_field_reads_ignore_unrelated_data_and_host_updates() {
    let mut session = session(
        r#"<Column><Text bind-text="data.title"/><Text bind-text="host.account.name"/></Column>"#,
        json!({"title":"Title", "unused":0}),
        json!({"account":{"name":"Scott","unused":0}}),
    );
    session.set_host(
        json!({"account":{"name":"Scott","unused":1}})
            .as_object()
            .unwrap()
            .clone(),
    );
    update(&mut session, json!({"title":"Title", "unused":1}));
    assert_eq!(session.stage.work.expression_evaluations, 0);
    assert_eq!(session.stage.work.expression_reuses, 2);
    session.set_host(
        json!({"account":{"name":"Changed"}})
            .as_object()
            .unwrap()
            .clone(),
    );
    update(&mut session, json!({"title":"Title", "unused":2}));
    assert_eq!(session.stage.work.expression_evaluations, 1);
    assert_eq!(session.stage.work.expression_reuses, 1);
}
#[test]
fn lazy_branches_replace_dependencies_and_dynamic_indices_follow_the_selected_value() {
    let mut session = session(
        r#"<Column><Text bind-text="data.ready ? data.values[data.index] : data.fallback"/></Column>"#,
        json!({"ready":false,"fallback":"Wait"}),
        json!({}),
    );
    update(
        &mut session,
        json!({"ready":false,"fallback":"Wait","values":["One"]}),
    );
    assert_eq!(session.stage.work.expression_evaluations, 0);
    update(
        &mut session,
        json!({"ready":true,"values":["One","Two"],"index":0}),
    );
    assert_eq!(session.stage.work.expression_evaluations, 1);
    update(
        &mut session,
        json!({"ready":true,"values":["One","Other"],"index":0}),
    );
    assert_eq!(session.stage.work.expression_evaluations, 0);
    update(
        &mut session,
        json!({"ready":true,"values":["One","Other"],"index":1}),
    );
    assert_eq!(session.stage.work.expression_evaluations, 1);
    let before = session.stage.public_value();
    let error = session
        .prepare_update(
            json!({"ready":true,"values":[],"index":1})
                .as_object()
                .unwrap()
                .clone(),
            false,
        )
        .unwrap_err();
    assert_eq!(error.code, "expressionError");
    assert_eq!(session.stage.public_value(), before);
    update(&mut session, json!({"ready":false,"fallback":"Done"}));
}
#[test]
fn keyed_reorders_and_caller_fills_read_their_current_lexical_environment() {
    let mut session = session(
        r#"<UI><Component name="Frame" props="title"><Column><Text bind-text="props.title"/><Slot/></Column></Component><Column><For each="item" in="data.items" key="item.id"><Frame bind-title="item.title"><Text bind-text="item.detail"/><Text bind-text="data.footer"/></Frame></For></Column></UI>"#,
        json!({"items":[{"id":"a","title":"A","detail":"First"},{"id":"b","title":"B","detail":"Second"}],"footer":"Footer"}),
        json!({}),
    );
    update(
        &mut session,
        json!({"items":[{"id":"b","title":"B","detail":"Second"},{"id":"a","title":"A","detail":"Changed"}],"footer":"Footer","unused":true}),
    );
    assert!(session.stage.work.expression_reuses >= 5);
    update(
        &mut session,
        json!({"items":[{"id":"a","title":"A","detail":"Changed"}],"footer":"New footer"}),
    );
    update(
        &mut session,
        json!({"items":[{"id":"b","title":"New B","detail":"Remounted"},{"id":"a","title":"A","detail":"Changed"}],"footer":"New footer"}),
    );
}
#[test]
fn rejected_and_superseded_evaluations_never_become_the_reuse_baseline() {
    let mut session = session(
        r#"<Column><Text bind-text="data.title"/></Column>"#,
        json!({"title":"Accepted"}),
        json!({}),
    );
    let rejected = session
        .prepare_update(
            json!({"title":"Rejected"}).as_object().unwrap().clone(),
            false,
        )
        .unwrap();
    session.abort();
    assert!(session.commit(rejected["token"].as_u64().unwrap()).is_err());
    let superseded = session
        .prepare_update(
            json!({"title":"Superseded"}).as_object().unwrap().clone(),
            false,
        )
        .unwrap();
    update(&mut session, json!({"title":"Accepted","other":1}));
    assert_eq!(session.stage.work.expression_evaluations, 0);
    assert!(
        session
            .commit(superseded["token"].as_u64().unwrap())
            .is_err()
    );
}

#[test]
fn retained_fills_subscribe_to_caller_state_without_capturing_unrelated_writes() {
    let mut session = session(
        r#"<UI><Component name="Panel"><Column><Text text="1"/><Text text="2"/><Text text="3"/><Text text="4"/><Text text="5"/><Text text="6"/><Text text="7"/><Slot/></Column></Component><Column state="{name:'First', unused:0}"><Panel><Text bind-text="name"/></Panel></Column></UI>"#,
        json!({}),
        json!({}),
    );
    let owner = session.stage.graph.id.clone();
    session
        .stage
        .state_mut(&owner)
        .unwrap()
        .insert("unused".into(), json!(1));
    update(&mut session, json!({}));
    assert_eq!(session.stage.work.visited_elements, 0);
    assert_eq!(session.stage.work.metadata_writes, 0);
    session
        .stage
        .state_mut(&owner)
        .unwrap()
        .insert("name".into(), json!("Second"));
    update(&mut session, json!({}));
    assert_eq!(
        session.stage.graph.children[0]
            .children
            .last()
            .unwrap()
            .props["text"],
        "Second"
    );
    assert_eq!(session.stage.work.component_reuses, 0);
}

#[test]
fn local_state_edits_retain_unrelated_instances_and_metadata() {
    let branch = "<Column><Text text='1'/><Text text='2'/><Text text='3'/><Text text='4'/><Text text='5'/><Text text='6'/><Text text='7'/></Column>";
    let source = format!(
        "<Column state=\"{{title:'Initial'}}\">{}<Text bind-text='title'/></Column>",
        branch.repeat(100)
    );
    let mut session = session(&source, json!({}), json!({}));
    let cold = session.stage.work;
    let root = session.stage.graph.id.clone();
    session
        .stage
        .state_mut(&root)
        .unwrap()
        .insert("title".into(), json!("Changed"));
    update(&mut session, json!({}));
    assert!(session.stage.work.visited_elements <= 3);
    assert!(session.stage.work.metadata_writes <= 3);
    assert_eq!(session.stage.work.fragment_reuses, 100);
    assert!(cold.visited_elements > 800);
    assert_eq!(
        session.stage.graph.children.last().unwrap().props["text"],
        "Changed"
    );
}

#[test]
fn retiring_conditional_and_keyed_instances_releases_all_owned_metadata() {
    let mut session = session(
        r#"<Column><For each="item" in="data.items" key="item"><Column state="{draft:''}"><TextField ref="draft" model="draft"/></Column></For><Button if="data.visible" ref="action" title="Action"/></Column>"#,
        json!({"items":[1,2],"visible":true}),
        json!({}),
    );
    update(&mut session, json!({"items":[2,3],"visible":false}));
    update(&mut session, json!({"items":[],"visible":false}));
    assert_eq!(session.stage.targets.len(), 1);
    assert!(session.stage.states().is_empty());
    assert!(session.stage.refs.is_empty());
    update(&mut session, json!({"items":[1],"visible":true}));
}

#[test]
fn native_input_and_source_costs_follow_replacement_and_retirement() {
    let source = r#"<Column><For each="item" in="data.items" key="item.id"><Map title="é🚀 &quot;quoted&quot;" bind-value="item.value"/></For></Column>"#;
    let document = CompiledDocument::compile(
        source,
        json!({"items":[{"id":1,"value":"First"}]})
            .as_object()
            .unwrap()
            .clone(),
    )
    .unwrap();
    let mut registrations = Registrations::default();
    registrations
        .components
        .insert("Map".into(), crate::document::NativeContract::default());
    let mut session = PreparedSession::new(document, registrations, Default::default()).unwrap();
    update(
        &mut session,
        json!({"items":[{"id":1,"value":"quotes: \"; newline: \n"},{"id":2,"value":42}]}),
    );
    update(&mut session, json!({"items":[{"id":2,"value":null}]}));
    update(&mut session, json!({"items":[]}));
    update(&mut session, json!({"items":[{"id":1,"value":"Fresh"}]}));
}

#[test]
fn retained_ref_claims_detect_conflicts_without_resurrecting_removed_owners() {
    let source = r#"<Column state="{duplicate:false}"><Column><Text text="1"/><Text text="2"/><Text text="3"/><Text text="4"/><Text text="5"/><Text text="6"/><Button ref="shared" title="First"/></Column><Button if="duplicate" ref="shared" title="Second"/></Column>"#;
    let mut session = session(source, json!({}), json!({}));
    let root = session.stage.graph.id.clone();
    let before = session.stage.public_value();
    session
        .stage
        .state_mut(&root)
        .unwrap()
        .insert("duplicate".into(), json!(true));
    let failure = session
        .prepare_update(Default::default(), false)
        .unwrap_err();
    let full = prepare(
        &session.document,
        &Default::default(),
        session.stage.states(),
        &session.registrations,
        session.host(),
    )
    .unwrap_err();
    assert_eq!(failure, full);
    assert_eq!(session.stage.public_value(), before);
}

#[test]
fn unrelated_backend_fields_retain_branches_without_freezing_event_data() {
    let branch = "<Column><Text text='1'/><Text text='2'/><Text text='3'/><Text text='4'/><Text text='5'/><Text text='6'/><Text text='7'/></Column>";
    let source = format!(
        "<Column>{}<Text bind-text='data.title'/></Column>",
        branch.repeat(100)
    );
    let mut session = session(&source, json!({"title":"Same","unused":0}), json!({}));
    let root = session.stage.graph.clone();
    update(&mut session, json!({"title":"Same","unused":1}));
    assert!(std::sync::Arc::ptr_eq(&root, &session.stage.graph));
    assert_eq!(session.stage.work.visited_elements, 0);
    assert_eq!(session.stage.work.metadata_writes, 0);
    update(&mut session, json!({"title":"Changed","unused":2}));
    assert!(session.stage.work.visited_elements <= 2);
}

#[test]
fn subscriptions_check_only_the_changed_field_and_preserve_initializer_charges() {
    crate::language::with_work_only_budget(|| {
        let mut data = serde_json::Map::new();
        let mut branches = String::new();
        for index in 0..100 {
            data.insert(format!("field{index}"), json!("Unchanged"));
            branches.push_str(&format!(
                "<Column>{}</Column>",
                format!("<Text bind-text='data.field{index}'/>").repeat(8)
            ));
        }
        data.insert("changed".into(), json!("Before"));
        data.insert("initial".into(), json!("Draft"));
        let source = format!(
            "<Column state=\"{{draft:data.initial}}\">{branches}<Text bind-text='data.changed'/><Text bind-text='draft'/></Column>"
        );
        let mut session = session(&source, Value::Object(data.clone()), json!({}));
        data.insert("changed".into(), json!("After"));
        update(&mut session, Value::Object(data.clone()));
        assert_eq!(session.stage.work.dependency_checks, 1);
        assert!(session.stage.work.visited_elements <= 3);
        data.insert("initial".into(), json!("Does not reset the draft"));
        update(&mut session, Value::Object(data));
        assert_eq!(session.stage.work.dependency_checks, 0);
        assert_eq!(session.stage.work.visited_elements, 0);
        assert_eq!(
            session.stage.graph.children.last().unwrap().props["text"],
            "Draft"
        );
    });
}

#[test]
fn state_edits_preserve_immutable_snapshots_and_exact_retained_costs() {
    let mut session = session(
        r#"<Column state="{draft:'Before'}"><Text bind-text="draft"/></Column>"#,
        json!({}),
        json!({}),
    );
    let root = session.stage.graph.id.clone();
    let before = session.stage.states().clone();
    session
        .stage
        .state_mut(&root)
        .unwrap()
        .insert("draft".into(), json!("é🚀 \"quoted\"\nAfter"));
    assert_eq!(before[&root]["draft"], "Before");
    let full = session.stage.public_value();
    let expected = ["graph", "native_inputs", "native_sources"]
        .into_iter()
        .map(|field| serde_json::to_vec(&full[field]).unwrap().len())
        .sum::<usize>()
        + serde_json::to_vec(&session.stage.states()[&root])
            .unwrap()
            .len();
    assert_eq!(session.stage.retained_bytes(), expected);
    update(&mut session, json!({}));
}
