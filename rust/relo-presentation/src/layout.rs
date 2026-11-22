//! Retained layout with synchronous host measurement. No platform object or
//! callback is retained, and callers must invoke this on their UI executor.
use crate::{PresentationError, Result, style::LayoutStyle};
use serde::{Deserialize, Serialize};
use std::collections::BTreeMap;
use taffy::{TaffyTree, prelude as t, util::ResolveOrZero};

#[derive(Debug, Clone, Copy, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum AvailableSpace {
    Definite(f32),
    MinContent,
    MaxContent,
}
impl AvailableSpace {
    fn lower(self) -> Result<t::AvailableSpace> {
        Ok(match self {
            Self::Definite(n) if n.is_finite() && n >= 0.0 => t::AvailableSpace::Definite(n),
            Self::Definite(_) => return Err(PresentationError("Invalid available space".into())),
            Self::MinContent => t::AvailableSpace::MinContent,
            Self::MaxContent => t::AvailableSpace::MaxContent,
        })
    }
}
impl From<t::AvailableSpace> for AvailableSpace {
    fn from(value: t::AvailableSpace) -> Self {
        match value {
            t::AvailableSpace::Definite(n) => Self::Definite(n.max(0.0)),
            t::AvailableSpace::MinContent => Self::MinContent,
            t::AvailableSpace::MaxContent => Self::MaxContent,
        }
    }
}
#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(deny_unknown_fields, rename_all = "camelCase")]
pub struct LayoutNode {
    pub key: String,
    #[serde(default)]
    pub style: LayoutStyle,
    #[serde(default)]
    pub measurable: bool,
    #[serde(default)]
    pub children: Vec<LayoutNode>,
}
#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct MeasureRequest {
    pub node: String,
    pub known_width: Option<f32>,
    pub known_height: Option<f32>,
    pub available_width: AvailableSpace,
    pub available_height: AvailableSpace,
}
#[derive(Debug, Clone, Copy, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct IntrinsicMetrics {
    pub width: f32,
    pub height: f32,
    pub first_baseline: Option<f32>,
}
#[derive(Debug, Clone, Copy, Default, PartialEq, Serialize, Deserialize)]
pub struct Frame {
    pub x: f32,
    pub y: f32,
    pub width: f32,
    pub height: f32,
}
#[derive(Debug, Clone, Copy, Default, Serialize)]
pub struct LayoutWork {
    pub measurements: usize,
    pub measurement_cache_hits: usize,
    pub frames_visited: usize,
    pub frames_changed: usize,
}
#[derive(Debug, Clone, Serialize)]
pub struct LayoutSnapshot {
    pub frames: BTreeMap<String, Frame>,
    pub work: LayoutWork,
}
/// Only rectangles that differ from the last successful layout. An unchanged
/// request performs no measurement, frame traversal, or snapshot allocation.
#[derive(Debug, Clone, Serialize)]
pub struct LayoutDelta {
    pub frames: BTreeMap<String, Frame>,
    pub work: LayoutWork,
}
pub struct LayoutTree {
    tree: TaffyTree<LeafContext>,
    root: Option<t::NodeId>,
    nodes: BTreeMap<String, t::NodeId>,
    /// Temporary flow-allocation boxes. The logical node remains the content
    /// box, retaining its native insets and children while allocation collapses.
    allocations: BTreeMap<String, t::NodeId>,
    frames: BTreeMap<String, Frame>,
    dirty: bool,
    constraints: Option<(AvailableSpace, AvailableSpace)>,
}
// SAFETY: Taffy 0.15's CompactLength packs numeric bits into a raw pointer and
// therefore is not automatically Send. This wrapper exclusively constructs
// styles through LayoutStyle::lower: numeric lengths/percentages and owned grid
// strings, never calc pointers. Its only node context is an owned String/bool.
// No Taffy values, callbacks or platform objects can enter through the public
// API. Moving exclusive ownership is safe; sharing concurrent access is not
// provided. Revisit this invariant before adding pointer-valued style support.
unsafe impl Send for LayoutTree {}
#[derive(Clone)]
struct LeafContext {
    key: String,
    needs_baseline: bool,
}

fn refresh_baseline_requirements(
    tree: &mut TaffyTree<LeafContext>,
    node: t::NodeId,
    inherited: bool,
    parent_align: t::AlignItems,
) -> Result<()> {
    let style = tree.style(node)?;
    let needs_baseline =
        inherited || style.align_self.unwrap_or(parent_align) == t::AlignItems::BASELINE;
    let align = style.align_items;
    let changed = tree.get_node_context_mut(node).is_some_and(|context| {
        let changed = context.needs_baseline != needs_baseline;
        context.needs_baseline = needs_baseline;
        changed
    });
    if changed {
        tree.mark_dirty(node)?;
    }
    for child in tree.children(node)? {
        refresh_baseline_requirements(tree, child, needs_baseline, align)?;
    }
    Ok(())
}

