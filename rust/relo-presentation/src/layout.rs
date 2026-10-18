//! Retained layout with synchronous host measurement. No platform object or
//! callback is retained, and callers must invoke this on their UI executor.
use crate::{PresentationError, Result, style::LayoutStyle};
use serde::{Deserialize, Serialize};
use std::collections::BTreeMap;
use taffy::{TaffyTree, prelude as t};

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
            t::AvailableSpace::Definite(n) => Self::Definite(n),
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
#[derive(Debug, Clone, Copy, Serialize, Deserialize)]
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
    tree: TaffyTree<String>,
    root: t::NodeId,
    nodes: BTreeMap<String, t::NodeId>,
    frames: BTreeMap<String, Frame>,
    dirty: bool,
    constraints: Option<(AvailableSpace, AvailableSpace)>,
}
impl LayoutTree {
    pub fn new(root: &LayoutNode) -> Result<Self> {
        let mut tree = TaffyTree::new();
        // Round absolute edges at the platform scale when applying frames.
        tree.disable_rounding();
        let mut nodes = BTreeMap::new();
        fn insert(
            tree: &mut TaffyTree<String>,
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
                tree.set_node_context(id, Some(node.key.clone()))?;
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
        Ok(Self {
            tree,
            root,
            nodes,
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
    pub fn set_style(&mut self, key: &str, style: &LayoutStyle) -> Result<()> {
        let id = self.node(key)?;
        let style = style.lower()?;
        if self.tree.style(id)? != &style {
            self.tree.set_style(id, style)?;
            self.dirty = true;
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
    pub fn compute(
        &mut self,
        width: AvailableSpace,
        height: AvailableSpace,
        measure: &mut impl FnMut(MeasureRequest) -> Result<IntrinsicMetrics>,
    ) -> Result<LayoutSnapshot> {
        self.compute_frames(width, height, false, measure)
    }
    pub fn compute_delta(
        &mut self,
        width: AvailableSpace,
        height: AvailableSpace,
        measure: &mut impl FnMut(MeasureRequest) -> Result<IntrinsicMetrics>,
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
        measure: &mut impl FnMut(MeasureRequest) -> Result<IntrinsicMetrics>,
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
        self.tree.compute_layout_with_measure(
            self.root,
            available,
            |inputs, _, context, style| {
                let mut baseline = None;
                let mut output = taffy::compute_leaf_layout(
                    inputs,
                    style,
                    |_, _| 0.0,
                    |known, available| {
                        let Some(key) = context.as_deref() else {
                            return t::Size::ZERO;
                        };
                        work.measurements += 1;
                        let request = MeasureRequest {
                            node: key.clone(),
                            known_width: known.width,
                            known_height: known.height,
                            available_width: available.width.into(),
                            available_height: available.height.into(),
                        };
                        let metrics = measure(request).and_then(|metrics| {
                            if [metrics.width, metrics.height]
                                .iter()
                                .any(|n| !n.is_finite() || *n < 0.0)
                                || metrics.first_baseline.is_some_and(|n| {
                                    !n.is_finite() || n < 0.0 || n > metrics.height
                                })
                            {
                                Err(PresentationError("Invalid intrinsic measurement".into()))
                            } else {
                                Ok(metrics)
                            }
                        });
                        match metrics {
                            Ok(metrics) => {
                                baseline = metrics.first_baseline;
                                t::Size {
                                    width: metrics.width,
                                    height: metrics.height,
                                }
                            }
                            Err(error) => {
                                failure.get_or_insert(error);
                                t::Size::ZERO
                            }
                        }
                    },
                );
                output.baselines.first = baseline;
                output
            },
        )?;
        if let Some(error) = failure {
            // Never let a failed probe's placeholder geometry become reusable.
            self.invalidate_all_intrinsics()?;
            return Err(error);
        }
        let mut frames = BTreeMap::new();
        for (key, id) in &self.nodes {
            let layout = self.tree.unrounded_layout(*id);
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
