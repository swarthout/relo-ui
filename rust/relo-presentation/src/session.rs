//! Shared, synchronous bridge state. Wire descriptions may reference committed
//! immutable branches; rejected candidates are never valid reuse baselines.
use crate::{
    PresentationError, Result,
    layout::IntrinsicMetrics,
    presentation::Presentation,
    resolve::{StyleInput, StyleResolver},
    style::LayoutStyle,
    tree::{Description, NodeHandle, PreparedTree, RenderBatch, RenderOp},
};
use serde::{Deserialize, Serialize};
use serde_json::{Map, Value, json};
use std::sync::Arc;

// A single-pass wire decoder avoids Serde's untagged-enum buffering of every
// descendant again at every ancestor. Presence is separate from null so a reuse
// reference cannot smuggle resolved fields (including intrinsicRevision: null).
#[derive(Default)]
enum Field<T> {
    #[default]
    Missing,
    Present(T),
}
impl<'de, T: Deserialize<'de>> Deserialize<'de> for Field<T> {
    fn deserialize<D: serde::Deserializer<'de>>(decoder: D) -> std::result::Result<Self, D::Error> {
        T::deserialize(decoder).map(Self::Present)
    }
}
impl<T> Field<T> {
    fn present(&self) -> bool {
        matches!(self, Self::Present(_))
    }
    fn required(self, name: &str) -> std::result::Result<T, String> {
        match self {
            Self::Present(value) => Ok(value),
            Self::Missing => Err(format!("Missing presentation field: {name}")),
        }
    }
    fn or(self, fallback: T) -> T {
        match self {
            Self::Present(value) => value,
            Self::Missing => fallback,
        }
    }
}
#[derive(Deserialize, Default)]
#[serde(default, deny_unknown_fields, rename_all = "camelCase")]
struct WireInput {
    reuse: Field<NodeHandle>,
    key: Field<String>,
    kind: Field<String>,
    layout: Field<LayoutStyle>,
    source: Field<StyleInput>,
    properties: Field<Map<String, Value>>,
    intrinsic_revision: Field<Option<u64>>,
    intrinsic_metrics: Field<Option<IntrinsicMetrics>>,
    children: Field<Vec<Input>>,
}
pub struct Resolved {
    pub key: String,
    pub kind: String,
    pub layout: LayoutStyle,
    pub source: Option<StyleInput>,
    pub properties: Map<String, Value>,
    pub intrinsic_revision: Option<u64>,
    pub intrinsic_metrics: Option<IntrinsicMetrics>,
    pub children: Vec<Input>,
}
#[derive(Deserialize)]
#[serde(try_from = "WireInput")]
pub enum Input {
    Reuse(NodeHandle),
    Resolved(Box<Resolved>),
}
impl TryFrom<WireInput> for Input {
    type Error = String;
    fn try_from(value: WireInput) -> std::result::Result<Self, Self::Error> {
        if let Field::Present(reuse) = value.reuse {
            if value.key.present()
                || value.kind.present()
                || value.layout.present()
                || value.source.present()
                || value.properties.present()
                || value.intrinsic_revision.present()
                || value.intrinsic_metrics.present()
                || value.children.present()
            {
                return Err("A presentation reference cannot also describe a node".into());
            }
            return Ok(Self::Reuse(reuse));
        }
        if value.layout.present() && value.source.present() {
            return Err("A presentation node must choose resolved layout or style source".into());
        }
        Ok(Self::Resolved(Box::new(Resolved {
            key: value.key.required("key")?,
            kind: value.kind.required("kind")?,
            layout: value.layout.or(LayoutStyle::default()),
            source: match value.source {
                Field::Present(input) => Some(input),
                Field::Missing => None,
            },
            properties: value.properties.or(Map::new()),
            intrinsic_revision: value.intrinsic_revision.or(None),
            intrinsic_metrics: value.intrinsic_metrics.or(None),
            children: value.children.or(Vec::new()),
        })))
    }
}
impl Input {
    fn resolve(
        self,
        engine: &Presentation,
        styles: &mut StyleResolver,
    ) -> Result<Arc<Description>> {
        match self {
            Self::Reuse(reuse) => engine
                .tree()
                .description(reuse)
                .cloned()
                .ok_or_else(|| PresentationError("Retired presentation reference".into())),
            Self::Resolved(value) => Ok(Arc::new(Description {
                key: value.key,
                layout: if let Some(input) = value.source {
                    if input.kind != value.kind {
                        return Err(PresentationError(
                            "Style source kind does not match node".into(),
                        ));
                    }
                    styles.resolve(&input)?
                } else {
                    value.layout
                },
                kind: value.kind,
                properties: value.properties,
                intrinsic_revision: value.intrinsic_revision,
                intrinsic_metrics: value.intrinsic_metrics,
                children: value
                    .children
                    .into_iter()
                    .map(|child| child.resolve(engine, styles))
                    .collect::<Result<_>>()?,
            })),
        }
    }
}
pub struct PresentationSession {
    pub engine: Presentation,
    pending: Option<PreparedTree>,
    styles: StyleResolver,
}

