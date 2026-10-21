//! Deterministic renderer model for mutation protocol tests. This intentionally
//! favors simple full-state checks over production renderer optimizations.
use crate::{
    PresentationError, Result,
    style::LayoutStyle,
    tree::{Description, NodeHandle, RenderBatch, RenderOp},
};
use serde_json::{Map, Value};
use std::{
    collections::{BTreeMap, BTreeSet},
    sync::Arc,
};

#[derive(Clone)]
struct View {
    key: String,
    kind: String,
    layout: LayoutStyle,
    properties: Map<String, Value>,
    parent: Option<NodeHandle>,
    children: Vec<NodeHandle>,
}
#[derive(Clone)]
pub struct ReferenceRenderer {
    attachment_generation: u32,
    revision: u64,
    root: Option<NodeHandle>,
    views: BTreeMap<NodeHandle, View>,
}
impl ReferenceRenderer {
    pub fn new(attachment_generation: u32) -> Self {
        Self {
            attachment_generation,
            revision: 0,
            root: None,
            views: BTreeMap::new(),
        }
    }
    fn invalid() -> PresentationError {
        PresentationError("Invalid renderer batch".into())
    }
    pub fn apply(&mut self, batch: &RenderBatch) -> Result<()> {
        if batch.attachment_generation != self.attachment_generation
            || batch.base_revision != self.revision
            || batch.revision != self.revision.checked_add(1).ok_or_else(Self::invalid)?
        {
            return Err(Self::invalid());
        }
        let mut next = self.clone();
        for operation in &batch.operations {
            match operation {
                RenderOp::Create {
                    node,
                    key,
                    kind,
                    layout,
                    properties,
                } => {
                    if next.views.contains_key(node)
                        || next.views.keys().any(|old| old.slot == node.slot)
                    {
                        return Err(Self::invalid());
                    }
                    next.views.insert(
                        *node,
                        View {
                            key: key.clone(),
                            kind: kind.clone(),
                            layout: layout.clone(),
                            properties: properties.clone(),
                            parent: None,
                            children: vec![],
                        },
                    );
                }
                RenderOp::Update {
                    node,
                    layout,
                    properties,
                    ..
                } => {
                    let view = next.views.get_mut(node).ok_or_else(Self::invalid)?;
                    if let Some(layout) = layout {
                        view.layout = layout.clone();
                    }
                    for key in &properties.remove {
                        view.properties.remove(key);
                    }
                    view.properties.extend(properties.set.clone());
                }
                RenderOp::SetChildren { parent, children } => {
                    if !next.views.contains_key(parent)
                        || children.iter().copied().collect::<BTreeSet<_>>().len() != children.len()
                    {
                        return Err(Self::invalid());
                    }
                    for child in children {
                        let view = next.views.get(child).ok_or_else(Self::invalid)?;
                        if view.parent.is_some_and(|old| old != *parent) {
                            return Err(Self::invalid());
                        }
                        let mut at = Some(*parent);
                        while let Some(ancestor) = at {
                            if ancestor == *child {
                                return Err(Self::invalid());
                            }
                            at = next.views.get(&ancestor).and_then(|view| view.parent);
                        }
                    }
                    let old = next.views[parent].children.clone();
                    for child in old {
                        next.views.get_mut(&child).ok_or_else(Self::invalid)?.parent = None;
                    }
                    for child in children {
                        next.views.get_mut(child).unwrap().parent = Some(*parent);
                    }
                    next.views.get_mut(parent).unwrap().children = children.clone();
                }
                RenderOp::Retire { node } => {
                    let view = next.views.remove(node).ok_or_else(Self::invalid)?;
                    if !view.children.is_empty() {
                        return Err(Self::invalid());
                    }
                    if let Some(parent) = view.parent {
                        next.views
                            .get_mut(&parent)
                            .ok_or_else(Self::invalid)?
                            .children
                            .retain(|child| child != node);
                    }
                }
            }
        }
        if batch.root.is_some_and(|root| {
            !next.views.contains_key(&root) || next.views[&root].parent.is_some()
        }) {
            return Err(Self::invalid());
        }
        next.root = batch.root;
        next.revision = batch.revision;
        let mut reachable = BTreeSet::new();
        let mut pending: Vec<_> = next.root.into_iter().collect();
        while let Some(handle) = pending.pop() {
            if !reachable.insert(handle) {
                return Err(Self::invalid());
            }
            pending.extend(next.views[&handle].children.iter().copied());
        }
        if reachable.len() != next.views.len() {
            return Err(Self::invalid());
        }
        *self = next;
        Ok(())
    }
    /// Intrinsic revision is internal layout metadata; the native renderer does
    /// not receive it. Snapshot comparisons ignore it for that reason.
    pub fn snapshot(&self) -> Option<Arc<Description>> {
        fn visit(renderer: &ReferenceRenderer, handle: NodeHandle) -> Arc<Description> {
            let view = &renderer.views[&handle];
            Arc::new(Description {
                key: view.key.clone(),
                kind: view.kind.clone(),
                layout: view.layout.clone(),
                properties: view.properties.clone(),
                intrinsic_revision: None,
                intrinsic_metrics: None,
                children: view
                    .children
                    .iter()
                    .map(|child| visit(renderer, *child))
                    .collect(),
            })
        }
        self.root.map(|root| visit(self, root))
    }
    pub fn len(&self) -> usize {
        self.views.len()
    }
    pub fn is_empty(&self) -> bool {
        self.views.is_empty()
    }
}
