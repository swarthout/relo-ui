use relo_presentation::{
    PresentationError,
    layout::{AvailableSpace as Space, Frame, IntrinsicMetrics, LayoutNode, LayoutTree},
    style::{Display, LayoutStyle, Length},
};
use serde::Deserialize;
use std::collections::BTreeMap;

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct Fixture {
    name: String,
    root: LayoutNode,
    available_width: f32,
    expected: BTreeMap<String, Frame>,
}
#[test]
fn css_reference_geometry() {
    let fixtures: Vec<Fixture> =
        serde_json::from_str(include_str!("../../../fixtures/layout-css.json")).unwrap();
    for fixture in fixtures {
        let mut tree = LayoutTree::new(&fixture.root).unwrap();
        let result = tree
            .compute(
                Space::Definite(fixture.available_width),
                Space::MaxContent,
                &mut |_| panic!("Fixed fixture needs no measurements"),
            )
            .unwrap();
        assert_eq!(result.frames, fixture.expected, "{}", fixture.name);
    }
}
fn row() -> LayoutNode {
    let leaf = |key: &str| LayoutNode {
        key: key.into(),
        style: LayoutStyle::default(),
        measurable: true,
        children: vec![],
    };
    LayoutNode {
        key: "root".into(),
        style: LayoutStyle {
            display: Display::Row,
            width: Length::Fixed(300.0),
            ..Default::default()
        },
        measurable: false,
        children: vec![leaf("left"), leaf("right")],
    }
}
fn metrics() -> IntrinsicMetrics {
    IntrinsicMetrics {
        width: 40.0,
        height: 20.0,
        first_baseline: Some(15.0),
    }
}
#[test]
fn retained_layout_skips_warm_probes_and_invalidates_only_changed_intrinsics() {
    let description = row();
    let mut tree = LayoutTree::new(&description).unwrap();
    let mut measured = vec![];
    let mut measure = |request: relo_presentation::layout::MeasureRequest| {
        measured.push(request.node);
        Ok(metrics())
    };
    let first = tree
        .compute(Space::Definite(300.0), Space::MaxContent, &mut measure)
        .unwrap();
    assert!(first.work.measurements > 0);
    let warm = tree
        .compute(Space::Definite(300.0), Space::MaxContent, &mut measure)
        .unwrap();
    assert_eq!(warm.work.measurements, 0);
    assert_eq!(warm.work.frames_changed, 0);
    assert_eq!(warm.frames, first.frames);
    measured.clear();
    tree.invalidate_intrinsic("left").unwrap();
    let changed = tree
        .compute(Space::Definite(300.0), Space::MaxContent, &mut |request| {
            measured.push(request.node);
            Ok(metrics())
        })
        .unwrap();
    assert!(changed.work.measurements > 0);
    assert!(measured.iter().all(|key| key == "left"));
}
#[test]
fn failed_measurements_do_not_poison_retained_layout() {
    let mut tree = LayoutTree::new(&row()).unwrap();
    assert!(
        tree.compute(Space::Definite(300.0), Space::MaxContent, &mut |_| Err(
            PresentationError("Host measurement failed".into())
        ))
        .is_err()
    );
    let valid = tree
        .compute(Space::Definite(300.0), Space::MaxContent, &mut |_| {
            Ok(metrics())
        })
        .unwrap();
    assert!(valid.work.measurements > 0);
    assert_eq!(valid.frames["left"].width, 40.0);
    tree.invalidate_intrinsic("left").unwrap();
    assert!(
        tree.compute(Space::Definite(300.0), Space::MaxContent, &mut |_| Ok(
            IntrinsicMetrics {
                width: f32::NAN,
                ..metrics()
            }
        ))
        .is_err()
    );
    assert!(
        tree.compute(Space::Definite(-1.0), Space::MaxContent, &mut |_| Ok(
            metrics()
        ))
        .is_err()
    );
}
#[test]
fn validates_structure_and_style_before_retaining_them() {
    let mut description = row();
    description.children[1].key = "left".into();
    assert!(LayoutTree::new(&description).is_err());
    let mut tree = LayoutTree::new(&row()).unwrap();
    assert!(
        tree.set_style(
            "left",
            &LayoutStyle {
                grow: f32::NAN,
                ..Default::default()
            }
        )
        .is_err()
    );
    assert!(tree.set_style("missing", &LayoutStyle::default()).is_err());
    description = row();
    description.measurable = true;
    assert!(LayoutTree::new(&description).is_err());
}

#[test]
fn native_baselines_align_text_with_different_line_metrics() {
    use relo_presentation::style::Align;
    let mut description = row();
    description.style.align = Align::Baseline;
    let mut tree = LayoutTree::new(&description).unwrap();
    let result = tree
        .compute(Space::Definite(300.0), Space::MaxContent, &mut |request| {
            Ok(if request.node == "left" {
                metrics()
            } else {
                IntrinsicMetrics {
                    width: 40.0,
                    height: 30.0,
                    first_baseline: Some(10.0),
                }
            })
        })
        .unwrap();
    assert_eq!(
        result.frames["left"].y + 15.0,
        result.frames["right"].y + 10.0
    );
    assert_eq!(result.frames["root"].height, 35.0);
}

