//! Staged reconciliation. Preparation writes a journal; only commit mutates the
//! live arena and key index. Unchanged immutable descriptions skip whole branches.
use crate::{PresentationError, Result, layout::IntrinsicMetrics, style::LayoutStyle};
use serde::{Deserialize, Serialize};
use serde_json::{Map, Value};
use std::{
    collections::{BTreeMap, BTreeSet, HashMap, HashSet},
    sync::Arc,
};

const MAX_NODES: usize = 10_000;
const MAX_DEPTH: usize = 128;
// Logical keys contain ancestor paths; use the retained transport byte bound.
const MAX_KEY_BYTES: usize = 4 * 1024 * 1024;
const MAX_KIND_BYTES: usize = 256;

#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Serialize, Deserialize)]
pub struct NodeHandle {
    pub slot: u32,
    pub generation: u32,
}

/// Resolved input from the evaluator, never a platform view or decoded host
/// object. Keys are full logical paths, not sibling-only user keys.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(deny_unknown_fields, rename_all = "camelCase")]
pub struct Description {
    pub key: String,
    pub kind: String,
    pub layout: LayoutStyle,
    pub properties: Map<String, Value>,
    /// Changes only when intrinsic content/typography/environment changes.
    /// A control value with fixed intrinsic geometry can leave this unchanged.
    pub intrinsic_revision: Option<u64>,
    /// Natural metrics for unwrapped native content, such as a single-line word.
    /// Wrapping/custom content continues to use the measurement callback.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub intrinsic_metrics: Option<IntrinsicMetrics>,
    pub children: Arc<[Arc<Description>]>,
}

#[derive(Debug, Clone, Default, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct PropertyPatch {
    pub set: Map<String, Value>,
    pub remove: Vec<String>,
}
impl PropertyPatch {
    fn between(old: &Map<String, Value>, new: &Map<String, Value>) -> Self {
        Self {
            set: new
                .iter()
                .filter(|(key, value)| old.get(*key) != Some(*value))
                .map(|(key, value)| (key.clone(), value.clone()))
                .collect(),
            remove: old
                .keys()
                .filter(|key| !new.contains_key(*key))
                .cloned()
                .collect(),
        }
    }
    pub fn is_empty(&self) -> bool {
        self.set.is_empty() && self.remove.is_empty()
    }
}

#[derive(Debug, Clone, Copy, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct ChangeImpact {
    pub layout: bool,
    pub measurement: bool,
    pub properties: bool,
    pub structure: bool,
}
#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(tag = "op", rename_all = "camelCase", rename_all_fields = "camelCase")]
pub enum RenderOp {
    Create {
        node: NodeHandle,
        key: String,
        kind: String,
        layout: LayoutStyle,
        properties: Map<String, Value>,
    },
    Update {
        node: NodeHandle,
        layout: Option<LayoutStyle>,
        properties: PropertyPatch,
        impact: ChangeImpact,
    },
    SetChildren {
        parent: NodeHandle,
        children: Vec<NodeHandle>,
    },
    Retire {
        node: NodeHandle,
    },
}
#[derive(Debug, Clone, Copy, Default, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct TreeWork {
    pub visited_nodes: usize,
    pub reused_branches: usize,
    pub created_nodes: usize,
    pub updated_nodes: usize,
    pub retired_nodes: usize,
}
#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct RenderBatch {
    pub attachment_generation: u32,
    #[serde(with = "revision")]
    pub base_revision: u64,
    #[serde(with = "revision")]
    pub revision: u64,
    pub root: Option<NodeHandle>,
    pub operations: Vec<RenderOp>,
    pub work: TreeWork,
}
pub(crate) mod revision {
    use serde::{Deserialize, Deserializer, Serializer, de::Error};
    pub fn serialize<S: Serializer>(
        value: &u64,
        serializer: S,
    ) -> std::result::Result<S::Ok, S::Error> {
        serializer.serialize_str(&value.to_string())
    }
    pub fn deserialize<'de, D: Deserializer<'de>>(
        deserializer: D,
    ) -> std::result::Result<u64, D::Error> {
        String::deserialize(deserializer)?
            .parse()
            .map_err(D::Error::custom)
    }
}

