//! Incremental wire-value accounting. Cached branches retain their exact JSON
//! cost; the independent full serialization oracle lives in conformance tests.
use super::{Builder, NativeSource, serialized_bytes};
use crate::primitives::PropValue;
use std::collections::BTreeMap;

#[derive(Debug, Clone, Default)]
pub(super) struct NativeCosts {
    entries: imbl::HashMap<String, (usize, usize)>,
    inputs: usize,
    sources: usize,
}
impl NativeCosts {
    fn set(&mut self, id: String, inputs: Option<usize>, sources: Option<usize>) {
        let old = self.entries.get(&id).copied().unwrap_or_default();
        let next = (inputs.unwrap_or(old.0), sources.unwrap_or(old.1));
        if old == next {
            return;
        }
        self.inputs = self.inputs - old.0 + next.0;
        self.sources = self.sources - old.1 + next.1;
        self.entries.insert(id, next);
    }
    pub fn remove(&mut self, id: &str) {
        if let Some((inputs, sources)) = self.entries.remove(id) {
            self.inputs -= inputs;
            self.sources -= sources;
        }
    }
    pub fn bytes(&self) -> usize {
        // Per-entry costs include a trailing comma. Replace the last comma with
        // the closing brace, and include the opening brace of each object.
        if self.entries.is_empty() {
            4
        } else {
            self.inputs + self.sources + 2
        }
    }
}
impl Builder<'_> {
    pub(super) fn set_native(
        &mut self,
        id: &str,
        inputs: &BTreeMap<String, PropValue>,
        source: NativeSource,
    ) {
        self.frame.owned.native.push(id.into());
        let overhead = serialized_bytes(&id) + 2;
        let input_cost = if self.native_inputs.get(id) != Some(inputs) {
            let bytes = overhead + serialized_bytes(inputs);
            self.native_inputs.insert(id.into(), inputs.clone());
            let mut path = Some(id);
            while let Some(current) = path {
                self.native_dirty.insert(current.into());
                path = current.rsplit_once('/').map(|(parent, _)| parent);
            }
            self.work.metadata_writes += 1;
            Some(bytes)
        } else {
            None
        };
        let source_cost = if self.native_sources.get(id) != Some(&source) {
            let bytes = overhead + serialized_bytes(&source);
            self.native_sources.insert(id.into(), source);
            self.work.metadata_writes += 1;
            Some(bytes)
        } else {
            None
        };
        self.native_costs.set(id.into(), input_cost, source_cost);
    }
}