fn intrinsic_metrics(
    context: &LeafContext,
    known: t::Size<Option<f32>>,
    available: t::Size<t::AvailableSpace>,
    measure: &mut dyn FnMut(MeasureRequest) -> Result<IntrinsicMetrics>,
    work: &mut LayoutWork,
) -> Result<IntrinsicMetrics> {
    work.measurements += 1;
    // A collapsing allocation may leave less room than its insets.
    let metrics = measure(MeasureRequest {
        node: context.key.clone(),
        known_width: known.width.map(|width| width.max(0.0)),
        known_height: known.height.map(|height| height.max(0.0)),
        available_width: available.width.into(),
        available_height: available.height.into(),
    })?;
    metrics.validate()?;
    Ok(metrics)
}
impl IntrinsicMetrics {
    /// Natural metrics for an unwrapped leaf: constrain its width without
    /// inventing wrapping or changing its native line height/baseline.
    pub(crate) fn constrained(mut self, request: &MeasureRequest) -> Self {
        self.width = request
            .known_width
            .unwrap_or(match request.available_width {
                AvailableSpace::Definite(limit) => self.width.min(limit),
                AvailableSpace::MinContent | AvailableSpace::MaxContent => self.width,
            });
        self
    }
    pub(crate) fn validate(self) -> Result<()> {
        // A clipped text box may have a baseline beyond its allocated height.
        if [self.width, self.height]
            .iter()
            .any(|n| !n.is_finite() || *n < 0.0)
            || self
                .first_baseline
                .is_some_and(|n| !n.is_finite() || n < 0.0)
        {
            return Err(PresentationError("Invalid intrinsic measurement".into()));
        }
        Ok(())
    }
}

