//! Candidate-owned instance records and persistent metadata indexes. Reusing an
//! instance keeps its committed metadata in place; only changed ownership paths
//! are copied. Retiring a branch removes its exact keys, not a prefix guess.
use super::{
    Builder, Environment, RenderNode, States, cache::FillIdentity, evaluation::Evaluation,
    graph_bytes,
};
use crate::{error, invalid, language::Result};
use std::{
    collections::{BTreeMap, BTreeSet, HashSet},
    sync::Arc,
};

#[derive(Debug, Clone, Default)]
pub(super) struct Owned {
    pub states: Vec<String>,
    pub targets: Vec<String>,
    pub graph: Vec<String>,
    pub boundaries: Vec<String>,
    pub refs: Vec<String>,
    pub busy: Vec<(String, String)>,
    pub native: Vec<String>,
    pub primitives: Vec<String>,
    pub evaluations: Vec<(String, String)>,
}
#[derive(Debug, Clone)]
pub(super) enum Claim {
    Ref(String),
    Busy(String, String),
}
#[derive(Default)]
pub(super) struct Claims {
    refs: BTreeSet<String>,
    busy: BTreeSet<(String, String)>,
}
impl Claims {
    pub fn apply(&mut self, claim: &Claim) -> Result<()> {
        match claim {
            Claim::Ref(name) if !self.refs.insert(name.clone()) => Err(invalid("Duplicate ref")),
            Claim::Busy(owner, field) if !self.busy.insert((owner.clone(), field.clone())) => {
                Err(invalid("Busy field has multiple owners"))
            }
            _ => Ok(()),
        }
    }
}
#[derive(Default)]
pub(super) struct Frame {
    pub children: Vec<String>,
    pub owned: Owned,
    pub claims: Vec<Claim>,
    pub logical_root: Option<String>,
}
#[derive(Debug)]
struct Memo {
    env: Environment,
    fills: BTreeMap<String, FillIdentity>,
    classes: String,
    rendered: Vec<RenderNode>,
    claims: Vec<Claim>,
    count: usize,
    work: usize,
    icon_segments: usize,
    icon_bytes: usize,
    bytes: usize,
}
impl Memo {
    fn matches(
        &self,
        env: &Environment,
        fills: &BTreeMap<String, FillIdentity>,
        classes: &str,
    ) -> bool {
        self.env == *env && self.fills == *fills && self.classes == classes
    }
}
#[derive(Debug)]
struct Instance {
    parent: String,
    children: Vec<String>,
    owned: Owned,
    sources: BTreeSet<super::dependencies::Source>,
    direct: Vec<Arc<Evaluation>>,
    memo: Option<Arc<Memo>>,
}
#[derive(Debug, Clone, Default)]
pub(super) struct Instances {
    nodes: imbl::HashMap<String, Arc<Instance>>,
    subscriptions: imbl::OrdMap<super::dependencies::Source, imbl::OrdSet<String>>,
    memo_bytes: usize,
}
impl Instances {
    fn update_sources(
        &mut self,
        key: &str,
        old: &BTreeSet<super::dependencies::Source>,
        next: &BTreeSet<super::dependencies::Source>,
    ) {
        for source in old.difference(next) {
            if let Some(mut subscribers) = self.subscriptions.get(source).cloned() {
                subscribers.remove(key);
                if subscribers.is_empty() {
                    self.subscriptions.remove(source);
                } else {
                    self.subscriptions.insert(source.clone(), subscribers);
                }
            }
        }
        for source in next.difference(old) {
            let mut subscribers = self.subscriptions.get(source).cloned().unwrap_or_default();
            subscribers.insert(key.into());
            self.subscriptions.insert(source.clone(), subscribers);
        }
    }
    pub fn dirty(
        &self,
        sources: &BTreeSet<super::dependencies::Source>,
        states: &States,
        data: &serde_json::Value,
        host: &serde_json::Value,
    ) -> (HashSet<String>, usize) {
        let candidates: BTreeSet<_> = sources
            .iter()
            .filter_map(|source| self.subscriptions.get(source))
            .flat_map(|subscribers| subscribers.iter())
            .collect();
        let mut dirty = HashSet::new();
        let mut checks = 0;
        for key in candidates {
            let instance = &self.nodes[key];
            let busy = instance.owned.busy.iter().any(|(owner, field)| {
                sources.contains(&super::dependencies::Source::State(
                    owner.clone(),
                    field.clone(),
                ))
            });
            let changed = busy
                || instance.direct.iter().any(|evaluation| {
                    evaluation.reads.iter().any(|read| {
                        if !read
                            .source()
                            .is_some_and(|source| sources.contains(&source))
                        {
                            return false;
                        }
                        checks += 1;
                        !read.global_matches(states, data, host)
                    })
                });
            if !changed {
                continue;
            }
            let mut ancestor = Some(key.as_str());
            while let Some(key) = ancestor {
                if key.is_empty() || !dirty.insert(key.to_owned()) {
                    break;
                }
                ancestor = self.nodes.get(key).map(|instance| instance.parent.as_str());
            }
        }
        (dirty, checks)
    }
}
fn retired<'a, T: Eq + std::hash::Hash>(old: &'a [T], next: &[T]) -> Vec<&'a T> {
    if old == next {
        return Vec::new();
    }
    let retained: HashSet<_> = next.iter().collect();
    old.iter().filter(|key| !retained.contains(key)).collect()
}
impl<'a> Builder<'a> {
    pub(super) fn expand_retained(
        &mut self,
        element: &'a crate::document::Element,
        env: &Environment,
        parent: &str,
        fills: &BTreeMap<String, super::Fill<'a>>,
        classes: &str,
    ) -> Result<Vec<RenderNode>> {
        let key = format!("{parent}/{}", element.site);
        self.frame.children.push(key.clone());
        let prior = self.instances.nodes.get(&key).cloned();
        let fill_identity = fills
            .iter()
            .map(|(name, fill)| (name.clone(), fill.identity()))
            .collect();
        if let Some(memo) = prior
            .as_ref()
            .and_then(|instance| instance.memo.as_ref())
            .filter(|memo| !self.dirty.contains(&key) && memo.matches(env, &fill_identity, classes))
        {
            self.budget.tick(memo.work)?;
            self.count += memo.count;
            self.icon_segments += memo.icon_segments;
            self.icon_bytes += memo.icon_bytes;
            if self.count > 10_000 || self.icon_segments > 16384 || self.icon_bytes > 524288 {
                return Err(error("limitExceeded", "Cached expansion limit"));
            }
            for claim in &memo.claims {
                self.claims.apply(claim)?;
            }
            self.frame.claims.extend(memo.claims.iter().cloned());
            if self.document.definitions.contains_key(&element.tag)
                || parent.ends_with("/component")
            {
                self.work.component_reuses += 1;
            } else {
                self.work.fragment_reuses += 1;
            }
            return Ok(memo.rendered.clone());
        }
        let saved_frame = std::mem::take(&mut self.frame);
        let saved_site = std::mem::replace(&mut self.evaluation_instance, key.clone());
        let start = (
            self.count,
            self.budget.spent_work(),
            self.icon_segments,
            self.icon_bytes,
            self.initializer_work,
            self.uncacheable,
        );
        let result = self.expand_element(element, env, parent, fills, classes);
        let frame = std::mem::replace(&mut self.frame, saved_frame);
        let parent_instance = std::mem::replace(&mut self.evaluation_instance, saved_site);
        let rendered = result?;
        self.frame.claims.extend(frame.claims.iter().cloned());
        if let Some(prior) = &prior {
            for child in retired(&prior.children, &frame.children) {
                self.retire_instance(child);
            }
            self.retire_owned(&prior.owned, &frame.owned);
            if let Some(memo) = &prior.memo {
                self.instances.memo_bytes = self.instances.memo_bytes.saturating_sub(memo.bytes);
            }
        }
        let direct: Vec<_> = frame
            .owned
            .evaluations
            .iter()
            .filter_map(|(site, binding)| self.evaluations.get(site, binding))
            .collect();
        let mut sources: BTreeSet<_> = direct
            .iter()
            .flat_map(|evaluation| {
                evaluation
                    .reads
                    .iter()
                    .filter_map(super::evaluation::Read::source)
            })
            .collect();
        sources.extend(frame.owned.busy.iter().map(|(owner, field)| {
            super::dependencies::Source::State(owner.clone(), field.clone())
        }));
        self.instances.update_sources(
            &key,
            prior
                .as_ref()
                .map_or(&BTreeSet::new(), |instance| &instance.sources),
            &sources,
        );
        let count = self.count - start.0;
        let memo = if count >= 8 && frame.logical_root.is_some() && start.5 == self.uncacheable {
            let bytes = rendered.iter().map(graph_bytes).sum::<usize>()
                + frame
                    .claims
                    .iter()
                    .map(|claim| match claim {
                        Claim::Ref(name) => name.len() * 2,
                        Claim::Busy(owner, field) => (owner.len() + field.len()) * 2,
                    })
                    .sum::<usize>()
                + 256;
            if self.instances.memo_bytes.saturating_add(bytes) <= 8 * 1024 * 1024 {
                self.instances.memo_bytes += bytes;
                Some(Arc::new(Memo {
                    env: env.clone(),
                    fills: fill_identity,
                    classes: classes.into(),
                    rendered: rendered.clone(),
                    claims: frame.claims,
                    count,
                    work: self.budget.spent_work() - start.1 - (self.initializer_work - start.4),
                    icon_segments: self.icon_segments - start.2,
                    icon_bytes: self.icon_bytes - start.3,
                    bytes,
                }))
            } else {
                None
            }
        } else {
            None
        };
        // The saved site names the parent; parent_instance is the site just expanded.
        debug_assert_eq!(parent_instance, key);
        self.instances.nodes.insert(
            key,
            Arc::new(Instance {
                parent: self.evaluation_instance.clone(),
                children: frame.children,
                owned: frame.owned,
                sources,
                direct,
                memo,
            }),
        );
        Ok(rendered)
    }
    fn retire_instance(&mut self, key: &str) {
        let Some(instance) = self.instances.nodes.remove(key) else {
            return;
        };
        self.instances
            .update_sources(key, &instance.sources, &BTreeSet::new());
        if let Some(memo) = &instance.memo {
            self.instances.memo_bytes = self.instances.memo_bytes.saturating_sub(memo.bytes);
        }
        for child in &instance.children {
            self.retire_instance(child);
        }
        self.retire_owned(&instance.owned, &Owned::default());
    }
    fn retire_owned(&mut self, old: &Owned, next: &Owned) {
        macro_rules! remove {
            ($field:ident) => {
                for key in retired(&old.$field, &next.$field) {
                    self.$field.remove(key);
                }
            };
        }
        remove!(states);
        remove!(targets);
        for key in retired(&old.graph, &next.graph) {
            self.nodes.remove(key);
        }
        remove!(boundaries);
        for key in retired(&old.refs, &next.refs) {
            if !self.claims.refs.contains(key) {
                self.refs.remove(key);
            }
        }
        for key in retired(&old.busy, &next.busy) {
            if !self.claims.busy.contains(key) {
                self.busy.remove(key);
            }
        }
        for key in retired(&old.native, &next.native) {
            self.native_costs.remove(key);
            self.native_inputs.remove(key);
            self.native_sources.remove(key);
        }
        for key in retired(&old.primitives, &next.primitives) {
            self.cache.remove(key);
        }
        for key in retired(&old.evaluations, &next.evaluations) {
            self.evaluations.remove(key);
        }
    }
}
