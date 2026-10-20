//! One attachment owns reconciliation and retained layout. Hosts decode a
//! candidate before committing it, then measure on their UI executor. No host
//! callback is retained or invoked by prepare/commit.
use crate::{
    PresentationError, Result,
    layout::{
        AvailableSpace, Frame, IntrinsicMetrics, LayoutDelta, LayoutTree, LayoutWork,
        MeasureRequest,
    },
    measurement::Measurements,
    style::{LayoutStyle, Length},
    tree::{Description, NodeHandle, PreparedTree, RenderBatch, RenderOp, RetainedTree, revision},
};
use serde::{Deserialize, Serialize};
use std::{collections::BTreeMap, sync::Arc};

fn address(node: NodeHandle) -> String {
    format!("{}:{}", node.slot, node.generation)
}

#[derive(Debug, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct PositionedFrame {
    pub node: NodeHandle,
    pub frame: Frame,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub native: Option<NativeFrame>,
}

/// Geometry relative to the nearest materialized logical ancestor. Absolute
/// origins let adapters round physical edges once, independently of flattening.
#[derive(Debug, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct NativeFrame {
    pub frame: Frame,
    pub parent: Option<NodeHandle>,
    pub absolute_x: f32,
    pub absolute_y: f32,
    pub parent_absolute_x: f32,
    pub parent_absolute_y: f32,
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

/// Presented allocation is independent of immutable authored target styles.
/// Only layout-selected channels enter this record; paint stays platform-owned.
#[derive(Debug, Clone, Default, PartialEq, Deserialize)]
#[serde(default, deny_unknown_fields, rename_all = "camelCase")]
pub struct StyleOverride {
    pub width: Option<f32>,
    pub height: Option<f32>,
    pub padding: Option<[f32; 4]>,
    pub gap_x: Option<f32>,
    pub gap_y: Option<f32>,
    pub shown: Option<bool>,
}
impl StyleOverride {
    fn apply(&self, target: &LayoutStyle) -> LayoutStyle {
        let mut style = target.clone();
        if let Some(width) = self.width {
            style.width = Length::Fixed(width);
            style.min_width = Length::Fixed(0.0);
            style.max_width = Length::Auto;
        }
        if let Some(height) = self.height {
            style.height = Length::Fixed(height);
            style.min_height = Length::Fixed(0.0);
            style.max_height = Length::Auto;
        }
        if let Some(padding) = self.padding {
            style.padding = padding;
        }
        if let Some(gap) = self.gap_x {
            style.gap_x = gap;
        }
        if let Some(gap) = self.gap_y {
            style.gap_y = gap;
        }
        if let Some(shown) = self.shown {
            style.hidden = !shown;
        }
        style
    }
}
#[derive(Debug, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct PresentedOverride {
    pub node: NodeHandle,
    pub values: StyleOverride,
}

