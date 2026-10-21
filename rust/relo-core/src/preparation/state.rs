//! State records have JSON value semantics and an exact retained-byte cost.
//! Persistent indexes share immutable records; an edit copies only its owner.
use super::{States, serialized_bytes};
use serde::{Deserialize, Deserializer, Serialize, Serializer};
use serde_json::{Map, Value};
use std::{
    ops::{Deref, DerefMut},
    sync::Arc,
};

#[derive(Debug, Clone, PartialEq)]
pub struct StateRecord {
    values: Arc<Map<String, Value>>,
    bytes: usize,
}
impl From<Map<String, Value>> for StateRecord {
    fn from(values: Map<String, Value>) -> Self {
        let bytes = serialized_bytes(&values);
        Self {
            values: Arc::new(values),
            bytes,
        }
    }
}
impl Deref for StateRecord {
    type Target = Map<String, Value>;
    fn deref(&self) -> &Self::Target {
        &self.values
    }
}
impl AsRef<Map<String, Value>> for StateRecord {
    fn as_ref(&self) -> &Map<String, Value> {
        &self.values
    }
}
impl Serialize for StateRecord {
    fn serialize<S: Serializer>(&self, serializer: S) -> Result<S::Ok, S::Error> {
        self.values.serialize(serializer)
    }
}
impl<'de> Deserialize<'de> for StateRecord {
    fn deserialize<D: Deserializer<'de>>(deserializer: D) -> Result<Self, D::Error> {
        Map::deserialize(deserializer).map(Self::from)
    }
}
#[derive(Debug, Clone, Default)]
pub(super) struct StateStore {
    records: States,
    bytes: usize,
}
impl Deref for StateStore {
    type Target = States;
    fn deref(&self) -> &States {
        &self.records
    }
}
impl StateStore {
    pub fn bytes(&self) -> usize {
        self.bytes
    }
    pub fn insert(&mut self, scope: String, record: StateRecord) -> Option<StateRecord> {
        if let Some(old) = self.records.get(&scope).filter(|old| **old == record) {
            return Some(old.clone());
        }
        let bytes = record.bytes;
        let old = self.records.insert(scope, record);
        self.bytes = self.bytes - old.as_ref().map_or(0, |old| old.bytes) + bytes;
        old
    }
    pub fn remove(&mut self, scope: &str) -> Option<StateRecord> {
        let old = self.records.remove(scope)?;
        self.bytes -= old.bytes;
        Some(old)
    }
    pub fn clear(&mut self) {
        self.records.clear();
        self.bytes = 0;
    }
    pub fn edit(&mut self, scope: &str) -> Option<StateEdit<'_>> {
        let record = self.records.get_mut(scope)?;
        let before = record.bytes;
        Some(StateEdit {
            record,
            before,
            total: &mut self.bytes,
        })
    }
}
/// A scoped edit keeps accounting coherent when its mutable borrow ends.
pub struct StateEdit<'a> {
    record: &'a mut StateRecord,
    before: usize,
    total: &'a mut usize,
}
impl Deref for StateEdit<'_> {
    type Target = Map<String, Value>;
    fn deref(&self) -> &Self::Target {
        &self.record.values
    }
}
impl DerefMut for StateEdit<'_> {
    fn deref_mut(&mut self) -> &mut Self::Target {
        Arc::make_mut(&mut self.record.values)
    }
}
impl Drop for StateEdit<'_> {
    fn drop(&mut self) {
        self.record.bytes = serialized_bytes(&self.record.values);
        *self.total = *self.total - self.before + self.record.bytes;
    }
}
