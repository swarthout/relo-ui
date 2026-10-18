use relo_presentation::viewport::HeightIndex;
use wasm_bindgen::prelude::*;

fn failure(error: impl std::fmt::Display) -> JsValue {
    super::failure(&error.to_string())
}

#[wasm_bindgen]
#[derive(Default)]
pub struct WasmHeightIndex {
    inner: HeightIndex,
}
#[wasm_bindgen]
impl WasmHeightIndex {
    #[wasm_bindgen(constructor)]
    pub fn new() -> Self {
        Self::default()
    }
    pub fn reset(&mut self, keys: &str, estimate: f64, clear: bool) -> Result<(), JsValue> {
        let keys =
            serde_json::from_value(relo_core::decode_value(keys).map_err(super::diagnostic)?)
                .map_err(failure)?;
        self.inner.reset(keys, estimate, clear).map_err(failure)
    }
    pub fn set_height(&mut self, key: &str, height: f64) -> Result<bool, JsValue> {
        self.inner.set_height(key, height).map_err(failure)
    }
    pub fn total(&self) -> f64 {
        self.inner.total()
    }
    pub fn offset(&self, key: &str) -> Option<f64> {
        self.inner.offset(key)
    }
    pub fn anchor(&self, offset: f64) -> String {
        self.inner.anchor(offset).map_or_else(
            || "null".into(),
            |(key, offset)| serde_json::json!({"id":key,"offset":offset}).to_string(),
        )
    }
    pub fn window(
        &self,
        offset: f64,
        viewport: f64,
        overscan: f64,
        limit: usize,
    ) -> Result<String, JsValue> {
        let window = self
            .inner
            .window(offset, viewport, overscan, limit)
            .map_err(failure)?;
        serde_json::to_string(&window).map_err(failure)
    }
}
