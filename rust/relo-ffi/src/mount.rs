use crate::{CoreError, RustSession};
use relo_presentation::{mount::MountSession, tree::NodeHandle};
use std::sync::{Arc, Mutex};

fn failure(error: impl ToString) -> CoreError {
    CoreError::Failure {
        code: "rendererError".into(),
        detail: error.to_string(),
        location: None,
    }
}
#[derive(uniffi::Object)]
pub struct RustMountTree {
    inner: Mutex<MountSession>,
}
#[uniffi::export]
impl RustMountTree {
    #[uniffi::constructor]
    pub fn new(generation: u32) -> Arc<Self> {
        Arc::new(Self {
            inner: Mutex::new(MountSession::new(generation)),
        })
    }
    pub fn commit(&self, token: u32) -> Result<String, CoreError> {
        let batch = self.inner.lock().unwrap().commit(token).map_err(failure)?;
        serde_json::to_string(&batch.transport()).map_err(failure)
    }
    pub fn abort(&self) {
        self.inner.lock().unwrap().abort();
    }
    pub fn contains(&self, slot: u32, generation: u32) -> bool {
        self.inner
            .lock()
            .unwrap()
            .contains(NodeHandle { slot, generation })
    }
}
#[uniffi::export]
impl RustSession {
    pub fn prepare_mount(
        &self,
        tree: Arc<RustMountTree>,
        root_id: String,
        replace: bool,
    ) -> Result<u32, CoreError> {
        // Clone one immutable root, then release the runtime lock. Native input
        // decoders and widgets are never invoked by either owner.
        let (root, document) = {
            let runtime = self.inner.lock().unwrap();
            (
                runtime
                    .core
                    .stage
                    .node(&root_id)
                    .cloned()
                    .ok_or_else(|| failure("Retired mount root"))?,
                runtime.core.document.clone(),
            )
        };
        tree.inner
            .lock()
            .unwrap()
            .prepare_document(root, document, replace)
            .map_err(failure)
    }
}
