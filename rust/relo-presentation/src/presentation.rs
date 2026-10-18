//! One attachment owns reconciliation and retained layout. Hosts decode a
//! candidate before committing it, then measure on their UI executor. No host
//! callback is retained or invoked by prepare/commit.
use crate::{
    Result,
    layout::{AvailableSpace, Frame, IntrinsicMetrics, LayoutTree, LayoutWork, MeasureRequest},
    tree::{Description, NodeHandle, PreparedTree, RenderBatch, RenderOp, RetainedTree, revision},
};
use serde::Serialize;
use std::{collections::BTreeMap, sync::Arc};

fn address(node: NodeHandle) -> String {
    format!("{}:{}", node.slot, node.generation)
}

#[derive(Debug, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct PositionedFrame {
    pub node: NodeHandle,
    pub frame: Frame,
}
#[derive(Debug, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct FrameBatch {
    pub attachment_generation: u32,
    #[serde(with = "revision")]
    pub revision: u64,
    pub frames: Vec<PositionedFrame>,
    pub work: LayoutWork,
}

pub struct Presentation {
    tree: RetainedTree,
    layout: LayoutTree,
    addresses: BTreeMap<String, NodeHandle>,
}
impl Presentation {
    pub fn new(attachment_generation: u32) -> Self {
        Self {
            tree: RetainedTree::new(attachment_generation),
            layout: LayoutTree::empty(),
            addresses: BTreeMap::new(),
        }
    }
    pub fn tree(&self) -> &RetainedTree {
        &self.tree
    }
    pub fn prepare(
        &mut self,
        root: Option<Arc<Description>>,
        replace: bool,
    ) -> Result<PreparedTree> {
        if replace {
            self.tree.prepare_replace(root)
        } else {
            self.tree.prepare(root)
        }
    }
    pub fn commit(&mut self, prepared: PreparedTree) -> Result<RenderBatch> {
        let batch = self.tree.commit(prepared)?;
        let mut structure_changed = false;
        for operation in &batch.operations {
            match operation {
                RenderOp::Create { node, layout, .. } => {
                    let key = address(*node);
                    self.layout
                        .insert(key.clone(), self.measurement_key(*node), layout)?;
                    self.addresses.insert(key, *node);
                    structure_changed = true;
                }
                RenderOp::Update {
                    node,
                    layout,
                    impact,
                    ..
                } => {
                    let key = address(*node);
                    if let Some(style) = layout {
                        self.layout.set_style(&key, style)?;
                    }
                    if impact.measurement {
                        self.layout
                            .set_measurement(&key, self.measurement_key(*node))?;
                    }
                }
                RenderOp::SetChildren { parent, children } => {
                    let key = address(*parent);
                    self.layout.set_children(
                        &key,
                        &children
                            .iter()
                            .map(|node| address(*node))
                            .collect::<Vec<_>>(),
                    )?;
                    self.layout
                        .set_measurement(&key, self.measurement_key(*parent))?;
                    structure_changed = true;
                }
                RenderOp::Retire { node } => {
                    let key = address(*node);
                    self.layout.retire(&key)?;
                    self.addresses.remove(&key);
                    structure_changed = true;
                }
            }
        }
        let root = batch.root.map(address);
        self.layout.set_root(root.as_deref(), structure_changed)?;
        Ok(batch)
    }
    fn measurement_key(&self, node: NodeHandle) -> Option<String> {
        self.tree
            .description(node)
            .filter(|description| {
                description.children.is_empty() && description.intrinsic_revision.is_some()
            })
            .map(|description| description.key.clone())
    }
    pub fn invalidate_intrinsic(&mut self, node: NodeHandle) -> Result<()> {
        self.layout.invalidate_intrinsic(&address(node))
    }
    pub fn invalidate_all_intrinsics(&mut self) -> Result<()> {
        self.layout.invalidate_all_intrinsics()
    }
    pub fn require_full_frames(&mut self) {
        self.layout.require_full_frames();
    }
    pub fn compute(
        &mut self,
        width: AvailableSpace,
        height: AvailableSpace,
        measure: &mut impl FnMut(MeasureRequest) -> Result<IntrinsicMetrics>,
    ) -> Result<FrameBatch> {
        let delta = self.layout.compute_delta(width, height, measure)?;
        Ok(FrameBatch {
            attachment_generation: self.tree.attachment_generation(),
            revision: self.tree.revision(),
            frames: delta
                .frames
                .into_iter()
                .map(|(key, frame)| PositionedFrame {
                    node: self.addresses[&key],
                    frame,
                })
                .collect(),
            work: delta.work,
        })
    }
}