#[test]
fn nested_wrapping_probes_stay_bounded_as_depth_increases() {
    for depth in [2, 8, 32] {
        let mut node = LayoutNode {
            key: "text".into(),
            style: LayoutStyle::default(),
            measurable: true,
            children: vec![],
        };
        for level in 0..depth {
            node = LayoutNode {
                key: format!("column-{level}"),
                style: LayoutStyle::default(),
                measurable: false,
                children: vec![node],
            };
        }
        node.style.width = Length::Fixed(160.0);
        let mut tree = LayoutTree::new(&node).unwrap();
        let result = tree
            .compute(Space::Definite(160.0), Space::MaxContent, &mut |request| {
                let width = request
                    .known_width
                    .unwrap_or(match request.available_width {
                        Space::Definite(width) => width.min(400.0),
                        Space::MinContent => 40.0,
                        Space::MaxContent => 400.0,
                    });
                Ok(IntrinsicMetrics {
                    width,
                    height: (400.0 / width).ceil() * 20.0,
                    first_baseline: Some(15.0),
                })
            })
            .unwrap();
        assert_eq!(result.frames["text"].height, 60.0);
        assert!(
            result.work.measurements <= 8,
            "Depth {depth}: {:?}",
            result.work
        );
    }
}

#[test]
fn unchanged_frame_delivery_skips_snapshot_work_but_viewport_changes_recompute() {
    let description = row();
    let mut tree = LayoutTree::new(&description).unwrap();
    let first = tree
        .compute_delta(Space::Definite(300.0), Space::MaxContent, &mut |_| {
            Ok(metrics())
        })
        .unwrap();
    assert_eq!(first.frames.len(), 3);
    let warm = tree
        .compute_delta(Space::Definite(300.0), Space::MaxContent, &mut |_| {
            panic!("No warm measurement")
        })
        .unwrap();
    assert!(warm.frames.is_empty());
    assert_eq!(warm.work.frames_visited, 0);
    tree.set_style(
        "root",
        &LayoutStyle {
            width: Length::Fixed(400.0),
            ..description.style
        },
    )
    .unwrap();
    let changed = tree
        .compute_delta(Space::Definite(400.0), Space::MaxContent, &mut |_| {
            Ok(metrics())
        })
        .unwrap();
    assert_eq!(changed.frames.len(), 1);
    assert_eq!(changed.frames["root"].width, 400.0);
    assert!(changed.work.frames_visited > 0);
}

#[test]
fn padded_and_fixed_text_boxes_keep_their_native_baseline() {
    use relo_presentation::style::Align;
    for fixed in [false, true] {
        let mut description = row();
        description.style.align = Align::Baseline;
        let mut children = description.children.clone();
        children[0].style.padding[0] = 10.0;
        if fixed {
            children[0].style.width = Length::Fixed(40.0);
            children[0].style.height = Length::Fixed(30.0);
            children[1].style.width = Length::Fixed(40.0);
            children[1].style.height = Length::Fixed(30.0);
        }
        description.children = children;
        let mut tree = LayoutTree::new(&description).unwrap();
        let result = tree
            .compute(Space::Definite(300.0), Space::MaxContent, &mut |request| {
                Ok(if request.node == "left" {
                    metrics()
                } else {
                    IntrinsicMetrics {
                        width: 40.0,
                        height: 30.0,
                        first_baseline: Some(10.0),
                    }
                })
            })
            .unwrap();
        assert_eq!(
            result.frames["left"].y + 10.0 + 15.0,
            result.frames["right"].y + 10.0,
            "Fixed: {fixed}"
        );
        assert_eq!(result.frames["root"].height, 45.0);
    }
}

#[test]
fn changing_baseline_alignment_invalidates_fixed_leaf_measurements() {
    use relo_presentation::style::Align;
    let mut description = row();
    description.style.align = Align::Start;
    for child in &mut description.children {
        child.style.width = Length::Fixed(40.0);
        child.style.height = Length::Fixed(30.0);
    }
    let mut tree = LayoutTree::new(&description).unwrap();
    tree.compute(Space::Definite(300.0), Space::MaxContent, &mut |request| {
        Ok(IntrinsicMetrics {
            width: 40.0,
            height: 30.0,
            first_baseline: Some(if request.node == "left" { 15.0 } else { 10.0 }),
        })
    })
    .unwrap();
    description.style.align = Align::Baseline;
    tree.set_style("root", &description.style).unwrap();
    let result = tree
        .compute(Space::Definite(300.0), Space::MaxContent, &mut |request| {
            Ok(IntrinsicMetrics {
                width: 40.0,
                height: 30.0,
                first_baseline: Some(if request.node == "left" { 15.0 } else { 10.0 }),
            })
        })
        .unwrap();
    assert!(result.work.measurements >= 2);
    assert_eq!(
        result.frames["left"].y + 15.0,
        result.frames["right"].y + 10.0
    );
}

#[test]
fn recreating_native_views_requires_full_frame_delivery() {
    let mut tree = LayoutTree::new(&row()).unwrap();
    let first = tree
        .compute_delta(Space::Definite(300.0), Space::MaxContent, &mut |_| {
            Ok(metrics())
        })
        .unwrap();
    tree.require_full_frames();
    let restored = tree
        .compute_delta(Space::Definite(300.0), Space::MaxContent, &mut |_| {
            panic!("Geometry cache is valid")
        })
        .unwrap();
    assert_eq!(restored.frames, first.frames);
    assert_eq!(restored.work.measurements, 0);
}
