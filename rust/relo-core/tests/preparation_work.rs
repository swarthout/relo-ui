use relo_core::{
    document::{CompiledDocument, Registrations},
    preparation::PreparedSession,
};
use serde_json::json;

#[test]
fn retained_expansion_saves_visits_without_weakening_resource_charges() {
    let document = CompiledDocument::compile(
        r#"<UI><Component name="Static"><Column><Text text="1"/><Text text="2"/>
        <Text text="3"/><Text text="4"/><Text text="5"/><Text text="6"/>
        <Text text="7"/></Column></Component>
        <Column><Static/><Text bind-text="data.title"/></Column></UI>"#,
        json!({"title":"First"}).as_object().unwrap().clone(),
    )
    .unwrap();
    let mut session =
        PreparedSession::new(document, Registrations::default(), Default::default()).unwrap();
    let cold = session.stage.work;
    let snapshot = session.stage.public_value();
    let candidate = session
        .prepare_update(json!({"title":"Next"}).as_object().unwrap().clone(), false)
        .unwrap();
    // Preparing or aborting must not publish candidate counters or graph state.
    assert_eq!(session.stage.work, cold);
    session.abort();
    assert_eq!(session.stage.public_value(), snapshot);
    assert!(
        session
            .commit(candidate["token"].as_u64().unwrap())
            .is_err()
    );
    let candidate = session
        .prepare_update(json!({"title":"Next"}).as_object().unwrap().clone(), false)
        .unwrap();
    session
        .commit(candidate["token"].as_u64().unwrap())
        .unwrap();
    let warm = session.stage.work;
    assert!(warm.visited_elements < cold.visited_elements);
    assert!(warm.component_reuses > 0);
    assert_eq!(warm.charged_instances, cold.charged_instances);
    assert_eq!(warm.charged_expression_work, cold.charged_expression_work);
    assert!(session.stage.public_value().get("work").is_none());
}
