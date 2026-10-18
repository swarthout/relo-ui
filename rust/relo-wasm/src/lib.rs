//! Internal browser bridge. Applications consume the TypeScript facade, not this ABI.
use relo_core::{Diagnostic, document::CompiledDocument, runtime::Runtime};
use serde::de::DeserializeOwned;
use serde_json::{Map, Value, json};
use wasm_bindgen::prelude::*;
#[cfg(feature = "presentation-probe")]
mod layout_probe;
mod mount;
mod presentation;
mod viewport;

fn failure(message: &str) -> JsValue {
    diagnostic(Diagnostic {
        code: "invalidArguments".into(),
        message: message.into(),
        location: None,
    })
}
fn diagnostic(error: Diagnostic) -> JsValue {
    JsValue::from_str(&json!(error).to_string())
}
fn decode<T: DeserializeOwned>(input: &str) -> Result<T, JsValue> {
    serde_json::from_value(relo_core::decode_value(input).map_err(diagnostic)?)
        .map_err(|_| failure("Invalid bridge input"))
}
fn record(input: &str) -> Result<Map<String, Value>, JsValue> {
    decode(input)
}
fn token(input: &str) -> Result<u64, JsValue> {
    input.parse().map_err(|_| failure("Invalid token"))
}
fn stringify_token(value: &mut Value, key: &str) {
    if let Some(number) = value.get(key).and_then(Value::as_u64) {
        value[key] = json!(number.to_string());
    }
}
fn stage(mut value: Value) -> String {
    stringify_token(&mut value, "token");
    value.to_string()
}
fn turn(mut value: relo_core::runtime::Turn) -> String {
    // Move the candidate instead of serializing its already materialized Value again.
    let candidate = value.candidate.take();
    let mut value = json!(value);
    value["candidate"] = candidate.unwrap_or(Value::Null);
    if let Some(candidate) = value.get_mut("candidate") {
        stringify_token(candidate, "token");
    }
    for effect in value["effects"].as_array_mut().unwrap() {
        stringify_token(effect, "id");
        stringify_token(effect, "generation");
    }
    for id in value["cancelled"].as_array_mut().unwrap() {
        *id = json!(id.as_u64().unwrap().to_string());
    }
    value.to_string()
}

#[wasm_bindgen]
pub fn compile_document(input: &str) -> Result<String, JsValue> {
    let document = CompiledDocument::decode(input).map_err(diagnostic)?;
    Ok(json!({"source":document.source,"data":document.data,"format":1}).to_string())
}
#[wasm_bindgen]
pub fn validate(input: &str) -> String {
    relo_core::server::validate(input, false).to_string()
}
#[wasm_bindgen]
pub fn verify(input: &str) -> String {
    relo_core::server::verify(input).to_string()
}
#[wasm_bindgen]
pub fn evaluate_expression(source: &str, values: &str) -> Result<String, JsValue> {
    let values = record(values)?;
    let result = relo_core::language::expression(source)
        .map_err(diagnostic)?
        .eval(
            &|name| {
                values.get(name).cloned().ok_or_else(|| Diagnostic {
                    code: "expressionError".into(),
                    message: "Unbound identifier".into(),
                    location: None,
                })
            },
            &mut Default::default(),
        )
        .map_err(diagnostic)?;
    Ok(result.to_string())
}
#[wasm_bindgen]
pub fn requirements(input: &str) -> Result<String, JsValue> {
    Ok(json!(relo_core::document::validate_portable(input).map_err(diagnostic)?).to_string())
}
#[wasm_bindgen]
pub fn builtin_contracts() -> String {
    json!(relo_core::contracts::builtins()).to_string()
}
#[wasm_bindgen]
pub fn valid_registration(name: &str, kind: &str) -> bool {
    relo_core::document::valid_registration_name(name, kind)
}
#[wasm_bindgen]
pub fn layout_style(classes: &str) -> String {
    relo_core::layout_style::parse(classes).to_string()
}
#[wasm_bindgen]
pub fn expand_theme(theme: &str, classes: &str, control: bool) -> Result<String, JsValue> {
    let theme: relo_core::primitives::Theme = decode(theme)?;
    theme.expand(classes, control).map_err(diagnostic)
}
#[wasm_bindgen]
pub fn flex_measure(request: &str) -> Result<Vec<f64>, JsValue> {
    relo_core::layout::measure_sizes(&decode(request)?).map_err(diagnostic)
}
#[wasm_bindgen]
pub fn flex_finish(request: &str, cross_sizes: &[f64]) -> Result<String, JsValue> {
    Ok(
        json!(relo_core::layout::finish(&decode(request)?, cross_sizes).map_err(diagnostic)?)
            .to_string(),
    )
}
#[wasm_bindgen]
pub fn motion_compile(classes: &str, states: u32, reduced: bool) -> Result<String, JsValue> {
    relo_core::motion::compile(classes, states, reduced)
        .map(|plan| json!(plan).to_string())
        .map_err(|error| failure(&error))
}
#[wasm_bindgen]
pub fn motion_transition(state: u32, features: u32, mask: u32) -> Vec<u32> {
    relo_core::motion::lifecycle::transition(state, features, mask)
        .words()
        .to_vec()
}
#[wasm_bindgen]
pub fn motion_sample(rows: &mut [f64], now: f64) -> Result<usize, JsValue> {
    if rows.len() > relo_core::motion::CAPACITY * relo_core::motion::STRIDE
        || !rows.len().is_multiple_of(relo_core::motion::STRIDE)
        || !now.is_finite()
    {
        return Err(failure("Invalid motion batch"));
    }
    Ok(relo_core::motion::sample(rows, now))
}
#[wasm_bindgen]
pub fn motion_retarget(
    row: &mut [f64],
    target: f64,
    now: f64,
    animated: bool,
) -> Result<(), JsValue> {
    if row.len() != relo_core::motion::STRIDE || !target.is_finite() || !now.is_finite() {
        return Err(failure("Invalid motion row"));
    }
    relo_core::motion::retarget(row, target, now, animated);
    Ok(())
}
#[wasm_bindgen]
pub fn motion_rebase(row: &mut [f64], delta: f64, now: f64, animated: bool) -> Result<(), JsValue> {
    if row.len() != relo_core::motion::STRIDE || !delta.is_finite() || !now.is_finite() {
        return Err(failure("Invalid motion rebase"));
    }
    relo_core::motion::rebase(row, delta, now, animated);
    Ok(())
}
#[wasm_bindgen]
pub fn motion_linear_color(rgba: &[f64]) -> Result<Vec<f64>, JsValue> {
    let rgba: [f64; 4] = rgba.try_into().map_err(|_| failure("Expected RGBA"))?;
    if rgba.iter().any(|n| !n.is_finite()) {
        return Err(failure("Invalid color"));
    }
    Ok(relo_core::motion::linear_color(rgba).to_vec())
}
#[wasm_bindgen]
pub fn motion_display_color(rgba: &[f64]) -> Result<Vec<f64>, JsValue> {
    let rgba: [f64; 4] = rgba.try_into().map_err(|_| failure("Expected RGBA"))?;
    if rgba.iter().any(|n| !n.is_finite()) {
        return Err(failure("Invalid color"));
    }
    Ok(relo_core::motion::display_color(rgba).to_vec())
}

