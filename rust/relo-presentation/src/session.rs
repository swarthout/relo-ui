//! Shared, synchronous bridge state. Wire descriptions may reference committed
//! immutable branches; rejected candidates are never valid reuse baselines.
use crate::{
    PresentationError, Result,
    presentation::Presentation,
    style::LayoutStyle,
    tree::{Description, NodeHandle, PreparedTree, RenderBatch},
};
use serde::Deserialize;
use serde_json::{Map, Value, json};
use std::sync::Arc;

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Reuse {
    reuse: NodeHandle,
}
#[derive(Deserialize)]
#[serde(deny_unknown_fields, rename_all = "camelCase")]
struct Resolved {
    key: String,
    kind: String,
    #[serde(default)]
    layout: LayoutStyle,
    #[serde(default)]
    properties: Map<String, Value>,
    intrinsic_revision: Option<u64>,
    #[serde(default)]
    children: Vec<Input>,
}
#[derive(Deserialize)]
#[serde(untagged)]
enum Input {
    Reuse(Reuse),
    Resolved(Box<Resolved>),
}
impl Input {
    fn resolve(self, engine: &Presentation) -> Result<Arc<Description>> {
        match self {
            Self::Reuse(reuse) => engine
                .tree()
                .description(reuse.reuse)
                .cloned()
                .ok_or_else(|| PresentationError("Retired presentation reference".into())),
            Self::Resolved(value) => Ok(Arc::new(Description {
                key: value.key,
                kind: value.kind,
                layout: value.layout,
                properties: value.properties,
                intrinsic_revision: value.intrinsic_revision,
                children: value
                    .children
                    .into_iter()
                    .map(|child| child.resolve(engine))
                    .collect::<Result<_>>()?,
            })),
        }
    }
}
pub struct PresentationSession {
    pub engine: Presentation,
    pending: Option<PreparedTree>,
}
impl PresentationSession {
    pub fn new(attachment_generation: u32) -> Self {
        Self {
            engine: Presentation::new(attachment_generation),
            pending: None,
        }
    }
    pub fn prepare(&mut self, root: Value, replace: bool) -> Result<Value> {
        self.pending = None;
        let input: Option<Input> =
            serde_json::from_value(root).map_err(|error| PresentationError(error.to_string()))?;
        let root = input.map(|root| root.resolve(&self.engine)).transpose()?;
        let pending = self.engine.prepare(root, replace)?;
        let value = json!({"token":pending.token(),"batch":pending.batch()});
        self.pending = Some(pending);
        Ok(value)
    }
    pub fn commit(&mut self, token: u32) -> Result<RenderBatch> {
        if self
            .pending
            .as_ref()
            .is_none_or(|pending| pending.token() != token)
        {
            return Err(PresentationError("Stale presentation token".into()));
        }
        self.engine.commit(self.pending.take().unwrap())
    }
    pub fn abort(&mut self) {
        self.pending = None;
    }
}
