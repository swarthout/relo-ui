use super::{decode, failure};
use relo_presentation::{
    PresentationError,
    layout::{AvailableSpace, IntrinsicMetrics, MeasureRequest},
    session::PresentationSession,
};
use wasm_bindgen::prelude::*;

#[wasm_bindgen]
pub fn presentation_style(input: &str) -> Result<String, JsValue> {
    let style = relo_presentation::resolve::resolve(&decode(input)?)
        .map_err(|error| failure(&error.to_string()))?;
    serde_json::to_string(&style).map_err(|error| failure(&error.to_string()))
}

pub(crate) fn intrinsic(
    measure: &js_sys::Function,
    request: MeasureRequest,
) -> Result<IntrinsicMetrics, PresentationError> {
    let request =
        serde_json::to_string(&request).map_err(|error| PresentationError(error.to_string()))?;
    let result = measure
        .call1(&JsValue::NULL, &JsValue::from_str(&request))
        .map_err(|_| PresentationError("Host measurement failed".into()))?;
    let text = result
        .as_string()
        .ok_or_else(|| PresentationError("Measurer must return a metrics record".into()))?;
    let value = relo_core::decode_value(&text).map_err(|error| PresentationError(error.message))?;
    serde_json::from_value(value).map_err(|error| PresentationError(error.to_string()))
}
#[wasm_bindgen]
pub struct WasmPresentation {
    inner: PresentationSession,
}
#[wasm_bindgen]
impl WasmPresentation {
    #[wasm_bindgen(constructor)]
    pub fn new(attachment_generation: u32) -> Self {
        Self {
            inner: PresentationSession::new(attachment_generation),
        }
    }
    pub fn prepare(&mut self, description: &str, replace: bool) -> Result<String, JsValue> {
        self.inner.abort();
        self.inner
            .prepare(
                serde_json::from_value(
                    relo_core::decode_engine_value(description).map_err(super::diagnostic)?,
                )
                .map_err(|error| failure(&error.to_string()))?,
                replace,
            )
            .map(|value| value.to_string())
            .map_err(|error| failure(&error.to_string()))
    }
    pub fn commit(&mut self, token: u32) -> Result<String, JsValue> {
        let batch = self
            .inner
            .commit(token)
            .map_err(|error| failure(&error.to_string()))?;
        serde_json::to_string(&batch).map_err(|error| failure(&error.to_string()))
    }
    pub fn abort(&mut self) {
        self.inner.abort();
    }
    pub fn invalidate_all_intrinsics(&mut self) -> Result<(), JsValue> {
        self.inner
            .engine
            .invalidate_all_intrinsics()
            .map_err(|error| failure(&error.to_string()))
    }
    pub fn require_full_frames(&mut self) {
        self.inner.engine.require_full_frames();
    }
    pub fn set_layout_overrides(&mut self, overrides: &str) -> Result<(), JsValue> {
        self.inner
            .engine
            .set_overrides(decode(overrides)?)
            .map_err(|error| failure(&error.to_string()))
    }
    pub fn compute_targets(
        &mut self,
        width: f32,
        height: Option<f32>,
        measure: &js_sys::Function,
    ) -> Result<String, JsValue> {
        let frames = self
            .inner
            .engine
            .compute_targets(
                AvailableSpace::Definite(width),
                height.map_or(AvailableSpace::MaxContent, AvailableSpace::Definite),
                &mut |request| intrinsic(measure, request),
            )
            .map_err(|error| failure(&error.to_string()))?;
        serde_json::to_string(&frames).map_err(|error| failure(&error.to_string()))
    }
    pub fn compute(
        &mut self,
        width: f32,
        height: Option<f32>,
        measure: &js_sys::Function,
    ) -> Result<String, JsValue> {
        let frames = self
            .inner
            .engine
            .compute(
                AvailableSpace::Definite(width),
                height.map_or(AvailableSpace::MaxContent, AvailableSpace::Definite),
                &mut |request| intrinsic(measure, request),
            )
            .map_err(|error| failure(&error.to_string()))?;
        serde_json::to_string(&frames).map_err(|error| failure(&error.to_string()))
    }
}