#[wasm_bindgen]
pub struct WasmSession {
    inner: Runtime,
}
#[wasm_bindgen]
impl WasmSession {
    #[wasm_bindgen(constructor)]
    pub fn new(document: &str, registrations: &str, host: &str) -> Result<WasmSession, JsValue> {
        let mut inner = Runtime::new(
            CompiledDocument::decode(document).map_err(diagnostic)?,
            decode(registrations)?,
            record(host)?,
        )
        .map_err(diagnostic)?;
        inner.core.compact_transport = true;
        Ok(Self { inner })
    }
    pub fn snapshot(&self) -> String {
        self.inner.core.stage.compact_value().to_string()
    }
    pub fn prepare_update(&mut self, data: &str) -> Result<String, JsValue> {
        self.inner
            .prepare_update(record(data)?, false)
            .map(stage)
            .map_err(diagnostic)
    }
    pub fn prepare_replace(&mut self, document: &str) -> Result<String, JsValue> {
        self.inner
            .prepare_replace(CompiledDocument::decode(document).map_err(diagnostic)?)
            .map(stage)
            .map_err(diagnostic)
    }
    pub fn commit(&mut self, id: &str) -> Result<String, JsValue> {
        self.inner.commit(token(id)?).map(turn).map_err(diagnostic)
    }
    pub fn abort(&mut self) -> String {
        turn(self.inner.abort())
    }
    pub fn dispatch(&mut self, id: &str, event: &str, payload: &str) -> Result<String, JsValue> {
        self.inner
            .dispatch(
                id.into(),
                event.into(),
                relo_core::decode_value(payload).map_err(diagnostic)?,
            )
            .map(turn)
            .map_err(diagnostic)
    }
    pub fn complete(&mut self, id: &str, completion: &str) -> Result<String, JsValue> {
        let value: Value = decode(completion)?;
        let result = if let Some(error) = value.get("error") {
            Err(serde_json::from_value(error.clone()).map_err(|_| failure("Invalid diagnostic"))?)
        } else {
            Ok(value.get("result").cloned().unwrap_or(json!({})))
        };
        self.inner
            .complete(token(id)?, result)
            .map(turn)
            .map_err(diagnostic)
    }
    pub fn timeout(&mut self, id: &str) -> Result<String, JsValue> {
        self.inner.timeout(token(id)?).map(turn).map_err(diagnostic)
    }
    pub fn attach(&mut self, owner: &str, enabled: bool) -> Result<(), JsValue> {
        self.inner.attach(owner.into(), enabled).map_err(diagnostic)
    }
    pub fn detach(&mut self, owner: &str) {
        self.inner.detach(owner);
    }
    pub fn set_enabled(&mut self, enabled: bool) {
        self.inner.set_enabled(enabled);
    }
    pub fn update_host(&mut self, host: &str) -> Result<String, JsValue> {
        self.inner
            .update_host(record(host)?)
            .map(turn)
            .map_err(diagnostic)
    }
    pub fn shutdown(&mut self) -> String {
        turn(self.inner.close())
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn bridge_tokens_are_lossless_without_rewriting_document_numbers() {
        let result: Value = serde_json::from_str(&stage(
            json!({"token":u64::MAX,"graph":{"props":{"value":42}}}),
        ))
        .unwrap();
        assert_eq!(result["token"], u64::MAX.to_string());
        assert_eq!(result["graph"]["props"]["value"], 42);
        let result: Value = serde_json::from_str(&turn(relo_core::runtime::Turn {
            cancelled: vec![u64::MAX],
            ..Default::default()
        }))
        .unwrap();
        assert_eq!(result["cancelled"][0], u64::MAX.to_string());
    }
}