/// Layout adapters already supplied styles and children. Only physical address
/// creation/retirement needs to cross back; replay batches remain in Rust.
#[derive(Debug, Serialize)]
pub struct LayoutJournal {
    pub operations: Vec<LayoutMutation>,
}
#[derive(Debug, Serialize)]
#[serde(tag = "op", rename_all = "camelCase")]
pub enum LayoutMutation {
    Create { node: NodeHandle, key: String },
    Retire { node: NodeHandle },
}

impl PresentationSession {
    pub fn new(attachment_generation: u32) -> Self {
        Self {
            engine: Presentation::new(attachment_generation),
            pending: None,
            styles: StyleResolver::default(),
        }
    }
    pub fn prepare(&mut self, root: Value, replace: bool) -> Result<Value> {
        let pending = self.stage(root, replace)?;
        Ok(json!({"token":pending.token(),"batch":pending.batch()}))
    }
    pub fn prepare_token(&mut self, root: Value, replace: bool) -> Result<u32> {
        Ok(self.stage(root, replace)?.token())
    }
    fn stage(&mut self, root: Value, replace: bool) -> Result<&PreparedTree> {
        self.pending = None;
        let input: Option<Input> =
            serde_json::from_value(root).map_err(|error| PresentationError(error.to_string()))?;
        self.prepare_input(input, replace)?;
        Ok(self.pending.as_ref().unwrap())
    }
    /// Native records and browser JSON share the same validation and style cache.
    pub fn prepare_input(&mut self, input: Option<Input>, replace: bool) -> Result<u32> {
        self.pending = None;
        let root = input
            .map(|root| root.resolve(&self.engine, &mut self.styles))
            .transpose()?;
        let pending = self.engine.prepare(root, replace)?;
        let token = pending.token();
        self.pending = Some(pending);
        Ok(token)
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
    pub fn commit_layout(&mut self, token: u32) -> Result<LayoutJournal> {
        let batch = self.commit(token)?;
        Ok(LayoutJournal {
            operations: batch
                .operations
                .into_iter()
                .filter_map(|operation| match operation {
                    RenderOp::Create { node, key, .. } => {
                        Some(LayoutMutation::Create { node, key })
                    }
                    RenderOp::Retire { node } => Some(LayoutMutation::Retire { node }),
                    RenderOp::Update { .. } | RenderOp::SetChildren { .. } => None,
                })
                .collect(),
        })
    }
    pub fn abort(&mut self) {
        self.pending = None;
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn wire_nodes_and_references_are_disjoint_and_strict() {
        assert!(serde_json::from_value::<Input>(json!({"key":"a","kind":"Text"})).is_ok());
        let reference = json!({"reuse":{"slot":1,"generation":1}});
        assert!(serde_json::from_value::<Input>(reference.clone()).is_ok());
        for (name, value) in [
            ("key", json!("a")),
            ("kind", json!("Text")),
            ("layout", json!({})),
            ("source", json!({})),
            ("properties", json!({})),
            ("intrinsicRevision", Value::Null),
            ("children", json!([])),
            ("unknown", Value::Null),
        ] {
            let mut mixed = reference.clone();
            mixed[name] = value;
            assert!(serde_json::from_value::<Input>(mixed).is_err(), "{name}");
        }
        for invalid in [
            json!({"key":"a"}),
            json!({"key":null,"kind":"Text"}),
            json!({"reuse":null}),
        ] {
            assert!(serde_json::from_value::<Input>(invalid).is_err());
        }
    }
}