pub struct Presentation {
    measurements: Measurements,
    tree: RetainedTree,
    layout: LayoutTree,
    targets: LayoutTree,
    overrides: BTreeMap<NodeHandle, StyleOverride>,
    addresses: BTreeMap<String, NodeHandle>,
}
impl Presentation {
    pub fn new(attachment_generation: u32) -> Self {
        Self {
            measurements: Measurements::default(),
            tree: RetainedTree::new(attachment_generation),
            layout: LayoutTree::empty(),
            targets: LayoutTree::empty(),
            overrides: BTreeMap::new(),
            addresses: BTreeMap::new(),
        }
    }
    pub fn tree(&self) -> &RetainedTree {
        &self.tree
    }
    pub fn target_size(&self, node: NodeHandle) -> Option<(f32, f32)> {
        self.tree.description(node)?;
        self.targets
            .frame(&address(node))
            .map(|frame| (frame.width, frame.height))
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
                    self.targets
                        .insert(key.clone(), self.measurement_key(*node), layout)?;
                    self.addresses.insert(key, *node);
                    structure_changed = true;
                }
                RenderOp::Update {
                    node,
                    layout,
                    impact,
                    properties,
                    ..
                } => {
                    if properties.set.contains_key("materialized")
                        || properties.remove.iter().any(|key| key == "materialized")
                    {
                        self.layout.require_full_frames();
                    }
                    let key = address(*node);
                    if let Some(style) = layout {
                        let presented = self
                            .overrides
                            .get(node)
                            .map_or_else(|| style.clone(), |values| values.apply(style));
                        self.layout.set_presented_style(
                            &key,
                            &presented,
                            self.overrides
                                .get(node)
                                .is_some_and(|values| values.width.is_some()),
                            self.overrides
                                .get(node)
                                .is_some_and(|values| values.height.is_some()),
                            self.targets.frame(&key),
                        )?;
                        self.targets.set_style(&key, style)?;
                    }
                    if impact.measurement {
                        self.measurements.invalidate(*node);
                        self.layout
                            .set_measurement(&key, self.measurement_key(*node))?;
                        self.targets
                            .set_measurement(&key, self.measurement_key(*node))?;
                    }
                }
                RenderOp::SetChildren { parent, children } => {
                    self.measurements.invalidate(*parent);
                    let key = address(*parent);
                    self.layout.set_children(
                        &key,
                        &children
                            .iter()
                            .map(|node| address(*node))
                            .collect::<Vec<_>>(),
                    )?;
                    self.targets.set_children(
                        &key,
                        &children
                            .iter()
                            .map(|node| address(*node))
                            .collect::<Vec<_>>(),
                    )?;
                    self.layout
                        .set_measurement(&key, self.measurement_key(*parent))?;
                    self.targets
                        .set_measurement(&key, self.measurement_key(*parent))?;
                    structure_changed = true;
                }
                RenderOp::Retire { node } => {
                    self.measurements.invalidate(*node);
                    let key = address(*node);
                    self.layout.retire(&key)?;
                    self.targets.retire(&key)?;
                    self.overrides.remove(node);
                    self.addresses.remove(&key);
                    structure_changed = true;
                }
            }
        }
        let root = batch.root.map(address);
        self.layout.set_root(root.as_deref(), structure_changed)?;
        self.targets.set_root(root.as_deref(), structure_changed)?;
        Ok(batch)
    }
    fn measurement_key(&self, node: NodeHandle) -> Option<String> {
        self.tree
            .description(node)
            .filter(|description| {
                description.children.is_empty() && description.intrinsic_revision.is_some()
            })
            .map(|_| address(node))
    }
    pub fn invalidate_intrinsic(&mut self, node: NodeHandle) -> Result<()> {
        self.measurements.invalidate(node);
        self.layout.invalidate_intrinsic(&address(node))?;
        self.targets.invalidate_intrinsic(&address(node))
    }
    pub fn invalidate_all_intrinsics(&mut self) -> Result<()> {
        self.measurements.clear();
        self.layout.invalidate_all_intrinsics()?;
        self.targets.invalidate_all_intrinsics()
    }
    pub fn require_full_frames(&mut self) {
        self.layout.require_full_frames();
    }
    /// Replace the active allocation set. Dropped channels restore authored
    /// styles. Validate the whole request before changing any retained cache.
    pub fn set_overrides(&mut self, updates: Vec<PresentedOverride>) -> Result<()> {
        let mut next = BTreeMap::new();
        for update in updates {
            let description = self
                .tree
                .description(update.node)
                .ok_or_else(|| PresentationError("Retired layout override".into()))?;
            update.values.apply(&description.layout).lower()?;
            if next.insert(update.node, update.values).is_some() {
                return Err(PresentationError("Duplicate layout override".into()));
            }
        }
        for node in self
            .overrides
            .keys()
            .chain(next.keys())
            .copied()
            .collect::<std::collections::BTreeSet<_>>()
        {
            let target = &self.tree.description(node).unwrap().layout;
            let style = next
                .get(&node)
                .map_or_else(|| target.clone(), |values| values.apply(target));
            self.layout.set_presented_style(
                &address(node),
                &style,
                next.get(&node).is_some_and(|values| values.width.is_some()),
                next.get(&node)
                    .is_some_and(|values| values.height.is_some()),
                self.targets.frame(&address(node)),
            )?;
        }
        self.overrides = next;
        Ok(())
    }
    pub fn compute_targets(
        &mut self,
        width: AvailableSpace,
        height: AvailableSpace,
        measure: &mut dyn FnMut(MeasureRequest) -> Result<IntrinsicMetrics>,
    ) -> Result<FrameBatch> {
        let tree = &self.tree;
        let addresses = &self.addresses;
        let store = &mut self.measurements;
        let mut native_calls = 0;
        let result = self.targets.compute_delta(width, height, &mut |request| {
            let node = addresses
                .get(&request.node)
                .copied()
                .ok_or_else(|| PresentationError("Retired measurement target".into()))?;
            if let Some(metrics) = tree
                .description(node)
                .and_then(|value| value.intrinsic_metrics)
            {
                return Ok(metrics.constrained(&request));
            }
            store.measure(node, request, &mut |request| {
                native_calls += 1;
                measure(request)
            })
        });
        let mut delta = self.finish_measurement(result)?;
        delta.work.measurement_cache_hits = delta.work.measurements.saturating_sub(native_calls);
        delta.work.measurements = native_calls;
        Ok(self.frame_batch(delta, false))
    }
    pub fn compute(
        &mut self,
        width: AvailableSpace,
        height: AvailableSpace,
        measure: &mut dyn FnMut(MeasureRequest) -> Result<IntrinsicMetrics>,
    ) -> Result<FrameBatch> {
        if self.overrides.is_empty()
            && let Some(delta) = self.layout.adopt_targets(&self.targets, width, height)
        {
            return Ok(self.frame_batch(delta, true));
        }
        let tree = &self.tree;
        let addresses = &self.addresses;
        let store = &mut self.measurements;
        let mut native_calls = 0;
        let result = self.layout.compute_delta(width, height, &mut |request| {
            let node = addresses
                .get(&request.node)
                .copied()
                .ok_or_else(|| PresentationError("Retired measurement target".into()))?;
            if let Some(metrics) = tree
                .description(node)
                .and_then(|value| value.intrinsic_metrics)
            {
                return Ok(metrics.constrained(&request));
            }
            store.measure(node, request, &mut |request| {
                native_calls += 1;
                measure(request)
            })
        });
        let mut delta = self.finish_measurement(result)?;
        delta.work.measurement_cache_hits = delta.work.measurements.saturating_sub(native_calls);
        delta.work.measurements = native_calls;
        Ok(self.frame_batch(delta, true))
    }
    fn finish_measurement(&mut self, result: Result<LayoutDelta>) -> Result<LayoutDelta> {
        if result.is_err() {
            // A failed native probe must not leave partial results as a retry baseline.
            self.measurements.clear();
            self.layout.invalidate_all_intrinsics()?;
            self.targets.invalidate_all_intrinsics()?;
        }
        result
    }
    fn materialized(&self, node: NodeHandle) -> bool {
        self.tree.description(node).is_none_or(|description| {
            description
                .properties
                .get("materialized")
                .and_then(serde_json::Value::as_bool)
                != Some(false)
        })
    }
    fn native_frame(&self, node: NodeHandle, frame: Frame) -> NativeFrame {
        let mut absolute_x = frame.x;
        let mut absolute_y = frame.y;
        let mut relative_x = frame.x;
        let mut relative_y = frame.y;
        let mut physical_parent = None;
        let mut parent = self.tree.parent(node);
        while let Some(at) = parent {
            let ancestor = self
                .layout
                .frame(&address(at))
                .expect("Committed layout ancestor");
            if physical_parent.is_none() {
                if self.materialized(at) {
                    physical_parent = Some(at);
                } else {
                    relative_x += ancestor.x;
                    relative_y += ancestor.y;
                }
            }
            absolute_x += ancestor.x;
            absolute_y += ancestor.y;
            parent = self.tree.parent(at);
        }
        NativeFrame {
            frame: Frame {
                x: relative_x,
                y: relative_y,
                ..frame
            },
            parent: physical_parent,
            absolute_x,
            absolute_y,
            parent_absolute_x: absolute_x - relative_x,
            parent_absolute_y: absolute_y - relative_y,
        }
    }
    fn frame_batch(&self, delta: LayoutDelta, include_native: bool) -> FrameBatch {
        let mut affected: std::collections::BTreeSet<_> =
            delta.frames.keys().map(|key| self.addresses[key]).collect();
        if include_native {
            let mut flattened: Vec<_> = affected
                .iter()
                .copied()
                .filter(|node| !self.materialized(*node))
                .collect();
            while let Some(parent) = flattened.pop() {
                for child in self.tree.children(parent) {
                    affected.insert(*child);
                    if !self.materialized(*child) {
                        flattened.push(*child);
                    }
                }
            }
        }
        FrameBatch {
            attachment_generation: self.tree.attachment_generation(),
            revision: self.tree.revision(),
            frames: affected
                .into_iter()
                .map(|node| {
                    let frame = if include_native {
                        self.layout.frame(&address(node))
                    } else {
                        self.targets.frame(&address(node))
                    }
                    .expect("Committed layout frame");
                    PositionedFrame {
                        node,
                        frame,
                        native: (include_native && self.materialized(node))
                            .then(|| self.native_frame(node, frame)),
                    }
                })
                .collect(),
            work: delta.work,
        }
    }
}
