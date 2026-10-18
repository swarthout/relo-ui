//! Core dispatch/preparation/transport diagnostics. These timings exclude native
//! decoding, layout, painting, input delivery and compositor presentation.
use relo_core::{document::CompiledDocument, runtime::Runtime};
use serde_json::json;
use std::{hint::black_box, time::Instant};

fn distribution(mut values: Vec<f64>) -> serde_json::Value {
    values.sort_by(f64::total_cmp);
    json!({"count":values.len(),"p50_us":values[values.len()/2],"p95_us":values[(values.len()*95).div_ceil(100)-1]})
}
fn main() {
    let repeats = std::env::args()
        .nth(1)
        .map(|value| value.parse::<usize>().unwrap())
        .unwrap_or(100);
    assert!((20..=10_000).contains(&repeats));
    let mut results = Vec::new();
    for branches in [10, 100, 900] {
        let branch = "<Column><Text text='1'/><Text text='2'/><Text text='3'/><Text text='4'/><Text text='5'/><Text text='6'/><Text text='7'/><Text text='8'/></Column>";
        let source = format!(
            "<Column state=\"{{value:false}}\"><Toggle label='Enabled' model='value'/><Column>{}</Column></Column>",
            branch.repeat(branches)
        );
        let started = Instant::now();
        let document = CompiledDocument::compile(&source, Default::default()).unwrap();
        let mut runtime = Runtime::new(document, Default::default(), Default::default()).unwrap();
        let cold_us = started.elapsed().as_secs_f64() * 1e6;
        runtime.core.compact_transport = true;
        let toggle = runtime.core.stage.graph.children[0].id.clone();
        let mut samples = Vec::new();
        let mut transport = 0;
        for turn in 0..(repeats + 20) {
            let started = Instant::now();
            let candidate = runtime
                .dispatch(toggle.clone(), "change".into(), json!({"value":turn%2==0}))
                .unwrap();
            assert!(candidate.errors.is_empty());
            let candidate = candidate.candidate.expect("Changed input has a candidate");
            let serialized = serde_json::to_vec(&candidate).unwrap();
            transport = serialized.len();
            black_box(serialized);
            let result = runtime
                .commit(candidate["token"].as_u64().unwrap())
                .unwrap();
            assert!(result.errors.is_empty() && result.candidate.is_none());
            let elapsed = started.elapsed().as_secs_f64() * 1e6;
            if turn >= 20 {
                samples.push(elapsed);
            }
        }
        results.push(json!({"warmup":20,"branches":branches,"logical_instances":runtime.core.stage.work.charged_instances,"cold_compile_prepare_us":cold_us,"dispatch_prepare_encode_commit":distribution(samples),"work":runtime.core.stage.work,"transport_bytes":transport,"retained_logical_bytes":runtime.core.stage.retained_bytes()}));
    }
    println!("{}", serde_json::to_string_pretty(&results).unwrap());
}
