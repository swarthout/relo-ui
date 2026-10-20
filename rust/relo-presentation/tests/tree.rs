use relo_presentation::{
    style::LayoutStyle,
    testing::ReferenceRenderer,
    tree::{Description, RenderBatch, RenderOp, RetainedTree},
};
use serde_json::{Map, Value, json};
use std::{collections::BTreeMap, sync::Arc};

fn node(key: &str, children: Vec<Arc<Description>>) -> Arc<Description> {
    Arc::new(Description {
        key: key.into(),
        kind: "View".into(),
        layout: LayoutStyle::default(),
        properties: Map::new(),
        intrinsic_revision: None,
        intrinsic_metrics: None,
        children: children.into(),
    })
}
fn commit(
    tree: &mut RetainedTree,
    renderer: &mut ReferenceRenderer,
    description: Option<Arc<Description>>,
) -> RenderBatch {
    let candidate = tree.prepare(description.clone()).unwrap();
    let batch = tree.commit(candidate).unwrap();
    renderer.apply(&batch).unwrap();
    assert_eq!(renderer.snapshot(), description);
    assert_eq!(renderer.len(), tree.len());
    batch
}

#[test]
fn keyed_reorder_keeps_handles_and_sends_only_the_changed_child_list() {
    let mut tree = RetainedTree::new(7);
    let mut renderer = ReferenceRenderer::new(7);
    let a = node("root/a", vec![]);
    let b = node("root/b", vec![]);
    commit(
        &mut tree,
        &mut renderer,
        Some(node("root", vec![a.clone(), b.clone()])),
    );
    let first = tree.handle_for_key("root/a").unwrap();
    let batch = commit(&mut tree, &mut renderer, Some(node("root", vec![b, a])));
    assert_eq!(tree.handle_for_key("root/a"), Some(first));
    assert_eq!(batch.operations.len(), 1);
    assert!(matches!(batch.operations[0], RenderOp::SetChildren { .. }));
    assert_eq!(batch.work.reused_branches, 2);
}

#[test]
fn failed_aborted_superseded_and_cross_tree_candidates_never_mutate_live_state() {
    let mut tree = RetainedTree::new(1);
    let mut renderer = ReferenceRenderer::new(1);
    commit(&mut tree, &mut renderer, Some(node("root", vec![])));
    let revision = tree.revision();
    let original = tree.root();
    let dropped = tree
        .prepare(Some(node("root", vec![node("root/new", vec![])])))
        .unwrap();
    let reserved = dropped
        .batch()
        .operations
        .iter()
        .find_map(|op| match op {
            RenderOp::Create { node, .. } => Some(*node),
            _ => None,
        })
        .unwrap();
    drop(dropped);
    assert_eq!(tree.revision(), revision);
    assert!(!tree.contains(reserved));
    let stale = tree.prepare(Some(node("root", vec![]))).unwrap();
    assert!(
        tree.prepare(Some(node(
            "root",
            vec![
                node("root/duplicate", vec![]),
                node("root/duplicate", vec![])
            ]
        )))
        .is_err()
    );
    assert!(tree.commit(stale).is_err());
    assert_eq!(tree.root(), original);
    let superseded = tree
        .prepare(Some(node("root", vec![node("root/old", vec![])])))
        .unwrap();
    let next = tree
        .prepare(Some(node("root", vec![node("root/new", vec![])])))
        .unwrap();
    assert!(tree.commit(superseded).is_err());
    let batch = tree.commit(next).unwrap();
    renderer.apply(&batch).unwrap();
    let current = tree.handle_for_key("root/new").unwrap();
    assert_eq!(current.slot, reserved.slot);
    assert_ne!(current.generation, reserved.generation);
    let mut other = RetainedTree::new(1);
    let foreign = other.prepare(Some(node("other", vec![]))).unwrap();
    assert!(tree.commit(foreign).is_err());
    assert_eq!(tree.handle_for_key("root/new"), Some(current));
}

