use super::{decode, failure};
use relo_presentation::{
    PresentationError,
    layout::{AvailableSpace, IntrinsicMetrics, LayoutNode, LayoutTree, MeasureRequest},
};
use wasm_bindgen::prelude::*;

fn intrinsic(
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

/// Test/benchmark bridge: a separate build keeps the production SDK unchanged
/// until comparison gates justify adopting the new backend.
#[wasm_bindgen]
pub struct WasmLayoutProbe {
    inner: LayoutTree,
}
#[wasm_bindgen]
impl WasmLayoutProbe {
    #[wasm_bindgen(constructor)]
    pub fn new(description: &str) -> Result<WasmLayoutProbe, JsValue> {
        let root: LayoutNode = decode(description)?;
        Ok(Self {
            inner: LayoutTree::new(&root).map_err(|error| failure(&error.to_string()))?,
        })
    }
    pub fn invalidate_intrinsic(&mut self, key: &str) -> Result<(), JsValue> {
        self.inner
            .invalidate_intrinsic(key)
            .map_err(|error| failure(&error.to_string()))
    }
    pub fn require_full_frames(&mut self) {
        self.inner.require_full_frames();
    }
    pub fn compute_delta(
        &mut self,
        width: f32,
        height: Option<f32>,
        measure: &js_sys::Function,
    ) -> Result<String, JsValue> {
        let delta = self
            .inner
            .compute_delta(
                AvailableSpace::Definite(width),
                height.map_or(AvailableSpace::MaxContent, AvailableSpace::Definite),
                &mut |request| intrinsic(measure, request),
            )
            .map_err(|error| failure(&error.to_string()))?;
        serde_json::to_string(&delta).map_err(|error| failure(&error.to_string()))
    }
    pub fn compute(
        &mut self,
        width: f32,
        height: Option<f32>,
        measure: &js_sys::Function,
    ) -> Result<String, JsValue> {
        let snapshot = self
            .inner
            .compute(
                AvailableSpace::Definite(width),
                height.map_or(AvailableSpace::MaxContent, AvailableSpace::Definite),
                &mut |request| intrinsic(measure, request),
            )
            .map_err(|error| failure(&error.to_string()))?;
        serde_json::to_string(&snapshot).map_err(|error| failure(&error.to_string()))
    }
}
