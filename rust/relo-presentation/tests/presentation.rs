use relo_presentation::{
    PresentationError,
    layout::{AvailableSpace as Space, Frame, IntrinsicMetrics},
    presentation::Presentation,
    style::{Display, LayoutStyle, Length},
    tree::{Description, NodeHandle, RenderOp},
};
use serde_json::{Map, Value, json};
use std::{collections::BTreeMap, sync::Arc};

fn leaf(key: &str) -> Arc<Description> {
    Arc::new(Description {
        key: key.into(),
        kind: "Text".into(),
        layout: LayoutStyle::default(),
        properties: Map::new(),
        intrinsic_revision: Some(1),
        intrinsic_metrics: None,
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
        intrinsic_metrics: None,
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

#[test]
fn layout_bridge_delivers_only_committed_address_changes_from_the_full_replay_journal() {
    use relo_presentation::session::PresentationSession;
    let mut replay = PresentationSession::new(1);
    let mut layout = PresentationSession::new(1);
    for input in [
        json!({"key":"root","kind":"Column","children":[{"key":"root/a","kind":"Text"},{"key":"root/b","kind":"Text"}]}),
        json!({"key":"root","kind":"Column","children":[{"key":"root/b","kind":"Text","intrinsicRevision":2},{"key":"root/a","kind":"Text"}]}),
        json!({"key":"root","kind":"Column","children":[{"key":"root/b","kind":"Text"},{"key":"root/c","kind":"Text"}]}),
        Value::Null,
    ] {
        let prepared = replay.prepare(input.clone(), false).unwrap();
        let full = replay
            .commit(prepared["token"].as_u64().unwrap() as u32)
            .unwrap();
        let token = layout.prepare_token(input, false).unwrap();
        let compact = serde_json::to_value(layout.commit_layout(token).unwrap()).unwrap();
        let expected: Vec<_> = full
            .operations
            .iter()
            .filter_map(|operation| match operation {
                RenderOp::Create { node, key, .. } => {
                    Some(json!({"op":"create","node":node,"key":key}))
                }
                RenderOp::Retire { node } => Some(json!({"op":"retire","node":node})),
                _ => None,
            })
            .collect();
        assert_eq!(compact["operations"], json!(expected));
        assert!(layout.commit_layout(token).is_err());
    }
    let token = layout
        .prepare_token(json!({"key":"root","kind":"View"}), false)
        .unwrap();
    assert!(
        layout
            .prepare_token(json!({"reuse":{"slot":999,"generation":1}}), false)
            .is_err()
    );
    assert!(layout.commit_layout(token).is_err());
}

#[test]
fn premeasured_intrinsics_match_callbacks_and_changes_invalidate_both_layouts() {
    let mut hinted = Presentation::new(1);
    let mut callback = Presentation::new(1);
    for (step, width) in [180.0, 60.0, 0.0, 240.0].into_iter().enumerate() {
        let metrics = IntrinsicMetrics {
            width: 140.0,
            height: 20.0 + step as f32,
            first_baseline: Some(15.0),
        };
        for (engine, use_hint) in [(&mut hinted, true), (&mut callback, false)] {
            let mut text = (*leaf("root/text")).clone();
            text.intrinsic_metrics = use_hint.then_some(metrics);
            text.intrinsic_revision = Some(if use_hint { 1 } else { step as u64 + 1 });
            let mut description = (*root(vec![Arc::new(text)])).clone();
            description.layout.width = Length::Percent(1.0);
            commit(engine, Some(Arc::new(description)));
        }
        let mut calls = 0;
        let actual = hinted
            .compute_targets(Space::Definite(width), Space::MaxContent, &mut |_| {
                calls += 1;
                Ok(metrics)
            })
            .unwrap();
        let mut native = |request: relo_presentation::layout::MeasureRequest| {
            let mut result = metrics;
            result.width = request
                .known_width
                .unwrap_or(match request.available_width {
                    Space::Definite(limit) => result.width.min(limit),
                    _ => result.width,
                });
            Ok(result)
        };
        let expected = callback
            .compute_targets(Space::Definite(width), Space::MaxContent, &mut native)
            .unwrap();
        assert_eq!(
            serde_json::to_value(actual.frames).unwrap(),
            serde_json::to_value(expected.frames).unwrap()
        );
        assert_eq!(calls, 0);
        let actual = hinted
            .compute(Space::Definite(width), Space::MaxContent, &mut |_| {
                calls += 1;
                Ok(metrics)
            })
            .unwrap();
        let expected = callback
            .compute(Space::Definite(width), Space::MaxContent, &mut native)
            .unwrap();
        assert_eq!(
            serde_json::to_value(actual.frames).unwrap(),
            serde_json::to_value(expected.frames).unwrap()
        );
        assert_eq!(calls, 0);
    }
    let mut invalid = (*leaf("root")).clone();
    invalid.intrinsic_metrics = Some(IntrinsicMetrics {
        width: -1.0,
        height: 20.0,
        first_baseline: None,
    });
    assert!(hinted.prepare(Some(Arc::new(invalid)), false).is_err());
    // Removing the hint restores the callback even with the same content revision.
    let mut description = (*root(vec![leaf("root/text")])).clone();
    description.layout.width = Length::Percent(1.0);
    commit(&mut hinted, Some(Arc::new(description)));
    let mut calls = 0;
    hinted
        .compute(Space::Definite(240.0), Space::MaxContent, &mut |_| {
            calls += 1;
            Ok(metrics())
        })
        .unwrap();
    assert!(calls > 0);
}

#[test]
fn flattened_ancestor_motion_delivers_physical_frames_for_unchanged_children() {
    let mut engine = Presentation::new(1);
    let mut wrapper = (*root(vec![leaf("root/wrapper/text")])).clone();
    wrapper.key = "root/wrapper".into();
    wrapper.layout.display = Display::Column;
    wrapper.layout.padding = [4.0; 4];
    wrapper
        .properties
        .insert("materialized".into(), json!(false));
    let mut description = (*root(vec![Arc::new(wrapper)])).clone();
    description.layout.display = Display::Column;
    description.layout.padding = [10.0; 4];
    commit(&mut engine, Some(Arc::new(description.clone())));
    let text = engine.tree().handle_for_key("root/wrapper/text").unwrap();
    let first = engine
        .compute(Space::Definite(300.0), Space::MaxContent, &mut |_| {
            Ok(metrics())
        })
        .unwrap();
    let first = first
        .frames
        .iter()
        .find(|value| value.node == text)
        .unwrap();
    assert_eq!(first.frame.x, 4.0);
    assert_eq!(first.native.as_ref().unwrap().frame.x, 14.0);
    assert_eq!(first.native.as_ref().unwrap().parent, engine.tree().root());
    description.layout.padding = [20.0; 4];
    commit(&mut engine, Some(Arc::new(description)));
    let moved = engine
        .compute(Space::Definite(300.0), Space::MaxContent, &mut |_| {
            Ok(metrics())
        })
        .unwrap();
    let moved = moved
        .frames
        .iter()
        .find(|value| value.node == text)
        .unwrap();
    assert_eq!(moved.frame.x, 4.0);
    assert_eq!(moved.native.as_ref().unwrap().frame.x, 24.0);
    assert_eq!(moved.native.as_ref().unwrap().absolute_x, 24.0);
}

#[test]
fn animated_content_uses_current_allocation_for_wrapping_and_alignment() {
    use relo_presentation::{
        presentation::{PresentedOverride, StyleOverride},
        style::Justify,
    };
    let mut engine = Presentation::new(1);
    let mut tile = (*root(vec![leaf("root/tile/text")])).clone();
    tile.key = "root/tile".into();
    tile.layout.display = Display::Column;
    tile.layout.width = Length::Fixed(280.0);
    tile.layout.height = Length::Fixed(160.0);
    tile.layout.justify = Justify::Center;
    commit(&mut engine, Some(root(vec![Arc::new(tile)])));
    engine
        .compute_targets(Space::Definite(360.0), Space::MaxContent, &mut |_| {
            Ok(metrics())
        })
        .unwrap();
    let tile = engine.tree().handle_for_key("root/tile").unwrap();
    let text = engine.tree().handle_for_key("root/tile/text").unwrap();
    engine
        .set_overrides(vec![PresentedOverride {
            node: tile,
            values: StyleOverride {
                width: Some(120.0),
                height: Some(96.0),
                ..Default::default()
            },
        }])
        .unwrap();
    let frames = engine
        .compute(Space::Definite(360.0), Space::MaxContent, &mut |_| {
            Ok(metrics())
        })
        .unwrap();
    let frame = frames
        .frames
        .iter()
        .find(|value| value.node == text)
        .unwrap()
        .frame;
    assert_eq!(frame.width, 120.0);
    assert_eq!(frame.y + frame.height / 2.0, 48.0);
}

#[test]
fn animated_allocation_reflows_siblings_without_changing_targets_or_document_revision() {
    use relo_presentation::presentation::{PresentedOverride, StyleOverride};
    let mut engine = Presentation::new(1);
    let mut first = (*leaf("root/a")).clone();
    first.layout.height = Length::Fixed(100.0);
    first.layout.min_height = Length::Fixed(80.0);
    first.layout.padding = [20.0; 4];
    first.layout.border = [2.0; 4];
    let mut description = (*root(vec![Arc::new(first), leaf("root/b")])).clone();
    description.layout.display = Display::Column;
    commit(&mut engine, Some(Arc::new(description)));
    let target = engine
        .compute_targets(Space::Definite(300.0), Space::MaxContent, &mut |_| {
            Ok(metrics())
        })
        .unwrap();
    let first = engine.tree().handle_for_key("root/a").unwrap();
    let sibling = engine.tree().handle_for_key("root/b").unwrap();
    assert_eq!(
        target
            .frames
            .iter()
            .find(|positioned| positioned.node == sibling)
            .unwrap()
            .frame
            .y,
        100.0
    );
    for height in [20.0, 0.0, 10.0, 40.0, 75.0] {
        engine
            .set_overrides(vec![PresentedOverride {
                node: first,
                values: StyleOverride {
                    height: Some(height),
                    ..Default::default()
                },
            }])
            .unwrap();
        let presented = engine
            .compute(Space::Definite(300.0), Space::MaxContent, &mut |_| {
                Ok(metrics())
            })
            .unwrap();
        assert_eq!(presented.revision, 1);
        assert_eq!(
            presented
                .frames
                .iter()
                .find(|positioned| positioned.node == sibling)
                .unwrap()
                .frame
                .y,
            height
        );
        let target = engine
            .compute_targets(Space::Definite(300.0), Space::MaxContent, &mut |_| {
                panic!("Targets stay cached during animation")
            })
            .unwrap();
        assert!(target.frames.is_empty());
        assert_eq!(target.work.frames_visited, 0);
    }
    assert!(
        engine
            .set_overrides(vec![PresentedOverride {
                node: first,
                values: StyleOverride {
                    height: Some(f32::NAN),
                    ..Default::default()
                }
            }])
            .is_err()
    );
    assert!(
        engine
            .compute(Space::Definite(300.0), Space::MaxContent, &mut |_| panic!())
            .unwrap()
            .frames
            .is_empty()
    );
    engine.set_overrides(vec![]).unwrap();
    let restored = engine
        .compute(Space::Definite(300.0), Space::MaxContent, &mut |_| {
            Ok(metrics())
        })
        .unwrap();
    assert_eq!(
        restored
            .frames
            .iter()
            .find(|positioned| positioned.node == sibling)
            .unwrap()
            .frame
            .y,
        100.0
    );
}

#[test]
fn retained_presence_can_allocate_hidden_targets_without_losing_their_layout_mode() {
    use relo_presentation::presentation::{PresentedOverride, StyleOverride};
    let mut engine = Presentation::new(1);
    let mut description = (*root(vec![leaf("root/a")])).clone();
    description.layout.hidden = true;
    commit(&mut engine, Some(Arc::new(description)));
    let node = engine.tree().root().unwrap();
    let hidden = engine
        .compute_targets(Space::Definite(300.0), Space::MaxContent, &mut |_| panic!())
        .unwrap();
    assert!(
        hidden
            .frames
            .iter()
            .all(|positioned| positioned.frame.height == 0.0)
    );
    engine
        .set_overrides(vec![PresentedOverride {
            node,
            values: StyleOverride {
                shown: Some(true),
                height: Some(10.0),
                ..Default::default()
            },
        }])
        .unwrap();
    let leaving = engine
        .compute(Space::Definite(300.0), Space::MaxContent, &mut |_| {
            Ok(metrics())
        })
        .unwrap();
    assert_eq!(
        leaving
            .frames
            .iter()
            .find(|positioned| positioned.node == node)
            .unwrap()
            .frame
            .height,
        10.0
    );
    let reset = engine.prepare(None, true).unwrap();
    engine.commit(reset).unwrap();
    assert!(
        engine
            .set_overrides(vec![PresentedOverride {
                node,
                values: StyleOverride::default()
            }])
            .is_err()
    );
}

#[test]
fn logical_keys_can_contain_long_ancestor_and_repeat_paths() {
    let key = format!("root/{}", "row/".repeat(2048));
    let mut engine = Presentation::new(1);
    commit(&mut engine, Some(root(vec![leaf(&key)])));
    assert!(
        engine
            .compute(Space::Definite(300.0), Space::MaxContent, &mut |_| Ok(
                metrics()
            ))
            .is_ok()
    );
}

#[test]
fn natural_and_presented_layout_share_metrics_and_invalidate_only_changed_content() {
    let row = |children| {
        let mut description = (*root(children)).clone();
        description.layout.height = Length::Fixed(100.0);
        description.layout.align = relo_presentation::style::Align::Start;
        Arc::new(description)
    };
    let mut engine = Presentation::new(1);
    let a = leaf("root/a");
    let b = leaf("root/b");
    commit(&mut engine, Some(row(vec![a.clone(), b.clone()])));
    engine
        .compute_targets(Space::Definite(300.0), Space::MaxContent, &mut |_| {
            Ok(metrics())
        })
        .unwrap();
    let presented = engine
        .compute(Space::Definite(300.0), Space::MaxContent, &mut |_| {
            panic!("Repeated native metric")
        })
        .unwrap();
    assert_eq!(presented.work.measurements, 0);
    // Natural geometry is also the presented geometry until an override exists.
    assert_eq!(presented.work.measurement_cache_hits, 0);
    let mut changed = (*a).clone();
    changed.intrinsic_revision = Some(2);
    commit(&mut engine, Some(row(vec![Arc::new(changed), b])));
    let handle = engine.tree().handle_for_key("root/a").unwrap();
    let measurement_address = format!("{}:{}", handle.slot, handle.generation);
    let mut calls = 0;
    engine
        .compute_targets(Space::Definite(300.0), Space::MaxContent, &mut |request| {
            assert_eq!(request.node, measurement_address);
            calls += 1;
            Ok(IntrinsicMetrics {
                height: 80.0,
                ..metrics()
            })
        })
        .unwrap();
    assert!(calls > 0);
    let changed = engine
        .compute(Space::Definite(300.0), Space::MaxContent, &mut |_| {
            panic!("Repeated changed metric")
        })
        .unwrap();
    assert_eq!(changed.work.measurements, 0);
    assert!(
        changed
            .frames
            .iter()
            .any(|positioned| positioned.frame.height == 80.0)
    );
    let node = engine.tree().handle_for_key("root/a").unwrap();
    engine.invalidate_intrinsic(node).unwrap();
    let retry = engine
        .compute(Space::Definite(300.0), Space::MaxContent, &mut |request| {
            assert_eq!(request.node, measurement_address);
            Ok(metrics())
        })
        .unwrap();
    assert!(retry.work.measurements > 0);
}

#[test]
fn overlay_tracks_stay_inside_fixed_bounds_despite_large_native_intrinsics() {
    let mut child = (*leaf("root/scrollbar")).clone();
    child.layout.width = Length::Percent(1.0);
    child.layout.height = Length::Percent(1.0);
    child.layout.stacked = true;
    let mut source = (*root(vec![Arc::new(child)])).clone();
    source.layout.display = Display::Overlay;
    source.layout.width = Length::Fixed(200.0);
    source.layout.height = Length::Fixed(100.0);
    let mut engine = Presentation::new(1);
    commit(&mut engine, Some(Arc::new(source)));
    let result = engine
        .compute(Space::Definite(200.0), Space::Definite(100.0), &mut |_| {
            Ok(IntrinsicMetrics {
                width: 200.0,
                height: 180.0,
                first_baseline: None,
            })
        })
        .unwrap();
    for positioned in result.frames {
        assert_eq!(positioned.frame.height, 100.0);
    }
}

#[test]
fn batched_style_source_preserves_native_policies_and_rejects_ambiguous_inputs() {
    use relo_presentation::session::PresentationSession;
    let mut session = PresentationSession::new(1);
    let source = json!({"kind":"Row","classes":"p-2 flex-1","padding":[8,8,8,8],
        "fillWidth":true,"fillHeight":true,"scrollChild":true,"minimumHeight":44});
    let input = json!({"key":"root","kind":"Row","source":source});
    let batch = session.prepare(input.clone(), false).unwrap();
    let style = &batch["batch"]["operations"][0]["layout"];
    assert_eq!(style["width"], json!({"percent":1.0}));
    assert_eq!(style["height"], json!({"percent":1.0}));
    assert_eq!(style["minHeight"], json!({"fixed":44.0}));
    assert_eq!(style["shrink"], json!(0.0));
    assert_eq!(style["padding"], json!([8.0, 8.0, 8.0, 8.0]));
    let mut ambiguous = input.clone();
    ambiguous["layout"] = json!({});
    assert!(session.prepare(ambiguous, false).is_err());
    let mut wrong_kind = input;
    wrong_kind["source"]["kind"] = json!("Text");
    assert!(session.prepare(wrong_kind, false).is_err());
}

#[test]
fn natural_frame_adoption_then_overrides_match_fresh_layout_after_content_and_constraint_changes() {
    use relo_presentation::presentation::{PresentedOverride, StyleOverride};
    let mut retained = Presentation::new(1);
    for step in 0..16 {
        let width = if step % 3 == 0 { 180.0 } else { 300.0 };
        let mut first = (*leaf("root/a")).clone();
        first.layout.height = Length::Fixed(20.0 + step as f32);
        let mut description = (*root(vec![Arc::new(first), leaf("root/b")])).clone();
        description.layout.width = Length::Fixed(width);
        description.layout.display = Display::Column;
        let description = Arc::new(description);
        commit(&mut retained, Some(description.clone()));
        retained
            .compute_targets(Space::Definite(width), Space::MaxContent, &mut |_| {
                Ok(metrics())
            })
            .unwrap();
        let mut fresh = Presentation::new(1);
        commit(&mut fresh, Some(description));
        for engine in [&mut retained, &mut fresh] {
            let first = engine.tree().handle_for_key("root/a").unwrap();
            engine
                .set_overrides(if step % 2 == 0 {
                    vec![]
                } else {
                    vec![PresentedOverride {
                        node: first,
                        values: StyleOverride {
                            height: Some(8.0),
                            ..Default::default()
                        },
                    }]
                })
                .unwrap();
            engine.require_full_frames();
        }
        let actual = retained
            .compute(Space::Definite(width), Space::MaxContent, &mut |_| {
                Ok(metrics())
            })
            .unwrap();
        let expected = fresh
            .compute(Space::Definite(width), Space::MaxContent, &mut |_| {
                Ok(metrics())
            })
            .unwrap();
        let rectangles = |batch: relo_presentation::presentation::FrameBatch| {
            batch
                .frames
                .into_iter()
                .map(|frame| frame.frame)
                .collect::<Vec<_>>()
        };
        assert_eq!(rectangles(actual), rectangles(expected), "step {step}");
    }
}
