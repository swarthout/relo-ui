//! Diagnostic comparison of the numeric legacy solver and retained tree layout.
//! This is not a browser/native interaction or scrolling benchmark.
use relo_core::layout::{Config, Item, Request, finish, measure_sizes};
use relo_presentation::{
    layout::{AvailableSpace as Space, LayoutNode, LayoutTree},
    style::{Align, Display, LayoutStyle, Length},
};
use serde_json::json;
use std::{hint::black_box, time::Instant};

fn distribution(mut values: Vec<f64>) -> serde_json::Value {
    values.sort_by(f64::total_cmp);
    json!({"count":values.len(),"p50_us":values[values.len()/2],"p95_us":values[(values.len()*95).div_ceil(100)-1]})
}
fn timed<T>(samples: &mut Vec<f64>, operation: impl FnOnce() -> T) -> T {
    let start = Instant::now();
    let result = black_box(operation());
    samples.push(start.elapsed().as_secs_f64() * 1e6);
    result
}
fn main() {
    let repeats = std::env::args()
        .nth(1)
        .map(|n| n.parse::<usize>().expect("positive repetition count"))
        .unwrap_or(500);
    assert!((20..=100_000).contains(&repeats));
    let mut reports = vec![];
    for (name, count, wrap) in [("wide-row", 200, false), ("calendar-cells", 42, true)] {
        let width = 350.0;
        let request = Request {
            items: (0..count)
                .map(|_| Item {
                    basis: 50.0,
                    grow: 0.0,
                    shrink: 0.0,
                    min_main: 0.0,
                    max_main: None,
                    align: None,
                })
                .collect(),
            config: Config {
                main_limit: Some(width),
                exact_main: true,
                cross_limit: None,
                exact_cross: false,
                wrap,
                main_gap: 0.0,
                cross_gap: 4.0,
                align: "start".into(),
                justify: "start".into(),
                content: "start".into(),
                stretch_lines: false,
                reverse_main: false,
                reverse_cross: false,
            },
        };
        let cross = vec![30.0; count];
        let root = LayoutNode {
            key: "root".into(),
            style: LayoutStyle {
                display: Display::Row,
                width: Length::Fixed(width as f32),
                wrap,
                gap_y: 4.0,
                align: Align::Start,
                ..Default::default()
            },
            measurable: false,
            children: (0..count)
                .map(|index| LayoutNode {
                    key: index.to_string(),
                    style: LayoutStyle {
                        width: Length::Fixed(50.0),
                        height: Length::Fixed(30.0),
                        min_width: Length::Fixed(0.0),
                        shrink: 0.0,
                        ..Default::default()
                    },
                    measurable: false,
                    children: vec![],
                })
                .collect(),
        };
        let mut tree = LayoutTree::new(&root).unwrap();
        let geometry = finish(&request, &cross).unwrap();
        let snapshot = tree
            .compute(
                Space::Definite(width as f32),
                Space::MaxContent,
                &mut |_| panic!("Fixed leaf"),
            )
            .unwrap();
        for (index, expected) in geometry.boxes.iter().enumerate() {
            let frame = snapshot.frames[&index.to_string()];
            assert_eq!(
                (frame.x, frame.y, frame.width, frame.height),
                (
                    expected.main as f32,
                    expected.cross as f32,
                    expected.main_size as f32,
                    expected.cross_size as f32
                )
            );
        }
        let mut legacy = vec![];
        let mut retained = vec![];
        let mut cold = vec![];
        let mut deltas = vec![];
        for _ in 0..repeats {
            timed(&mut legacy, || {
                black_box(measure_sizes(black_box(&request)).unwrap());
                finish(black_box(&request), black_box(&cross)).unwrap()
            });
            timed(&mut retained, || {
                tree.compute(
                    Space::Definite(width as f32),
                    Space::MaxContent,
                    &mut |_| panic!("Fixed leaf"),
                )
                .unwrap()
            });
            let delta = timed(&mut deltas, || {
                tree.compute_delta(
                    Space::Definite(width as f32),
                    Space::MaxContent,
                    &mut |_| panic!("Fixed leaf"),
                )
                .unwrap()
            });
            assert!(delta.frames.is_empty());
            assert_eq!(delta.work.frames_visited, 0);
            timed(&mut cold, || {
                let mut tree = LayoutTree::new(black_box(&root)).unwrap();
                tree.compute(
                    Space::Definite(width as f32),
                    Space::MaxContent,
                    &mut |_| panic!("Fixed leaf"),
                )
                .unwrap()
            });
        }
        reports.push(json!({"name":name,"nodes":count+1,"legacy_numeric_two_calls":distribution(legacy),"taffy_retained_including_snapshot":distribution(retained),"taffy_unchanged_delta":distribution(deltas),"taffy_cold_including_tree":distribution(cold),"warm_work":tree.compute(Space::Definite(width as f32),Space::MaxContent,&mut |_| panic!("Fixed leaf")).unwrap().work}));
    }
    println!("{}",serde_json::to_string_pretty(&json!({"scope":"fixed-geometry-microbenchmark","includes_platform_measurement":false,"includes_native_numeric_caches":false,"results":reports})).unwrap());
}