#[derive(Clone)]
struct Record {
    description: Arc<Description>,
    parent: Option<NodeHandle>,
    children: Arc<[NodeHandle]>,
    subtree_nodes: usize,
}
struct Slot {
    generation: u32,
    record: Option<Record>,
}

pub struct PreparedTree {
    owner: Arc<()>,
    claimed_free_slots: usize,
    attempt: u32,
    batch: RenderBatch,
    edits: BTreeMap<NodeHandle, Record>,
    removed: BTreeSet<NodeHandle>,
}
impl PreparedTree {
    pub fn batch(&self) -> &RenderBatch {
        &self.batch
    }
    pub fn token(&self) -> u32 {
        self.attempt
    }
}

pub struct RetainedTree {
    identity: Arc<()>,
    attachment_generation: u32,
    revision: u64,
    attempt: u32,
    root: Option<NodeHandle>,
    slots: Vec<Slot>,
    free: Vec<u32>,
    keys: HashMap<String, NodeHandle>,
}
impl RetainedTree {
    pub fn new(attachment_generation: u32) -> Self {
        Self {
            identity: Arc::new(()),
            attachment_generation,
            revision: 0,
            attempt: 0,
            root: None,
            slots: vec![],
            free: vec![],
            keys: HashMap::new(),
        }
    }
    pub fn revision(&self) -> u64 {
        self.revision
    }
    pub fn attachment_generation(&self) -> u32 {
        self.attachment_generation
    }
    pub fn root(&self) -> Option<NodeHandle> {
        self.root
    }
    pub fn len(&self) -> usize {
        self.keys.len()
    }
    pub fn is_empty(&self) -> bool {
        self.keys.is_empty()
    }
    pub fn handle_for_key(&self, key: &str) -> Option<NodeHandle> {
        self.keys.get(key).copied()
    }
    fn record(&self, handle: NodeHandle) -> Option<&Record> {
        self.slots
            .get(handle.slot as usize)
            .filter(|slot| slot.generation == handle.generation)?
            .record
            .as_ref()
    }
    pub fn description(&self, handle: NodeHandle) -> Option<&Arc<Description>> {
        self.record(handle).map(|record| &record.description)
    }
    pub fn contains(&self, handle: NodeHandle) -> bool {
        self.record(handle).is_some()
    }
    pub fn parent(&self, handle: NodeHandle) -> Option<NodeHandle> {
        self.record(handle).and_then(|record| record.parent)
    }
    pub fn children(&self, handle: NodeHandle) -> &[NodeHandle] {
        self.record(handle).map_or(&[], |record| &record.children)
    }

    /// A newer prepare supersedes every prior candidate, even if it fails.
    /// Reserved generations advance on aborted attempts, but committed slots,
    /// identities and indexes remain untouched until a valid commit.
    pub fn prepare(&mut self, description: Option<Arc<Description>>) -> Result<PreparedTree> {
        self.prepare_inner(description, false)
    }
    /// Explicit reset/replacement recreates native state even when logical keys
    /// and immutable descriptions are identical.
    pub fn prepare_replace(
        &mut self,
        description: Option<Arc<Description>>,
    ) -> Result<PreparedTree> {
        self.prepare_inner(description, true)
    }
    fn prepare_inner(
        &mut self,
        description: Option<Arc<Description>>,
        reset: bool,
    ) -> Result<PreparedTree> {
        self.attempt = self
            .attempt
            .checked_add(1)
            .ok_or_else(|| PresentationError("Presentation generation limit".into()))?;
        let next_revision = self
            .revision
            .checked_add(1)
            .ok_or_else(|| PresentationError("Presentation revision limit".into()))?;
        let mut plan = Planner {
            tree: self,
            attempt: self.attempt,
            edits: BTreeMap::new(),
            removed: BTreeSet::new(),
            seen: HashSet::new(),
            allocated: 0,
            creates: vec![],
            updates: vec![],
            structure: vec![],
            retires: vec![],
            work: TreeWork::default(),
        };
        let unchanged = !reset
            && match (&description, self.root) {
                (Some(next), Some(root)) => {
                    Arc::ptr_eq(next, &self.record(root).unwrap().description)
                }
                (None, None) => true,
                _ => false,
            };
        let root = if unchanged {
            // Already validated immutable input needs neither a key set nor a
            // journal entry. Keep the revision barrier for ordered delivery.
            plan.work.visited_nodes = usize::from(description.is_some());
            plan.work.reused_branches = plan.work.visited_nodes;
            self.root
        } else {
            if let Some(old) = self.root
                && (reset
                    || description
                        .as_ref()
                        .is_none_or(|next| next.key != self.record(old).unwrap().description.key))
            {
                plan.retire(old);
            }
            description
                .map(|description| plan.visit(description, None, 0))
                .transpose()?
        };
        let mut operations = plan.creates;
        operations.extend(plan.updates);
        operations.extend(plan.structure);
        operations.extend(plan.retires);
        Ok(PreparedTree {
            owner: self.identity.clone(),
            claimed_free_slots: plan.allocated.min(self.free.len()),
            attempt: self.attempt,
            batch: RenderBatch {
                attachment_generation: self.attachment_generation,
                base_revision: self.revision,
                revision: next_revision,
                root,
                operations,
                work: plan.work,
            },
            edits: plan.edits,
            removed: plan.removed,
        })
    }

