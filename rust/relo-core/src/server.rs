//! Server entry points run portable checks. Application-specific decoding stays on clients.
use crate::clock::Instant;
use crate::{
    document::{CompiledDocument, NativeContract, Registrations, Requirements},
    error, invalid,
    language::{Result, record, string},
    preparation::{self, RenderNode},
    runtime::{Runtime, Turn},
};
use serde_json::{Value, json};
use std::collections::BTreeSet;

fn portable_registrations(requirements: &Requirements) -> Registrations {
    Registrations {
        components: requirements
            .components
            .iter()
            .map(|name| {
                (
                    name.clone(),
                    NativeContract {
                        maximum_children: 10_000,
                        ..Default::default()
                    },
                )
            })
            .collect(),
        actions: requirements.actions.clone(),
        bindings: requirements.bindings.clone(),
        navigation: requirements.navigation,
        ..Default::default()
    }
}
pub fn validate(input: &str, xml: bool) -> Value {
    let result = (|| -> Result<(Requirements, usize)> {
        let document = if xml {
            CompiledDocument::compile(input, Default::default())?
        } else {
            CompiledDocument::decode(input)?
        };
        let requirements = document.validate(None)?;
        if !requirements.bindings.is_empty() {
            return Ok((requirements, 0));
        }
        let stage = preparation::prepare(
            &document,
            &document.data,
            &Default::default(),
            &portable_registrations(&requirements),
            &Default::default(),
        )?;
        Ok((requirements, nodes(&stage.graph).len()))
    })();
    match result {
        Ok((requirements, count)) => {
            json!({"valid":true,"scope":if requirements.bindings.is_empty() {"portable-evaluated"}else {"portable-preflight"},"complete":false,"evaluationComplete":requirements.bindings.is_empty(),"coreVersion":env!("CARGO_PKG_VERSION"),"protocolVersion":1,"nodeCount":if requirements.bindings.is_empty(){Some(count)}else{None},"requirements":requirements,"diagnostics":[],"deferred":["native-registrations","custom-input-decoding","host-binding-values","interaction-execution"]})
        }
        Err(e) => {
            json!({"valid":false,"scope":"portable-evaluated","complete":false,"coreVersion":env!("CARGO_PKG_VERSION"),"protocolVersion":1,"diagnostics":[e]})
        }
    }
}
pub fn nodes(node: &RenderNode) -> Vec<&RenderNode> {
    if !node.shown {
        vec![]
    } else {
        std::iter::once(node)
            .chain(node.children.iter().flat_map(nodes))
            .collect()
    }
}
fn settle(
    runtime: &mut Runtime,
    mut turn: Turn,
    calls: &mut Vec<Value>,
    outputs: &mut Vec<Value>,
    mocks: &serde_json::Map<String, Value>,
) -> Result<()> {
    let mut work = 0;
    loop {
        work += 1;
        if work > 1000 {
            return Err(error("limitExceeded", "Verifier turn limit"));
        }
        if let Some(e) = turn.errors.first() {
            return Err(e.clone());
        }
        outputs.extend(turn.outputs);
        if let Some(candidate) = turn.candidate {
            let next = runtime.commit(candidate["token"].as_u64().unwrap())?;
            // Effects are emitted only after their candidate is accepted.
            if !turn.effects.is_empty() {
                return Err(invalid("Unacknowledged effect checkpoint"));
            }
            turn = next;
            continue;
        }
        if turn.effects.is_empty() {
            return Ok(());
        }
        if turn.effects.len() != 1 {
            return Err(invalid("Ambiguous mock effect batch"));
        }
        let effect = turn.effects.remove(0);
        if effect.kind != "call" {
            return Err(error(
                "unavailable",
                "Verifier has no executor for this effect",
            ));
        }
        calls.push(json!({"name":effect.name,"payload":effect.payload}));
        let result = if let Some(mock) = mocks.get(&effect.name).and_then(Value::as_object) {
            if let Some(message) = mock.get("error").and_then(Value::as_str) {
                Err(error("unavailable", message))
            } else {
                Ok(mock.get("result").cloned().unwrap_or(json!({})))
            }
        } else if effect.name == "assistant.save" {
            Ok(effect.payload.get("value").cloned().unwrap_or(json!({})))
        } else if effect.name == "assistant.followup" {
            Ok(json!({"accepted":true}))
        } else {
            Err(invalid("Behavior trace needs an action mock"))
        };
        turn = runtime.complete(effect.id, result)?;
    }
}
pub fn verify(input: &str) -> Value {
    match verify_result(input) {
        Ok(value) => value,
        Err(e) => {
            json!({"valid":false,"error":{"code":e.code,"message":e.message,"location":e.location.unwrap_or_default()}})
        }
    }
}
fn verify_result(input: &str) -> Result<Value> {
    if input.len() > 1_048_576 {
        return Err(error("limitExceeded", "Verifier request byte limit"));
    }
    let started = Instant::now();
    let request = crate::decode_value(input)?;
    let request = record(&request)?;
    let document = CompiledDocument::decode(
        &request
            .get("document")
            .ok_or_else(|| invalid("document is required"))?
            .to_string(),
    )?;
    let requirements = document.validate(None)?;
    let actions: BTreeSet<String> = [
        "assistant.followup",
        "assistant.save",
        "assistant.cart",
        "assistant.checkout",
        "assistant.list",
    ]
    .into_iter()
    .map(str::to_owned)
    .collect();
    let registrations = Registrations {
        components: [(
            "Map".into(),
            NativeContract {
                events: ["select".into()].into(),
                maximum_children: 10_000,
                ..Default::default()
            },
        )]
        .into(),
        actions,
        ..Default::default()
    };
    let mut runtime = Runtime::new(document, registrations, Default::default())?;
    let prepared = started.elapsed().as_secs_f64() * 1000.0;
    let empty = serde_json::Map::new();
    let mocks = request
        .get("mocks")
        .map(record)
        .transpose()?
        .unwrap_or(&empty);
    let steps = request
        .get("steps")
        .map(|v| v.as_array().ok_or_else(|| invalid("Steps must be a list")))
        .transpose()?
        .cloned()
        .unwrap_or_default();
    if steps.len() > 40 {
        return Err(error("limitExceeded", "At most 40 behavior steps"));
    }
    let mut calls = vec![];
    let mut outputs = vec![];
    for step in steps {
        let step = record(&step)?;
        let first_call = calls.len();
        if let Some(label) = step.get("label") {
            let label = string(label)?;
            let candidates = nodes(&runtime.core.stage.graph)
                .into_iter()
                .filter(|n| {
                    n.props.get("label").and_then(Value::as_str) == Some(label)
                        || n.props.get("title").and_then(Value::as_str) == Some(label)
                })
                .collect::<Vec<_>>();
            if candidates.len() != 1 {
                return Err(invalid("Expected one visible control with this label"));
            }
            let id = candidates[0].id.clone();
            let event = step.get("event").map(string).transpose()?.unwrap_or(
                if step.contains_key("value") {
                    "change"
                } else {
                    "press"
                },
            );
            let payload = if let Some(value) = step.get("value") {
                json!({"value":value})
            } else {
                step.get("payload").cloned().unwrap_or(json!({}))
            };
            let turn = runtime.dispatch(id, event.into(), payload)?;
            settle(&mut runtime, turn, &mut calls, &mut outputs, mocks)?;
        }
        let texts = nodes(&runtime.core.stage.graph)
            .iter()
            .filter_map(|n| n.props.get("text").and_then(Value::as_str))
            .collect::<Vec<_>>();
        if let Some(text) = step.get("assertText")
            && !texts
                .iter()
                .any(|t| t.contains(text.as_str().unwrap_or("")))
        {
            return Err(invalid("Expected visible text"));
        }
        if let Some(text) = step.get("assertAbsentText")
            && texts
                .iter()
                .any(|t| t.contains(text.as_str().unwrap_or("")))
        {
            return Err(invalid("Unexpected visible text"));
        }
        if let Some(action) = step.get("assertAction") {
            let calls = if step.contains_key("label") {
                &calls[first_call..]
            } else {
                &calls[..]
            };
            if !calls.iter().any(|c| c["name"] == *action) {
                return Err(invalid("Expected action"));
            }
        }
    }
    let visible = nodes(&runtime.core.stage.graph);
    let texts = visible
        .iter()
        .filter_map(|n| n.props.get("text"))
        .collect::<Vec<_>>();
    let images = visible
        .iter()
        .filter(|n| n.tag == "Image")
        .filter_map(|n| n.props.get("source"))
        .collect::<Vec<_>>();
    let controls=visible.iter().filter(|n|["Pressable","Button","TextField","TextArea","Checkable","Range","Map"].contains(&n.tag.as_str())).map(|n|json!({"type":n.tag,"label":n.props.get("label").or_else(||n.props.get("title")).cloned().unwrap_or(json!(""))})).collect::<Vec<_>>();
    Ok(
        json!({"valid":true,"scope":"portable-mocked-behavior","complete":!requirements.custom_inputs_deferred,"deferred":if requirements.custom_inputs_deferred {vec!["custom-input-decoding"]}else {vec![]},"nodeCount":visible.len(),"texts":texts,"controls":controls,"images":images,"calls":calls,"outputs":outputs,"timings":{"prepare_ms":prepared,"behavior_ms":started.elapsed().as_secs_f64()*1000.0-prepared}}),
    )
}
