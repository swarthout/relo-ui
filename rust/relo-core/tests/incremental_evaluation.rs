use relo_core::{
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
    let old_states = session.stage.states.clone();
    let candidate = session
        .prepare_update(data.as_object().unwrap().clone(), false)
        .unwrap();
    let full = prepare(
        &session.document,
        data.as_object().unwrap(),
        &old_states,
        &session.registrations,
        &session.host,
    )
    .unwrap();
    session
        .commit(candidate["token"].as_u64().unwrap())
        .unwrap();
    assert_eq!(session.stage.public_value(), full.public_value());
    assert_eq!(session.stage.states, full.states);
    assert_eq!(
        session.stage.work.charged_instances,
        full.work.charged_instances
    );
    assert_eq!(
        session.stage.work.charged_expression_work,
        full.work.charged_expression_work
    );
    assert_eq!(session.stage.retained_bytes(), full.retained_bytes());
}
#[test]
fn executed_field_reads_ignore_unrelated_data_and_host_updates() {
    let mut session = session(
        r#"<Column><Text bind-text="data.title"/><Text bind-text="host.account.name"/></Column>"#,
        json!({"title":"Title", "unused":0}),
        json!({"account":{"name":"Scott","unused":0}}),
    );
    session
        .host
        .insert("account".into(), json!({"name":"Scott","unused":1}));
    update(&mut session, json!({"title":"Title", "unused":1}));
    assert_eq!(session.stage.work.expression_evaluations, 0);
    assert_eq!(session.stage.work.expression_reuses, 2);
    session
        .host
        .insert("account".into(), json!({"name":"Changed"}));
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
        .states
        .get_mut(&owner)
        .unwrap()
        .insert("unused".into(), json!(1));
    update(&mut session, json!({}));
    assert!(session.stage.work.component_reuses > 0);
    session
        .stage
        .states
        .get_mut(&owner)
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
