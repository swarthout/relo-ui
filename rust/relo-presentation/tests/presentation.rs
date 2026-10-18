use relo_presentation::{
    PresentationError,
    layout::{AvailableSpace as Space, Frame, IntrinsicMetrics},
    presentation::Presentation,
    style::{Display, LayoutStyle, Length},
    tree::{Description, NodeHandle},
};
use serde_json::{Map, json};
use std::{collections::BTreeMap, sync::Arc};

fn leaf(key: &str) -> Arc<Description> {
    Arc::new(Description {
        key: key.into(),
        kind: "Text".into(),
        layout: LayoutStyle::default(),
        properties: Map::new(),
        intrinsic_revision: Some(1),
        children: Arc::from([]),
    })
}
fn root(children: Vec<Arc<Description>>) -> Arc<Description> {
    Arc::new(Description {
        key: "root".into(),
        kind: "Row".into(),
        layout: LayoutStyle {
            display: Display::Row,
            width: Length::Fixed(300.0),
            ..Default::default()
        },
        properties: Map::new(),
        intrinsic_revision: None,
        children: children.into(),
    })
}
fn metrics() -> IntrinsicMetrics {
    IntrinsicMetrics {
        width: 40.0,
        height: 20.0,
        first_baseline: Some(15.0),
    }
}
fn commit(engine: &mut Presentation, root: Option<Arc<Description>>) {
    let next = engine.prepare(root, false).unwrap();
    engine.commit(next).unwrap();
}
#[test]
fn control_edits_and_aborted_candidates_preserve_layout_caches() {
    let mut engine = Presentation::new(4);
    let first = root(vec![leaf("root/a"), leaf("root/b")]);
    commit(&mut engine, Some(first.clone()));
    let layout = engine
        .compute(Space::Definite(300.0), Space::MaxContent, &mut |_| {
            Ok(metrics())
        })
        .unwrap();
    assert_eq!(layout.frames.len(), 3);
    let mut edited = (*first.children[0]).clone();
    edited.properties.insert("selected".into(), json!(true));
    commit(
        &mut engine,
        Some(root(vec![Arc::new(edited), first.children[1].clone()])),
    );
    let aborted = engine
        .prepare(Some(root(vec![leaf("root/new")])), false)
        .unwrap();
    drop(aborted);
    let unchanged = engine
        .compute(Space::Definite(300.0), Space::MaxContent, &mut |_| {
            panic!("Control edits must not remeasure")
        })
        .unwrap();
    assert!(unchanged.frames.is_empty());
    assert_eq!(unchanged.work.frames_visited, 0);
    assert_eq!(unchanged.revision, 2);
    assert_eq!(unchanged.attachment_generation, 4);
}
#[test]
fn reorder_removal_replacement_and_intrinsic_changes_match_a_fresh_layout() {
    let mut engine = Presentation::new(1);
    let a = leaf("root/a");
    let b = leaf("root/b");
    let c = leaf("root/c");
    let sequences = [
        root(vec![a.clone(), b.clone()]),
        root(vec![b, a.clone(), c.clone()]),
        root(vec![c, a.clone()]),
        root(vec![]),
    ];
    let mut delivered: BTreeMap<NodeHandle, Frame> = BTreeMap::new();
    for next in sequences {
        commit(&mut engine, Some(next.clone()));
        delivered.retain(|handle, _| engine.tree().contains(*handle));
        let delta = engine
            .compute(Space::Definite(300.0), Space::MaxContent, &mut |_| {
                Ok(metrics())
            })
            .unwrap();
        for positioned in delta.frames {
            delivered.insert(positioned.node, positioned.frame);
        }
        let mut fresh = Presentation::new(1);
        commit(&mut fresh, Some(next));
        let reference = fresh
            .compute(Space::Definite(300.0), Space::MaxContent, &mut |_| {
                Ok(metrics())
            })
            .unwrap();
        for positioned in reference.frames {
            let key = &fresh.tree().description(positioned.node).unwrap().key;
            assert_eq!(
                delivered[&engine.tree().handle_for_key(key).unwrap()],
                positioned.frame
            );
        }
        assert_eq!(delivered.len(), engine.tree().len());
    }
    let mut changed = (*a).clone();
    changed.kind = "Custom".into();
    commit(&mut engine, Some(root(vec![Arc::new(changed)])));
    engine
        .compute(Space::Definite(300.0), Space::MaxContent, &mut |_| {
            Ok(metrics())
        })
        .unwrap();
    let mut revised = (**engine
        .tree()
        .description(engine.tree().handle_for_key("root/a").unwrap())
        .unwrap())
    .clone();
    revised.intrinsic_revision = Some(2);
    commit(&mut engine, Some(root(vec![Arc::new(revised)])));
    let changed = engine
        .compute(Space::Definite(300.0), Space::MaxContent, &mut |_| {
            Ok(IntrinsicMetrics {
                height: 60.0,
                ..metrics()
            })
        })
        .unwrap();
    assert!(changed.work.measurements > 0);
    assert!(
        changed
            .frames
            .iter()
            .any(|positioned| positioned.frame.height == 60.0)
    );
    commit(&mut engine, None);
    assert!(
        engine
            .compute(Space::Definite(300.0), Space::MaxContent, &mut |_| panic!())
            .unwrap()
            .frames
            .is_empty()
    );
}
#[test]
fn failed_measurement_retries_and_reset_never_reuses_retired_frames() {
    let mut engine = Presentation::new(1);
    let first = root(vec![leaf("root/a")]);
    commit(&mut engine, Some(first.clone()));
    assert!(
        engine
            .compute(Space::Definite(300.0), Space::MaxContent, &mut |_| Err(
                PresentationError("Unavailable font".into())
            ))
            .is_err()
    );
    let original = engine
        .compute(Space::Definite(300.0), Space::MaxContent, &mut |_| {
            Ok(metrics())
        })
        .unwrap();
    let reset = engine.prepare(Some(first), true).unwrap();
    engine.commit(reset).unwrap();
    let recreated = engine
        .compute(Space::Definite(300.0), Space::MaxContent, &mut |_| {
            Ok(metrics())
        })
        .unwrap();
    assert_eq!(recreated.frames.len(), 2);
    assert!(recreated.work.measurements > 0);
    assert!(
        original
            .frames
            .iter()
            .all(|old| recreated.frames.iter().all(|new| old.node != new.node))
    );
}