    /// The caller performs all host decoding/validation before invoking commit.
    /// Dropping a candidate aborts it without touching committed state.
    pub fn commit(&mut self, candidate: PreparedTree) -> Result<RenderBatch> {
        if !Arc::ptr_eq(&candidate.owner, &self.identity)
            || candidate.attempt != self.attempt
            || candidate.batch.base_revision != self.revision
            || candidate.batch.attachment_generation != self.attachment_generation
        {
            return Err(PresentationError("Stale presentation candidate".into()));
        }
        for handle in candidate.removed {
            let slot = &mut self.slots[handle.slot as usize];
            let record = slot.record.take().expect("Validated retirement");
            self.keys.remove(&record.description.key);
            self.free.push(handle.slot);
        }
        for (handle, record) in candidate.edits {
            if handle.slot as usize == self.slots.len() {
                self.slots.push(Slot {
                    generation: handle.generation,
                    record: None,
                });
            }
            let slot = &mut self.slots[handle.slot as usize];
            slot.generation = handle.generation;
            self.keys.insert(record.description.key.clone(), handle);
            slot.record = Some(record);
        }
        if candidate.claimed_free_slots > 0 {
            self.free
                .retain(|index| self.slots[*index as usize].record.is_none());
        }
        self.revision = candidate.batch.revision;
        self.root = candidate.batch.root;
        Ok(candidate.batch)
    }
}