impl LayoutTree {
    pub fn new(root: &LayoutNode) -> Result<Self> {
        let mut tree = TaffyTree::new();
        // Round absolute edges at the platform scale when applying frames.
        tree.disable_rounding();
        let mut nodes = BTreeMap::new();
        fn insert(
            tree: &mut TaffyTree<LeafContext>,
            nodes: &mut BTreeMap<String, t::NodeId>,
            node: &LayoutNode,
            depth: usize,
        ) -> Result<t::NodeId> {
            if depth > 128
                || nodes.len() >= 10_000
                || node.key.is_empty()
                || nodes.contains_key(&node.key)
                || node.measurable && !node.children.is_empty()
            {
                return Err(PresentationError(
                    "Invalid layout tree or node limit".into(),
                ));
            }
            let id = tree.new_leaf(node.style.lower()?)?;
            nodes.insert(node.key.clone(), id);
            if node.measurable {
                tree.set_node_context(
                    id,
                    Some(LeafContext {
                        key: node.key.clone(),
                        needs_baseline: false,
                    }),
                )?;
            }
            let children = node
                .children
                .iter()
                .map(|child| insert(tree, nodes, child, depth + 1))
                .collect::<Result<Vec<_>>>()?;
            tree.set_children(id, &children)?;
            Ok(id)
        }
        let root = insert(&mut tree, &mut nodes, root, 0)?;
        refresh_baseline_requirements(&mut tree, root, false, t::AlignItems::STRETCH)?;
        Ok(Self {
            tree,
            root: Some(root),
            nodes,
            allocations: BTreeMap::new(),
            frames: BTreeMap::new(),
            dirty: true,
            constraints: None,
        })
    }
    fn node(&self, key: &str) -> Result<t::NodeId> {
        self.nodes
            .get(key)
            .copied()
            .ok_or_else(|| PresentationError(format!("Unknown layout node: {key}")))
    }
    fn allocation(&self, key: &str) -> Result<t::NodeId> {
        self.allocations
            .get(key)
            .copied()
            .map_or_else(|| self.node(key), Ok)
    }
    pub(crate) fn frame(&self, key: &str) -> Option<Frame> {
        self.frames.get(key).copied()
    }
    /// Layout animation changes the space a box occupies, independently of
    /// CSS's minimum padding/border size. A single in-flow content box retains
    /// native insets and baselines; adapters clip to the allocation rectangle.
    pub(crate) fn set_presented_style(
        &mut self,
        key: &str,
        presented: &LayoutStyle,
        animate_width: bool,
        animate_height: bool,
        target_frame: Option<Frame>,
    ) -> Result<()> {
        let content = self.node(key)?;
        if !animate_width && !animate_height {
            if let Some(allocation) = self.allocations.remove(key) {
                let parent = self.tree.parent(allocation);
                self.tree.set_children(allocation, &[])?;
                if let Some(parent) = parent {
                    let index = self
                        .tree
                        .children(parent)?
                        .iter()
                        .position(|id| *id == allocation)
                        .unwrap();
                    self.tree.replace_child_at_index(parent, index, content)?;
                }
                if self.root == Some(allocation) {
                    self.root = Some(content);
                }
                self.tree.remove(allocation)?;
                self.dirty = true;
            }
            return self.set_style(key, presented);
        }
        let style = presented.lower()?;
        let mut allocation_style = t::Style {
            position: t::Position::Relative,
            flex_direction: t::FlexDirection::Column,
            display: if presented.hidden {
                t::Display::None
            } else {
                t::Display::Flex
            },
            size: style.size,
            min_size: style.min_size,
            max_size: style.max_size,
            aspect_ratio: style.aspect_ratio,
            flex_basis: style.flex_basis,
            flex_grow: style.flex_grow,
            flex_shrink: style.flex_shrink,
            align_self: style.align_self,
            grid_column: style.grid_column,
            grid_row: style.grid_row,
            margin: style.margin,
            ..Default::default()
        };
        if animate_height
            && !animate_width
            && presented.width == super::style::Length::Auto
            && let Some(frame) = target_frame
                .filter(|frame| frame.width > 0.0)
                .or_else(|| self.frames.get(key).copied())
        {
            allocation_style.size.width = t::length(frame.width);
        }
        let allocation = if let Some(id) = self.allocations.get(key) {
            *id
        } else {
            let parent = self.tree.parent(content);
            let index = parent
                .map(|parent| {
                    self.tree
                        .children(parent)
                        .map(|children| children.iter().position(|id| *id == content).unwrap())
                })
                .transpose()?;
            let allocation = self.tree.new_leaf(allocation_style.clone())?;
            if let Some(parent) = parent {
                self.tree
                    .replace_child_at_index(parent, index.unwrap(), allocation)?;
            }
            self.tree.set_children(allocation, &[content])?;
            if self.root == Some(content) {
                self.root = Some(allocation);
            }
            self.allocations.insert(key.into(), allocation);
            allocation
        };
        let mut inner = presented.clone();
        // Width follows the animated allocation for continuous text reflow.
        // The inner box follows allocation constraints, retaining its own
        // padding/border minimum. The outer box can continue below that minimum.
        inner.width = super::style::Length::Percent(1.0);
        inner.min_width = super::style::Length::Fixed(0.0);
        inner.max_width = super::style::Length::Auto;
        let mut inner = inner.lower()?;
        inner.flex_shrink = 0.0;
        if self.tree.style(content)? != &inner || self.tree.style(allocation)? != &allocation_style
        {
            self.tree.set_style(content, inner)?;
            self.tree.set_style(allocation, allocation_style)?;
            self.dirty = true;
        }
        Ok(())
    }
    pub fn set_style(&mut self, key: &str, style: &LayoutStyle) -> Result<()> {
        let id = self.node(key)?;
        let style = style.lower()?;
        if self.tree.style(id)? != &style {
            let previous = self.tree.style(id)?;
            let baseline_changed = previous.align_items != style.align_items
                || previous.align_self != style.align_self;
            self.tree.set_style(id, style)?;
            if baseline_changed {
                refresh_baseline_requirements(
                    &mut self.tree,
                    self.root.expect("Populated layout tree"),
                    false,
                    t::AlignItems::STRETCH,
                )?;
            }
            self.dirty = true;
        }
        Ok(())
    }
    pub(crate) fn empty() -> Self {
        let mut tree = TaffyTree::new();
        tree.disable_rounding();
        Self {
            tree,
            root: None,
            nodes: BTreeMap::new(),
            allocations: BTreeMap::new(),
            frames: BTreeMap::new(),
            dirty: true,
            constraints: None,
        }
    }
    // Only the presentation owner calls these methods, with a validated batch.
    // Layout addresses include handle generation, so replacing the same logical
    // key cannot accidentally reuse a retired widget's metrics or frame.
    pub(crate) fn insert(
        &mut self,
        address: String,
        measurement_key: Option<String>,
        style: &LayoutStyle,
    ) -> Result<()> {
        if self.nodes.contains_key(&address) {
            return Err(PresentationError("Duplicate layout address".into()));
        }
        let id = self.tree.new_leaf(style.lower()?)?;
        if let Some(key) = measurement_key {
            self.tree.set_node_context(
                id,
                Some(LeafContext {
                    key,
                    needs_baseline: false,
                }),
            )?;
        }
        self.nodes.insert(address, id);
        self.dirty = true;
        Ok(())
    }
    pub(crate) fn set_children(&mut self, key: &str, children: &[String]) -> Result<()> {
        let parent = self.node(key)?;
        let children = children
            .iter()
            .map(|key| self.allocation(key))
            .collect::<Result<Vec<_>>>()?;
        self.tree.set_children(parent, &children)?;
        self.dirty = true;
        Ok(())
    }
    pub(crate) fn set_measurement(
        &mut self,
        key: &str,
        measurement_key: Option<String>,
    ) -> Result<()> {
        let id = self.node(key)?;
        let needs_baseline = self
            .tree
            .get_node_context(id)
            .is_some_and(|context| context.needs_baseline);
        self.tree.set_node_context(
            id,
            measurement_key.map(|key| LeafContext {
                key,
                needs_baseline,
            }),
        )?;
        self.dirty = true;
        Ok(())
    }
    pub(crate) fn retire(&mut self, key: &str) -> Result<()> {
        let id = self.node(key)?;
        self.tree.remove(id)?;
        if let Some(allocation) = self.allocations.remove(key) {
            self.tree.remove(allocation)?;
        }
        self.nodes.remove(key);
        self.frames.remove(key);
        self.dirty = true;
        Ok(())
    }
    pub(crate) fn set_root(&mut self, key: Option<&str>, refresh_baselines: bool) -> Result<()> {
        let root = key.map(|key| self.allocation(key)).transpose()?;
        if self.root != root {
            self.root = root;
            self.dirty = true;
        }
        if refresh_baselines && let Some(root) = root {
            refresh_baseline_requirements(&mut self.tree, root, false, t::AlignItems::STRETCH)?;
        }
        Ok(())
    }
    pub fn invalidate_intrinsic(&mut self, key: &str) -> Result<()> {
        self.tree.mark_dirty(self.node(key)?)?;
        self.dirty = true;
        Ok(())
    }
    pub fn invalidate_all_intrinsics(&mut self) -> Result<()> {
        self.dirty = true;
        for id in self.nodes.values() {
            self.tree.mark_dirty(*id)?;
        }
        Ok(())
    }
    /// Recreated views or a failed application need every rectangle again.
    /// Also invalidate intrinsic data if native widget state has changed.
    pub fn require_full_frames(&mut self) {
        self.frames.clear();
        self.dirty = true;
    }
    /// Reuse natural geometry when presented styles have no overrides. Keep
    /// Taffy's own dirty flags intact: a later animated override still solves
    /// against every intervening style/content invalidation and constraint.
    pub(crate) fn adopt_targets(
        &mut self,
        targets: &Self,
        width: AvailableSpace,
        height: AvailableSpace,
    ) -> Option<LayoutDelta> {
        if targets.dirty || targets.constraints != Some((width, height)) {
            return None;
        }
        if !self.dirty && self.constraints == Some((width, height)) {
            return Some(LayoutDelta {
                frames: BTreeMap::new(),
                work: LayoutWork::default(),
            });
        }
        let frames: BTreeMap<_, _> = targets
            .frames
            .iter()
            .filter(|(key, frame)| self.frames.get(*key) != Some(*frame))
            .map(|(key, frame)| (key.clone(), *frame))
            .collect();
        let work = LayoutWork {
            frames_visited: targets.frames.len(),
            frames_changed: frames.len(),
            ..Default::default()
        };
        self.frames = targets.frames.clone();
        self.constraints = Some((width, height));
        self.dirty = false;
        Some(LayoutDelta { frames, work })
    }
    pub fn compute(
        &mut self,
        width: AvailableSpace,
        height: AvailableSpace,
        measure: &mut dyn FnMut(MeasureRequest) -> Result<IntrinsicMetrics>,
    ) -> Result<LayoutSnapshot> {
        self.compute_frames(width, height, false, measure)
    }
    pub fn compute_delta(
        &mut self,
        width: AvailableSpace,
        height: AvailableSpace,
        measure: &mut dyn FnMut(MeasureRequest) -> Result<IntrinsicMetrics>,
    ) -> Result<LayoutDelta> {
        let result = self.compute_frames(width, height, true, measure)?;
        Ok(LayoutDelta {
            frames: result.frames,
            work: result.work,
        })
    }
    fn compute_frames(
        &mut self,
        width: AvailableSpace,
        height: AvailableSpace,
        changed_only: bool,
        measure: &mut dyn FnMut(MeasureRequest) -> Result<IntrinsicMetrics>,
    ) -> Result<LayoutSnapshot> {
        let mut work = LayoutWork::default();
        let available = t::Size {
            width: width.lower()?,
            height: height.lower()?,
        };
        if !self.dirty && self.constraints == Some((width, height)) {
            return Ok(LayoutSnapshot {
                frames: if changed_only {
                    BTreeMap::new()
                } else {
                    self.frames.clone()
                },
                work,
            });
        }
        let mut failure = None;
        if let Some(root) = self.root {
            self.tree.compute_layout_with_measure(
                root,
                available,
                |inputs, _, context, style| {
                    let mut metrics = None;
                    let context = context.as_deref();
                    let mut output = taffy::compute_leaf_layout(
                        inputs,
                        style,
                        |_, _| 0.0,
                        |known, available| {
                            let Some(context) = context else {
                                return t::Size::ZERO;
                            };
                            match intrinsic_metrics(context, known, available, measure, &mut work) {
                                Ok(found) => {
                                    metrics = Some(found);
                                    t::Size {
                                        width: found.width,
                                        height: found.height,
                                    }
                                }
                                Err(error) => {
                                    failure.get_or_insert(error);
                                    t::Size::ZERO
                                }
                            }
                        },
                    );
                    let insets = style
                        .padding
                        .resolve_or_zero(inputs.parent_size.width, |_, _| 0.0)
                        + style
                            .border
                            .resolve_or_zero(inputs.parent_size.width, |_, _| 0.0);
                    if let Some(context) = context.filter(|context| context.needs_baseline)
                        && metrics.is_none()
                        && failure.is_none()
                    {
                        // Definite dimensions can skip intrinsic sizing, but a
                        // baseline-aligned text still needs its font's baseline.
                        let known = t::Size {
                            width: Some((output.size.width - insets.left - insets.right).max(0.0)),
                            height: Some(
                                (output.size.height - insets.top - insets.bottom).max(0.0),
                            ),
                        };
                        match intrinsic_metrics(
                            context,
                            known,
                            inputs.available_space,
                            measure,
                            &mut work,
                        ) {
                            Ok(found) => metrics = Some(found),
                            Err(error) => {
                                failure.get_or_insert(error);
                            }
                        }
                    }
                    output.baselines.first = metrics
                        .and_then(|metrics| metrics.first_baseline)
                        .map(|baseline| baseline + insets.top);
                    output
                },
            )?;
        }
        if let Some(error) = failure {
            // Never let a failed probe's placeholder geometry become reusable.
            self.invalidate_all_intrinsics()?;
            return Err(error);
        }
        let mut frames = BTreeMap::new();
        for (key, id) in &self.nodes {
            let layout = self
                .tree
                .unrounded_layout(self.allocations.get(key).copied().unwrap_or(*id));
            let frame = Frame {
                x: layout.location.x,
                y: layout.location.y,
                width: layout.size.width,
                height: layout.size.height,
            };
            if ![frame.x, frame.y, frame.width, frame.height]
                .iter()
                .all(|n| n.is_finite())
            {
                self.invalidate_all_intrinsics()?;
                return Err(PresentationError("Nonfinite layout output".into()));
            }
            work.frames_visited += 1;
            work.frames_changed += usize::from(self.frames.get(key) != Some(&frame));
            frames.insert(key.clone(), frame);
        }
        let result = if changed_only {
            frames
                .iter()
                .filter(|(key, frame)| self.frames.get(*key) != Some(*frame))
                .map(|(key, frame)| (key.clone(), *frame))
                .collect()
        } else {
            frames.clone()
        };
        self.frames = frames;
        self.dirty = false;
        self.constraints = Some((width, height));
        Ok(LayoutSnapshot {
            frames: result,
            work,
        })
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn host_measurement_proposals_are_nonnegative_when_insets_exceed_allocation() {
        let context = LeafContext {
            key: "editor".into(),
            needs_baseline: false,
        };
        intrinsic_metrics(
            &context,
            t::Size {
                width: None,
                height: Some(-2.0),
            },
            t::Size {
                width: t::AvailableSpace::Definite(-26.0),
                height: t::AvailableSpace::Definite(42.0),
            },
            &mut |request| {
                assert_eq!(request.known_width, None);
                assert_eq!(request.known_height, Some(0.0));
                assert_eq!(request.available_width, AvailableSpace::Definite(0.0));
                assert_eq!(request.available_height, AvailableSpace::Definite(42.0));
                Ok(IntrinsicMetrics {
                    width: 0.0,
                    height: 32.0,
                    first_baseline: None,
                })
            },
            &mut LayoutWork::default(),
        )
        .unwrap();
    }
}
