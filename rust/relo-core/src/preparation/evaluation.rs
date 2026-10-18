//! Retained pure evaluation sites. Dependencies belong to the actual caller
//! environment, including slot fills and keyed repetition instances. Only a
//! committed Stage can supply a reuse baseline; failed candidates retain none.
use super::{Environment, States, read_shared, serialized_bytes};
use crate::language::{self, Expr};
use serde_json::{Map, Value};
use std::{collections::BTreeMap, sync::Arc};

#[derive(Debug, Clone)]
pub(super) struct Read {
    pub name: String,
    pub path: Vec<Value>,
    pub value: Value,
    pub state_owner: Option<String>,
}
impl Read {
    pub fn state_matches(&self, states: &States, old: &States) -> bool {
        let Some(owner) = &self.state_owner else {
            return true;
        };
        let Some(root) = states
            .get(owner)
            .or_else(|| old.get(owner))
            .and_then(|scope| scope.get(&self.name))
        else {
            return false;
        };
        let mut value = root;
        for key in &self.path {
            let Ok(selected) = language::access(value, key) else {
                return false;
            };
            value = selected;
        }
        value == &self.value
    }
    fn matches(&self, env: &Environment, states: &States, host: &Map<String, Value>) -> bool {
        let owner = env.scopes.iter().rev().find(|scope| {
            states
                .get(*scope)
                .is_some_and(|state| state.contains_key(&self.name))
        });
        if owner != self.state_owner.as_ref() {
            return false;
        }
        let Ok(root) = read_shared(env, &self.name, states, host) else {
            return false;
        };
        let mut value = root.as_ref();
        for key in &self.path {
            let Ok(selected) = language::access(value, key) else {
                return false;
            };
            value = selected;
        }
        value == &self.value
    }
}
#[derive(Debug)]
pub(super) struct Evaluation {
    pub expression: Expr,
    pub reads: Vec<Read>,
    pub result: Value,
    pub work: usize,
    bytes: usize,
}
impl Evaluation {
    pub fn new(expression: Expr, reads: Vec<Read>, result: Value, work: usize) -> Self {
        let bytes = serialized_bytes(&expression)
            + serialized_bytes(&result)
            + reads
                .iter()
                .map(|read| {
                    read.name.len()
                        + serialized_bytes(&read.path)
                        + serialized_bytes(&read.value)
                        + 64
                })
                .sum::<usize>();
        Self {
            expression,
            reads,
            result,
            work,
            bytes,
        }
    }
    pub fn matches(
        &self,
        expression: &Expr,
        env: &Environment,
        states: &States,
        host: &Map<String, Value>,
    ) -> bool {
        self.expression == *expression
            && self
                .reads
                .iter()
                .all(|read| read.matches(env, states, host))
    }
}
#[derive(Debug, Clone, Default)]
pub(super) struct Evaluations {
    sites: BTreeMap<(String, String), Arc<Evaluation>>,
    bytes: usize,
}
impl Evaluations {
    pub fn get(&self, instance: &str, binding: &str) -> Option<Arc<Evaluation>> {
        self.sites.get(&(instance.into(), binding.into())).cloned()
    }
    pub fn insert(&mut self, key: (String, String), value: Arc<Evaluation>) {
        if self.sites.contains_key(&key) {
            return;
        }
        let bytes = key.0.len() + key.1.len() + value.bytes;
        if self.sites.len() < 8192 && self.bytes.saturating_add(bytes) <= 4 * 1024 * 1024 {
            self.bytes += bytes;
            self.sites.insert(key, value);
        }
    }
    pub fn retain_subtree(&mut self, prior: &Self, prefix: &str) {
        for (key, value) in prior
            .sites
            .range((prefix.into(), String::new())..)
            .take_while(|(key, _)| key.0.starts_with(prefix))
        {
            self.insert(key.clone(), value.clone());
        }
    }
    pub fn state_reads(&self, prefix: &str) -> Vec<Read> {
        self.sites
            .range((prefix.into(), String::new())..)
            .take_while(|(key, _)| key.0.starts_with(prefix))
            .flat_map(|(_, value)| {
                value
                    .reads
                    .iter()
                    .filter(|read| read.state_owner.is_some())
                    .cloned()
            })
            .collect()
    }
}
