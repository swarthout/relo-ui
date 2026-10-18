//! Bounded reuse of pure primitive preparation and isolated template expansions.
//! Cache hits preserve metadata and charge the original resource budgets.
use super::{
    Boundary, Builder, Environment, NativeSource, RenderNode, States, Target, graph_bytes,
    serialized_bytes,
};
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
    nodes: BTreeMap<String, Arc<Primitive>>,
    bytes: usize,
}
impl Cache {
    pub fn get(&self, id: &str) -> Option<Arc<Primitive>> {
        self.nodes.get(id).cloned()
    }
    pub fn insert(&mut self, id: String, value: Arc<Primitive>) {
        let bytes = value.bytes.saturating_add(id.len() * 2);
        if self.nodes.len() < 2048 && self.bytes.saturating_add(bytes) <= 4 * 1024 * 1024 {
            self.bytes += bytes;
            self.nodes.insert(id, value);
        }
    }
    pub fn descendants<'a>(
        &'a self,
        prefix: &'a str,
    ) -> impl Iterator<Item = (&'a String, &'a Arc<Primitive>)> {
        self.nodes
            .range(prefix.to_owned()..)
            .take_while(move |(key, _)| key.starts_with(prefix))
    }
}

#[derive(Debug, Clone, PartialEq)]
pub(super) struct FillIdentity {
    pub sites: Vec<u32>,
    pub env: Environment,
    pub inherited: BTreeMap<String, FillIdentity>,
}
/// Retained template expansions include caller-fill identity and actual state
/// reads. Environments must match because event metadata retains their lexical
/// values; expression sites can still reuse individual fields when they change.
#[derive(Debug)]
pub(super) struct Expansion {
    pub env: Environment,
    pub classes: String,
    pub fills: BTreeMap<String, FillIdentity>,
    pub state_reads: Vec<super::evaluation::Read>,
    // None also avoids retaining historical host snapshots in independent hits.
    pub host: Option<Arc<Map<String, Value>>>,
    pub rendered: Vec<RenderNode>,
    pub states: States,
    pub targets: BTreeMap<String, Arc<Target>>,
    pub boundaries: BTreeMap<String, Boundary>,
    pub refs: BTreeMap<String, String>,
    pub busy: BTreeMap<(String, String), String>,
    pub native_inputs: BTreeMap<String, BTreeMap<String, PropValue>>,
    pub native_sources: BTreeMap<String, NativeSource>,
    pub work: usize,
    pub count: usize,
    pub icon_segments: usize,
    pub icon_bytes: usize,
    bytes: usize,
}
pub(super) struct ExpansionWork {
    pub reads_host: bool,
    pub work: usize,
    pub count: usize,
    pub icon_segments: usize,
    pub icon_bytes: usize,
}
fn subtree<T: Clone>(values: &BTreeMap<String, T>, prefix: &str) -> BTreeMap<String, T> {
    values
        .range(prefix.to_owned()..)
        .take_while(|(key, _)| key.starts_with(prefix))
        .map(|(key, value)| (key.clone(), value.clone()))
        .collect()
}
impl Expansion {
    pub fn capture(
        builder: &Builder<'_>,
        prefix: &str,
        env: Environment,
        fills: BTreeMap<String, FillIdentity>,
        classes: String,
        rendered: Vec<RenderNode>,
        work: ExpansionWork,
    ) -> Self {
        let states = subtree(&builder.states, prefix);
        let targets = subtree(&builder.targets, prefix);
        let refs = subtree(&builder.refs, prefix);
        let native_inputs = subtree(&builder.native_inputs, prefix);
        let native_sources = subtree(&builder.native_sources, prefix);
        let bytes = rendered.iter().map(graph_bytes).sum::<usize>()
            + serialized_bytes(&states)
            + serialized_bytes(&refs)
            + serialized_bytes(&native_inputs)
            + serialized_bytes(&native_sources)
            + targets.keys().map(|key| 128 + key.len() * 2).sum::<usize>();
        Self {
            env,
            classes,
            fills,
            state_reads: builder.evaluations.state_reads(prefix),
            host: work.reads_host.then(|| builder.host_snapshot.clone()),
            rendered,
            states,
            targets,
            boundaries: subtree(&builder.boundaries, prefix),
            refs,
            busy: builder
                .busy
                .range((prefix.to_owned(), String::new())..)
                .take_while(|((scope, _), _)| scope.starts_with(prefix))
                .map(|(key, value)| (key.clone(), value.clone()))
                .collect(),
            native_inputs,
            native_sources,
            work: work.work,
            count: work.count,
            icon_segments: work.icon_segments,
            icon_bytes: work.icon_bytes,
            bytes,
        }
    }
}

#[derive(Debug, Clone, Default)]
pub(super) struct Components {
    nodes: BTreeMap<String, Arc<Expansion>>,
    bytes: usize,
}
impl Components {
    pub fn get(&self, id: &str) -> Option<Arc<Expansion>> {
        self.nodes.get(id).cloned()
    }
    pub fn insert(&mut self, id: String, value: Arc<Expansion>) {
        if self.nodes.contains_key(&id) {
            return;
        }
        let bytes = value.bytes.saturating_add(id.len() * 2);
        if self.nodes.len() < 512 && self.bytes.saturating_add(bytes) <= 8 * 1024 * 1024 {
            self.bytes += bytes;
            self.nodes.insert(id, value);
        }
    }
    pub fn descendants<'a>(
        &'a self,
        prefix: &'a str,
    ) -> impl Iterator<Item = (&'a String, &'a Arc<Expansion>)> {
        self.nodes
            .range(prefix.to_owned()..)
            .take_while(move |(key, _)| key.starts_with(prefix))
    }
}