struct Planner<'a> {
    tree: &'a RetainedTree,
    attempt: u32,
    edits: BTreeMap<NodeHandle, Record>,
    removed: BTreeSet<NodeHandle>,
    seen: HashSet<String>,
    allocated: usize,
    creates: Vec<RenderOp>,
    updates: Vec<RenderOp>,
    structure: Vec<RenderOp>,
    retires: Vec<RenderOp>,
    work: TreeWork,
}
impl Planner<'_> {
    fn allocate(&mut self) -> NodeHandle {
        let slot = if self.allocated < self.tree.free.len() {
            self.tree.free[self.tree.free.len() - 1 - self.allocated]
        } else {
            (self.tree.slots.len() + self.allocated - self.tree.free.len()) as u32
        };
        self.allocated += 1;
        NodeHandle {
            slot,
            generation: self.attempt,
        }
    }
    fn retire(&mut self, handle: NodeHandle) {
        if !self.removed.insert(handle) {
            return;
        }
        let record = self.tree.record(handle).expect("Live retirement");
        for child in record.children.iter() {
            self.retire(*child);
        }
        self.retires.push(RenderOp::Retire { node: handle });
        self.work.retired_nodes += 1;
    }
    fn visit(
        &mut self,
        description: Arc<Description>,
        parent: Option<NodeHandle>,
        depth: usize,
    ) -> Result<NodeHandle> {
        self.work.visited_nodes += 1;
        if depth > MAX_DEPTH
            || self.work.visited_nodes > MAX_NODES
            || description.key.is_empty()
            || description.key.len() > MAX_KEY_BYTES
            || description.kind.is_empty()
            || description.kind.len() > MAX_KIND_BYTES
            || !self.seen.insert(description.key.clone())
        {
            return Err(PresentationError(
                "Invalid presentation identity or node limit".into(),
            ));
        }
        if let Some(parent) = parent {
            let parent_key = &self
                .edits
                .get(&parent)
                .or_else(|| self.tree.record(parent))
                .expect("Parent precedes children")
                .description
                .key;
            if !description
                .key
                .strip_prefix(parent_key)
                .is_some_and(|suffix| suffix.starts_with('/'))
            {
                return Err(PresentationError(
                    "Child identity must be within its logical parent".into(),
                ));
            }
        }
        let old_handle = self
            .tree
            .keys
            .get(&description.key)
            .copied()
            .filter(|handle| !self.removed.contains(handle));
        let old = old_handle
            .and_then(|handle| self.tree.record(handle))
            .cloned();
        if let Some(old) = &old {
            if old.parent != parent {
                return Err(PresentationError(
                    "Logical reparenting changes identity".into(),
                ));
            }
            if Arc::ptr_eq(&old.description, &description) {
                self.work.reused_branches += 1;
                return Ok(old_handle.unwrap());
            }
        }
        if let Some(metrics) = description.intrinsic_metrics {
            metrics.validate()?;
            if !description.children.is_empty() || description.intrinsic_revision.is_none() {
                return Err(PresentationError(
                    "Intrinsic metrics require a measurable leaf".into(),
                ));
            }
        }
        if old
            .as_ref()
            .is_none_or(|old| old.description.layout != description.layout)
        {
            description.layout.lower()?;
        }
        let same_kind = old
            .as_ref()
            .is_some_and(|old| old.description.kind == description.kind);
        if !same_kind && let Some(handle) = old_handle {
            self.retire(handle);
        }
        let handle = if same_kind {
            old_handle.unwrap()
        } else {
            self.allocate()
        };
        let previous_children = if same_kind {
            old.as_ref().unwrap().children.clone()
        } else {
            Arc::from([])
        };
        // The provisional parent record establishes the logical path for new
        // children; it remains journal-local until the complete candidate passes.
        self.edits.insert(
            handle,
            Record {
                description: description.clone(),
                parent,
                children: Arc::from([]),
                subtree_nodes: 1,
            },
        );
        let children = description
            .children
            .iter()
            .map(|child| self.visit(child.clone(), Some(handle), depth + 1))
            .collect::<Result<Vec<_>>>()?;
        let child_set: BTreeSet<_> = children.iter().copied().collect();
        for child in previous_children.iter() {
            if !child_set.contains(child) {
                self.retire(*child);
            }
        }
        let subtree_nodes = 1 + children
            .iter()
            .map(|handle| {
                self.edits
                    .get(handle)
                    .or_else(|| self.tree.record(*handle))
                    .unwrap()
                    .subtree_nodes
            })
            .sum::<usize>();
        if subtree_nodes > MAX_NODES {
            return Err(PresentationError("Presentation node limit".into()));
        }
        let record = self.edits.get_mut(&handle).unwrap();
        record.children = children.clone().into();
        record.subtree_nodes = subtree_nodes;
        if let Some(old) = old.filter(|_| same_kind) {
            let properties =
                PropertyPatch::between(&old.description.properties, &description.properties);
            let layout_changed = old.description.layout != description.layout;
            let measurement = old.description.intrinsic_revision != description.intrinsic_revision
                || old.description.intrinsic_metrics != description.intrinsic_metrics;
            let structure = old.children.as_ref() != children;
            if layout_changed || measurement || !properties.is_empty() {
                let impact = ChangeImpact {
                    layout: layout_changed || measurement || structure,
                    measurement,
                    properties: !properties.is_empty(),
                    structure,
                };
                self.updates.push(RenderOp::Update {
                    node: handle,
                    layout: layout_changed.then(|| description.layout.clone()),
                    properties,
                    impact,
                });
                self.work.updated_nodes += 1;
            }
        } else {
            self.creates.push(RenderOp::Create {
                node: handle,
                key: description.key.clone(),
                kind: description.kind.clone(),
                layout: description.layout.clone(),
                properties: description.properties.clone(),
            });
            self.work.created_nodes += 1;
        }
        if previous_children.as_ref() != children {
            self.structure.push(RenderOp::SetChildren {
                parent: handle,
                children,
            });
        }
        Ok(handle)
    }
}