#[test]
fn recycled_slots_reject_late_events_and_kind_changes_reset_subtrees() {
    let mut tree = RetainedTree::new(4);
    let mut renderer = ReferenceRenderer::new(4);
    commit(
        &mut tree,
        &mut renderer,
        Some(node(
            "root",
            vec![node("root/child", vec![node("root/child/editor", vec![])])],
        )),
    );
    let old = tree.handle_for_key("root/child/editor").unwrap();
    let mut replacement = (*node("root/child", vec![node("root/child/editor", vec![])])).clone();
    replacement.kind = "OtherHostKind".into();
    commit(
        &mut tree,
        &mut renderer,
        Some(node("root", vec![Arc::new(replacement)])),
    );
    assert!(!tree.contains(old));
    assert_ne!(tree.handle_for_key("root/child/editor"), Some(old));
    commit(&mut tree, &mut renderer, None);
    assert!(tree.is_empty());
    commit(&mut tree, &mut renderer, Some(node("replacement", vec![])));
    assert!(!tree.contains(old));
}

#[test]
fn fixed_control_values_do_not_invalidate_layout_and_null_differs_from_absence() {
    let mut tree = RetainedTree::new(1);
    let mut renderer = ReferenceRenderer::new(1);
    let mut control = (*node("root", vec![])).clone();
    control.properties = json!({"value":false,"label":"Toggle","optional":1})
        .as_object()
        .unwrap()
        .clone();
    commit(&mut tree, &mut renderer, Some(Arc::new(control.clone())));
    control.properties = json!({"value":true,"label":"Toggle","nullable":null})
        .as_object()
        .unwrap()
        .clone();
    let batch = commit(&mut tree, &mut renderer, Some(Arc::new(control)));
    let RenderOp::Update {
        properties, impact, ..
    } = &batch.operations[0]
    else {
        panic!("Update expected")
    };
    assert_eq!(
        properties.set,
        json!({"value":true,"nullable":null})
            .as_object()
            .unwrap()
            .clone()
    );
    assert_eq!(properties.remove, ["optional"]);
    assert!(!impact.layout);
    assert!(!impact.measurement);
    assert!(impact.properties);
}

#[test]
fn static_subtrees_are_not_visited_for_a_local_edit_or_unchanged_snapshot() {
    let mut tree = RetainedTree::new(3);
    let mut renderer = ReferenceRenderer::new(3);
    let static_branch = node(
        "root/static",
        (0..1000)
            .map(|i| node(&format!("root/static/{i}"), vec![]))
            .collect(),
    );
    commit(
        &mut tree,
        &mut renderer,
        Some(node(
            "root",
            vec![static_branch.clone(), node("root/control", vec![])],
        )),
    );
    let mut control = (*node("root/control", vec![])).clone();
    control.properties.insert("value".into(), Value::Bool(true));
    let next = node("root", vec![static_branch, Arc::new(control)]);
    let batch = commit(&mut tree, &mut renderer, Some(next.clone()));
    assert_eq!(batch.work.visited_nodes, 3);
    assert_eq!(batch.operations.len(), 1);
    let unchanged = commit(&mut tree, &mut renderer, Some(next));
    assert_eq!(unchanged.work.visited_nodes, 1);
    assert!(unchanged.operations.is_empty());
}

#[test]
fn adversarial_reorders_and_deletions_replay_to_the_authored_state() {
    let mut tree = RetainedTree::new(12);
    let mut renderer = ReferenceRenderer::new(12);
    let mut leaves: BTreeMap<usize, Arc<Description>> = BTreeMap::new();
    let mut seed = 0x12345678u64;
    for turn in 0..500 {
        seed = seed.wrapping_mul(6364136223846793005).wrapping_add(1);
        let mut keys: Vec<_> = (0..24).filter(|index| (seed >> index) & 1 != 0).collect();
        if turn % 2 == 0 {
            keys.reverse();
        }
        if !keys.is_empty() {
            let count = keys.len();
            keys.rotate_left(turn % count);
        }
        let children = keys
            .into_iter()
            .map(|key| {
                leaves
                    .entry(key)
                    .or_insert_with(|| node(&format!("root/{key}"), vec![]))
                    .clone()
            })
            .collect();
        let batch = commit(&mut tree, &mut renderer, Some(node("root", children)));
        // JSON transport keeps revision tokens lossless and preserves operation order.
        let encoded = serde_json::to_string(&batch).unwrap();
        let round_trip: RenderBatch = serde_json::from_str(&encoded).unwrap();
        assert_eq!(round_trip.revision, batch.revision);
        assert!(renderer.apply(&round_trip).is_err());
    }
    commit(&mut tree, &mut renderer, None);
}

