use relo_core::{
    document::{CompiledDocument, Registrations},
    preparation::PreparedSession,
};
use relo_presentation::{mount::MountSession, tree::RenderOp};
use serde_json::{Map, json};

fn session() -> PreparedSession {
    PreparedSession::new(CompiledDocument::compile(r#"<Column><Row class="gap-2"><Text bind-text="data.title"/><Icon name="heart"/></Row><TextField label="Draft" value="draft"/></Column>"#, json!({"title":"Before"}).as_object().unwrap().clone()).unwrap(),Registrations::default(),Map::new()).unwrap()
}
#[test]
fn mount_journal_reuses_graph_routes_and_keeps_logical_layout_only_identity() {
    let mut session = session();
    let mut mounts = MountSession::new(9);
    let token = mounts.prepare(session.stage.graph.clone(), false).unwrap();
    let first = mounts.commit(token).unwrap();
    let transport = first.transport();
    assert_eq!(transport["changed"], json!(first.changed));
    assert!(
        transport["batch"]["operations"]
            .as_array()
            .unwrap()
            .iter()
            .all(|operation| operation.get("layout").is_none()
                && operation.get("kind").is_none()
                && operation["properties"].get("content").is_none())
    );
    let row = first
        .batch
        .operations
        .iter()
        .find_map(|op| match op {
            RenderOp::Create {
                node,
                kind,
                properties,
                ..
            } if kind == "Row" => {
                assert_eq!(properties["materialized"], false);
                Some(*node)
            }
            _ => None,
        })
        .unwrap();
    let pending = session
        .prepare_update(json!({"title":"After"}).as_object().unwrap().clone(), false)
        .unwrap();
    session.commit(pending["token"].as_u64().unwrap()).unwrap();
    let token = mounts.prepare(session.stage.graph.clone(), false).unwrap();
    let update = mounts.commit(token).unwrap();
    assert_eq!(update.batch.work.created_nodes, 0);
    assert_eq!(update.batch.work.updated_nodes, 1);
    assert_eq!(update.changed.len(), 3);
    assert_eq!(update.transport()["changed"], json!(update.changed));
    assert_eq!(update.transport()["batch"]["operations"], json!([]));
    assert!(mounts.contains(row));
    let token = mounts.prepare(session.stage.graph.clone(), false).unwrap();
    let unchanged = mounts.commit(token).unwrap();
    assert!(unchanged.batch.operations.is_empty());
    assert!(unchanged.changed.is_empty());
    let token = mounts.prepare(session.stage.graph.clone(), true).unwrap();
    let replace = mounts.commit(token).unwrap();
    assert!(!mounts.contains(row));
    assert_eq!(replace.changed.len(), 5);
    let token = mounts.prepare(session.stage.graph.clone(), false).unwrap();
    assert!(mounts.commit(token).unwrap().changed.is_empty());
}
#[test]
fn rejected_and_superseded_mount_candidates_do_not_change_the_cache() {
    let session = session();
    let mut mounts = MountSession::new(1);
    let token = mounts.prepare(session.stage.graph.clone(), false).unwrap();
    mounts.abort();
    assert!(mounts.commit(token).is_err());
    let old = mounts.prepare(session.stage.graph.clone(), false).unwrap();
    let current = mounts.prepare(session.stage.graph.clone(), false).unwrap();
    assert!(mounts.commit(old).is_err());
    let first = mounts.commit(current).unwrap();
    assert_eq!(first.batch.work.created_nodes, 5);
}

#[test]
fn resetting_state_preserves_native_identity_and_replacing_source_recreates_it() {
    let mut session = session();
    let mut mounts = MountSession::new(1);
    let token = mounts
        .prepare_document(session.stage.graph.clone(), session.document.clone(), false)
        .unwrap();
    let first = mounts.commit(token).unwrap();
    let root = first.batch.root.unwrap();
    let candidate = session
        .prepare_update(json!({"title":"Reset"}).as_object().unwrap().clone(), true)
        .unwrap();
    session
        .commit(candidate["token"].as_u64().unwrap())
        .unwrap();
    let token = mounts
        .prepare_document(session.stage.graph.clone(), session.document.clone(), false)
        .unwrap();
    let reset = mounts.commit(token).unwrap();
    assert!(!reset.replaced);
    assert_eq!(reset.batch.root, Some(root));
    let next = CompiledDocument::compile(&session.document.source, Map::new()).unwrap();
    // A different compiled source owner has a new document lifetime even if
    // its source bytes happen to be identical.
    let token = mounts
        .prepare_document(
            session.stage.graph.clone(),
            std::sync::Arc::new(next),
            false,
        )
        .unwrap();
    let replaced = mounts.commit(token).unwrap();
    assert!(replaced.replaced);
    assert!(!mounts.contains(root));
}
