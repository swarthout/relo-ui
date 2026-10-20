//! The native mount journal consumes the immutable evaluator graph directly.
//! No graph JSON round-trip, platform identity diff or copied theme dictionary
//! is needed. Host decoders still validate the candidate before native writes.
use crate::{
    PresentationError, Result,
    tree::{Description, NodeHandle, PreparedTree, RenderBatch, RenderOp, RetainedTree},
};
use relo_core::document::CompiledDocument;
use relo_core::preparation::RenderNode;
use serde::Serialize;
use serde_json::{Map, json};
use std::{collections::HashMap, sync::Arc};

struct Cached {
    input: RenderNode,
    description: Arc<Description>,
    content: u64,
}
struct Pending {
    tree: PreparedTree,
    updates: HashMap<String, Cached>,
    retired: Vec<String>,
    replaced: bool,
    document: Option<Arc<CompiledDocument>>,
}
#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
pub struct MountBatch {
    pub batch: RenderBatch,
    /// Actual immutable graph routes changed since the committed baseline,
    /// including ancestors whose native properties themselves did not change.
    pub changed: Vec<String>,
    pub retired: Vec<String>,
    pub replaced: bool,
}
impl MountBatch {
    /// Physical adapters already have the committed logical graph. Layout styles,
    /// content counters and child-order replay commands stay inside Rust.
    pub fn transport(&self) -> serde_json::Value {
        let operations: Vec<_> = self.batch.operations.iter().filter_map(|operation| match operation {
            RenderOp::Create { node, key, properties, .. } => Some(json!({
                "op":"create", "node":node, "key":key,
                "properties":{"materialized":properties.get("materialized").and_then(serde_json::Value::as_bool).unwrap_or(true)},
            })),
            RenderOp::Update { node, properties, .. } => {
                let value = properties.set.get("materialized").and_then(serde_json::Value::as_bool)
                    .or_else(|| properties.remove.iter().any(|key| key == "materialized").then_some(true));
                value.map(|value| json!({"op":"update", "node":node, "properties":{"set":{"materialized":value}}}))
            },
            RenderOp::Retire { node } => Some(json!({"op":"retire", "node":node})),
            RenderOp::SetChildren { .. } => None,
        }).collect();
        json!({"batch":{"operations":operations},"changed":self.changed,"retired":self.retired,"replaced":self.replaced})
    }
}
pub struct MountSession {
    tree: RetainedTree,
    cache: HashMap<String, Cached>,
    pending: Option<Pending>,
    content: u64,
    document: Option<Arc<CompiledDocument>>,
}
impl MountSession {
    pub fn new(generation: u32) -> Self {
        Self {
            tree: RetainedTree::new(generation),
            cache: HashMap::new(),
            pending: None,
            content: 0,
            document: None,
        }
    }
    pub fn contains(&self, node: NodeHandle) -> bool {
        self.tree.contains(node)
    }
    pub fn prepare_document(
        &mut self,
        root: RenderNode,
        document: Arc<CompiledDocument>,
        replace: bool,
    ) -> Result<u32> {
        let replace = replace
            || self
                .document
                .as_ref()
                .is_some_and(|old| !Arc::ptr_eq(old, &document));
        let token = self.prepare(root, replace)?;
        self.pending.as_mut().unwrap().document = Some(document);
        Ok(token)
    }
    pub fn prepare(&mut self, root: RenderNode, replace: bool) -> Result<u32> {
        self.pending = None;
        let mut updates = HashMap::new();
        fn describe(
            owner: &mut MountSession,
            node: &RenderNode,
            parent: Option<&RenderNode>,
            updates: &mut HashMap<String, Cached>,
            replace: bool,
        ) -> Result<Arc<Description>> {
            let materialized = !(parent
                .is_some_and(|parent| matches!(parent.tag.as_str(), "Row" | "Column" | "View"))
                && node.layout_only);
            let prior = owner.cache.get(&node.id);
            if let Some(prior) = prior
                && !replace
                && Arc::ptr_eq(&prior.input, node)
                && prior.description.properties["materialized"] == materialized
            {
                return Ok(prior.description.clone());
            }
            let content = if let Some(prior) =
                prior.filter(|prior| prior.input.same_presentation_content(node))
            {
                prior.content
            } else {
                owner.content = owner
                    .content
                    .checked_add(1)
                    .ok_or_else(|| PresentationError("Mount content revision exhausted".into()))?;
                owner.content
            };
            let children = node
                .children
                .iter()
                .map(|child| describe(owner, child, Some(node), updates, replace))
                .collect::<Result<Vec<_>>>()?;
            let description = Arc::new(Description {
                key: node.id.clone(),
                kind: node.tag.clone(),
                layout: Default::default(),
                properties: Map::from_iter([
                    ("content".into(), json!(content.to_string())),
                    ("materialized".into(), json!(materialized)),
                ]),
                intrinsic_revision: None,
                intrinsic_metrics: None,
                children: children.into(),
            });
            updates.insert(
                node.id.clone(),
                Cached {
                    input: node.clone(),
                    description: description.clone(),
                    content,
                },
            );
            Ok(description)
        }
        let description = describe(self, &root, None, &mut updates, replace)?;
        let tree = if replace {
            self.tree.prepare_replace(Some(description))?
        } else {
            self.tree.prepare(Some(description))?
        };
        let retired = tree
            .batch()
            .operations
            .iter()
            .filter_map(|operation| match operation {
                RenderOp::Retire { node } => {
                    self.tree.description(*node).map(|old| old.key.clone())
                }
                _ => None,
            })
            .collect();
        let token = tree.token();
        self.pending = Some(Pending {
            tree,
            updates,
            retired,
            replaced: replace,
            document: None,
        });
        Ok(token)
    }
    pub fn commit(&mut self, token: u32) -> Result<MountBatch> {
        if self
            .pending
            .as_ref()
            .is_none_or(|pending| pending.tree.token() != token)
        {
            return Err(PresentationError("Stale mount token".into()));
        }
        let pending = self.pending.take().unwrap();
        let batch = self.tree.commit(pending.tree)?;
        let mut changed: Vec<_> = pending.updates.keys().cloned().collect();
        changed.sort();
        for key in &pending.retired {
            self.cache.remove(key);
        }
        self.cache.extend(pending.updates);
        if let Some(document) = pending.document {
            self.document = Some(document);
        }
        Ok(MountBatch {
            batch,
            changed,
            retired: pending.retired,
            replaced: pending.replaced,
        })
    }
    pub fn abort(&mut self) {
        self.pending = None;
    }
}