#[test]
fn renderer_rejects_stale_generations_and_invalid_handles_atomically() {
    let mut tree = RetainedTree::new(2);
    let mut renderer = ReferenceRenderer::new(2);
    let candidate = tree.prepare(Some(node("root", vec![]))).unwrap();
    let batch = tree.commit(candidate).unwrap();
    let mut wrong_surface = batch.clone();
    wrong_surface.attachment_generation = 3;
    assert!(renderer.apply(&wrong_surface).is_err());
    renderer.apply(&batch).unwrap();
    let before = renderer.snapshot();
    let mut malformed = batch.clone();
    malformed.base_revision = batch.revision;
    malformed.revision += 1;
    let mut unknown = batch.root.unwrap();
    unknown.generation += 1;
    malformed.operations = vec![RenderOp::Retire { node: unknown }];
    assert!(renderer.apply(&malformed).is_err());
    assert_eq!(renderer.snapshot(), before);
}

#[test]
fn candidates_are_owned_even_when_two_trees_have_matching_revision_numbers() {
    let mut first = RetainedTree::new(1);
    let mut second = RetainedTree::new(1);
    let own = first.prepare(Some(node("root", vec![]))).unwrap();
    let foreign = second.prepare(Some(node("root", vec![]))).unwrap();
    assert!(first.commit(foreign).is_err());
    assert!(first.is_empty());
    assert!(first.commit(own).is_ok());
}

#[test]
fn revision_transport_is_lossless_beyond_javascript_integer_precision() {
    let mut tree = RetainedTree::new(1);
    let candidate = tree.prepare(Some(node("root", vec![]))).unwrap();
    let mut batch = tree.commit(candidate).unwrap();
    batch.base_revision = u64::MAX - 1;
    batch.revision = u64::MAX;
    let json = serde_json::to_value(&batch).unwrap();
    assert_eq!(json["revision"], u64::MAX.to_string());
    assert_eq!(json["baseRevision"], (u64::MAX - 1).to_string());
    let decoded: RenderBatch = serde_json::from_value(json).unwrap();
    assert_eq!(decoded.revision, u64::MAX);
}

#[test]
fn intrinsic_invalidation_is_staged_independently_from_view_property_updates() {
    let mut tree = RetainedTree::new(1);
    let mut description = (*node("root", vec![])).clone();
    description.intrinsic_revision = Some(1);
    let first = tree.prepare(Some(Arc::new(description.clone()))).unwrap();
    tree.commit(first).unwrap();
    let handle = tree.root().unwrap();
    description.intrinsic_revision = Some(2);
    let aborted = tree.prepare(Some(Arc::new(description.clone()))).unwrap();
    assert_eq!(
        tree.description(handle).unwrap().intrinsic_revision,
        Some(1)
    );
    drop(aborted);
    let next = tree.prepare(Some(Arc::new(description))).unwrap();
    let RenderOp::Update {
        impact,
        properties,
        layout,
        ..
    } = &next.batch().operations[0]
    else {
        panic!("Intrinsic update")
    };
    assert!(impact.measurement && impact.layout);
    assert!(!impact.properties);
    assert!(properties.is_empty() && layout.is_none());
    tree.commit(next).unwrap();
    assert_eq!(
        tree.description(handle).unwrap().intrinsic_revision,
        Some(2)
    );
}

#[test]
fn explicit_replacement_recreates_native_identity_even_for_identical_input() {
    let mut tree = RetainedTree::new(1);
    let mut renderer = ReferenceRenderer::new(1);
    let description = node("root", vec![node("root/editor", vec![])]);
    commit(&mut tree, &mut renderer, Some(description.clone()));
    let editor = tree.handle_for_key("root/editor").unwrap();
    let candidate = tree.prepare_replace(Some(description.clone())).unwrap();
    assert!(tree.contains(editor));
    let batch = tree.commit(candidate).unwrap();
    assert!(!tree.contains(editor));
    assert_eq!(batch.work.created_nodes, 2);
    assert_eq!(batch.work.retired_nodes, 2);
    renderer.apply(&batch).unwrap();
    assert_eq!(renderer.snapshot(), Some(description));
}
