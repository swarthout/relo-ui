use super::WasmSession;
use relo_presentation::{mount::MountSession, tree::NodeHandle};
use wasm_bindgen::prelude::*;

fn failure(error: impl ToString) -> JsValue {
    super::failure(&error.to_string())
}
#[wasm_bindgen]
pub struct WasmMountTree {
    inner: MountSession,
}
#[wasm_bindgen]
impl WasmMountTree {
    #[wasm_bindgen(constructor)]
    pub fn new(generation: u32) -> Self {
        Self {
            inner: MountSession::new(generation),
        }
    }
    pub fn commit(&mut self, token: u32) -> Result<String, JsValue> {
        serde_json::to_string(&self.inner.commit(token).map_err(failure)?.transport())
            .map_err(failure)
    }
    pub fn abort(&mut self) {
        self.inner.abort();
    }
    pub fn contains(&self, slot: u32, generation: u32) -> bool {
        self.inner.contains(NodeHandle { slot, generation })
    }
}
#[wasm_bindgen]
impl WasmSession {
    pub fn prepare_mount(
        &self,
        tree: &mut WasmMountTree,
        root_id: &str,
        replace: bool,
    ) -> Result<u32, JsValue> {
        let root = self
            .inner
            .core
            .stage
            .node(root_id)
            .cloned()
            .ok_or_else(|| failure("Retired mount root"))?;
        tree.inner
            .prepare_document(root, self.inner.core.document.clone(), replace)
            .map_err(failure)
    }
}
