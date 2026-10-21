//! Pure retained-tree diagnostics. No platform rendering or interpreter work.
use relo_presentation::{
    style::LayoutStyle,
    tree::{Description, RetainedTree},
};
use serde_json::{Map, json};
use std::{hint::black_box, sync::Arc, time::Instant};

fn node(key: String, children: Vec<Arc<Description>>) -> Arc<Description> {
    Arc::new(Description {
        key,
        kind: "View".into(),
        layout: LayoutStyle::default(),
        properties: Map::new(),
        intrinsic_revision: None,
        intrinsic_metrics: None,
        children: children.into(),
    })
}
fn distribution(mut values: Vec<f64>) -> serde_json::Value {
    values.sort_by(f64::total_cmp);
    json!({"count":values.len(),"p50_us":values[values.len()/2],"p95_us":values[(values.len()*95).div_ceil(100)-1]})
}
fn main() {
    let repeats = std::env::args()
        .nth(1)
        .map(|n| n.parse::<usize>().expect("Repetition count"))
        .unwrap_or(1000);
    assert!((20..=100_000).contains(&repeats));
    let mut results = vec![];
    for count in [100, 1000, 9000] {
        let static_branch = node(
            "root/static".into(),
            (0..count)
                .map(|index| node(format!("root/static/{index}"), vec![]))
                .collect(),
        );
        let mut tree = RetainedTree::new(1);
        let initial = node(
            "root".into(),
            vec![static_branch.clone(), node("root/control".into(), vec![])],
        );
        let started = Instant::now();
        let candidate = tree.prepare(Some(initial)).unwrap();
        let cold = tree.commit(candidate).unwrap();
        let cold_us = started.elapsed().as_secs_f64() * 1e6;
        let cold_operations = cold.operations.len();
        drop(cold);
        let mut samples = vec![];
        let mut unchanged = vec![];
        let mut bytes = 0;
        let mut last_work = None;
        for turn in 0..repeats {
            let mut control = (*node("root/control".into(), vec![])).clone();
            control
                .properties
                .insert("value".into(), json!(turn % 2 == 0));
            let next = node(
                "root".into(),
                vec![static_branch.clone(), Arc::new(control)],
            );
            let started = Instant::now();
            let candidate = tree.prepare(Some(next.clone())).unwrap();
            let batch = black_box(tree.commit(candidate).unwrap());
            samples.push(started.elapsed().as_secs_f64() * 1e6);
            bytes = serde_json::to_vec(&batch).unwrap().len();
            assert_eq!(batch.work.visited_nodes, 3);
            assert_eq!(batch.operations.len(), 1);
            last_work = Some(batch.work);
            let started = Instant::now();
            let candidate = tree.prepare(Some(next)).unwrap();
            let batch = black_box(tree.commit(candidate).unwrap());
            unchanged.push(started.elapsed().as_secs_f64() * 1e6);
            assert_eq!(batch.work.visited_nodes, 1);
            assert!(batch.operations.is_empty());
        }
        results.push(json!({"nodes":count+3,"cold_us":cold_us,"cold_operations":cold_operations,"local_edit":distribution(samples),"unchanged":distribution(unchanged),"local_edit_batch_bytes":bytes,"local_edit_work":last_work}));
    }
    println!("{}",serde_json::to_string_pretty(&json!({"scope":"retained-tree-only","includes_platform_rendering":false,"includes_interpreter":false,"results":results})).unwrap());
}
