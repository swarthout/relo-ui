//! Bounded reuse of pure primitive property and style preparation.
//! Cache hits preserve metadata and charge the original resource budgets.
use super::{Environment, serialized_bytes};
use crate::{
    icon::IconCommand,
    primitives::{PropValue, Theme},
};
use serde_json::{Map, Value};
use std::{collections::BTreeMap, sync::Arc};

#[derive(Debug)]
pub(super) struct Primitive {
    pub inputs: BTreeMap<String, PropValue>,
    pub values: Map<String, Value>,
    pub inherited_theme: Theme,
    pub theme: Theme,
    pub source_classes: String,
    pub classes: String,
    pub geometry: Option<Vec<IconCommand>>,
    pub bytes: usize,
}
impl Primitive {
    pub fn cost(&self) -> usize {
        // Theme dictionaries are shared by Arc. Charge per-entry metadata plus
        // owned props/classes/geometry; this is a bounded cache cost estimate.
        512 + serialized_bytes(&self.inputs)
            + serialized_bytes(&self.values)
            + (self.source_classes.len() + self.classes.len()) * 2
            + self.geometry.as_ref().map_or(0, |commands| {
                commands
                    .iter()
                    .map(|command| 32 + command.values.len() * 8)
                    .sum()
            })
    }
}

#[derive(Debug, Clone, Default)]
pub(super) struct Cache {
    nodes: imbl::HashMap<String, Arc<Primitive>>,
    bytes: usize,
}
impl Cache {
    pub fn get(&self, id: &str) -> Option<Arc<Primitive>> {
        self.nodes.get(id).cloned()
    }
    pub fn insert(&mut self, id: String, value: Arc<Primitive>) {
        if self
            .nodes
            .get(&id)
            .is_some_and(|prior| Arc::ptr_eq(prior, &value))
        {
            return;
        }
        let bytes = value.bytes.saturating_add(id.len() * 2);
        self.remove(&id);
        if self.nodes.len() < 2048 && self.bytes.saturating_add(bytes) <= 4 * 1024 * 1024 {
            self.bytes += bytes;
            self.nodes.insert(id, value);
        }
    }
    pub fn remove(&mut self, id: &str) {
        if let Some(value) = self.nodes.remove(id) {
            self.bytes = self.bytes.saturating_sub(value.bytes + id.len() * 2);
        }
    }
}

#[derive(Debug, Clone, PartialEq)]
pub(super) struct FillIdentity {
    pub sites: Vec<u32>,
    pub env: Environment,
    pub inherited: BTreeMap<String, FillIdentity>,
}