#[test]
fn committed_wire_references_reuse_branches_but_rejected_tokens_never_become_baselines() {
    use relo_presentation::session::PresentationSession;
    let mut session = PresentationSession::new(1);
    let first = session
        .prepare(json!({"key":"root","kind":"View"}), false)
        .unwrap();
    let token = first["token"].as_u64().unwrap() as u32;
    let handle = first["batch"]["root"].clone();
    assert!(session.prepare(json!({"reuse":handle}), false).is_err());
    assert!(session.commit(token).is_err());
    let next = session
        .prepare(json!({"key":"root","kind":"View"}), false)
        .unwrap();
    session
        .commit(next["token"].as_u64().unwrap() as u32)
        .unwrap();
    let handle = next["batch"]["root"].clone();
    let reuse = session.prepare(json!({"reuse":handle}), false).unwrap();
    assert_eq!(reuse["batch"]["operations"], json!([]));
    session.abort();
    assert!(
        session
            .commit(reuse["token"].as_u64().unwrap() as u32)
            .is_err()
    );
}

#[test]
fn exclusively_owned_numeric_layout_can_move_without_retaining_host_callbacks() {
    let mut engine = Presentation::new(1);
    commit(&mut engine, Some(root(vec![leaf("root/a")])));
    let mut engine = std::thread::spawn(move || {
        engine
            .compute(Space::Definite(300.0), Space::MaxContent, &mut |_| {
                Ok(metrics())
            })
            .unwrap();
        engine
    })
    .join()
    .unwrap();
    let unchanged = engine
        .compute(Space::Definite(300.0), Space::MaxContent, &mut |_| {
            panic!("No retained callback")
        })
        .unwrap();
    assert!(unchanged.frames.is_empty());
}
