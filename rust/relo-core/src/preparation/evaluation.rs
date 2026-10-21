//! Retained pure evaluation sites. Dependencies belong to the actual caller
//! environment, including slot fills and keyed repetition instances. Only a
//! committed Stage can supply a reuse baseline; failed candidates retain none.
use super::{Environment, ReadContext, States, read_shared, serialized_bytes};
use crate::language::{self, CompiledExpression};
use serde_json::Value;
use std::sync::Arc;

#[derive(Debug, Clone)]
pub(super) struct Read {
    pub name: String,
    pub path: Vec<Value>,
    pub value: Value,
    pub state_owner: Option<String>,
}
impl Read {
    pub fn source(&self) -> Option<super::dependencies::Source> {
        use super::dependencies::Source;
        if let Some(owner) = &self.state_owner {
            return Some(Source::State(owner.clone(), self.name.clone()));
        }
        let field = self.path.first().and_then(Value::as_str).map(str::to_owned);
        match self.name.as_str() {
            "data" => Some(Source::Data(field)),
            "host" => Some(Source::Host(field)),
            _ => None,
        }
    }
    pub fn global_matches(&self, states: &States, data: &Value, host: &Value) -> bool {
        self.state_matches(states, states) && self.data_matches(data) && self.host_matches(host)
    }

    pub fn data_matches(&self, data: &Value) -> bool {
        if self.name != "data" {
            return true;
        }
        let mut value = data;
        for key in &self.path {
            let Ok(selected) = language::access(value, key) else {
                return false;
            };
            value = selected;
        }
        super::equality::value(value, &self.value)
    }
    pub fn host_matches(&self, host: &Value) -> bool {
        if self.name != "host" {
            return true;
        }
        let mut value = host;
        for key in &self.path {
            let Ok(selected) = language::access(value, key) else {
                return false;
            };
            value = selected;
        }
        super::equality::value(value, &self.value)
    }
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
        super::equality::value(value, &self.value)
    }
    fn matches(&self, env: &Environment, context: ReadContext<'_>) -> bool {
        let owner = env.scopes.iter().rev().find(|scope| {
            context
                .states
                .get(*scope)
                .is_some_and(|state| state.contains_key(&self.name))
        });
        if owner != self.state_owner.as_ref() {
            return false;
        }
        let Ok(root) = read_shared(env, &self.name, context) else {
            return false;
        };
        let mut value = root.as_ref();
        for key in &self.path {
            let Ok(selected) = language::access(value, key) else {
                return false;
            };
            value = selected;
        }
        super::equality::value(value, &self.value)
    }
}
#[derive(Debug)]
pub(super) struct Evaluation {
    pub expression: CompiledExpression,
    pub reads: Vec<Read>,
    pub result: Value,
    pub work: usize,
    bytes: usize,
}
impl Evaluation {
    pub fn new(
        expression: CompiledExpression,
        reads: Vec<Read>,
        result: Value,
        work: usize,
    ) -> Self {
        let bytes = expression.bytes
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
        expression: &CompiledExpression,
        env: &Environment,
        context: ReadContext<'_>,
    ) -> bool {
        self.expression.same_ast(expression)
            && self.reads.iter().all(|read| read.matches(env, context))
    }
}
#[derive(Debug, Clone, Default)]
pub(super) struct Evaluations {
    sites: imbl::HashMap<(String, String), Arc<Evaluation>>,
    bytes: usize,
}
impl Evaluations {
    pub fn get(&self, instance: &str, binding: &str) -> Option<Arc<Evaluation>> {
        self.sites.get(&(instance.into(), binding.into())).cloned()
    }
    pub fn insert(&mut self, key: (String, String), value: Arc<Evaluation>) -> bool {
        self.remove(&key);
        let bytes = key.0.len() + key.1.len() + value.bytes;
        if self.sites.len() >= 8192 || self.bytes.saturating_add(bytes) > 4 * 1024 * 1024 {
            return false;
        }
        self.bytes += bytes;
        self.sites.insert(key, value);
        true
    }
    pub fn remove(&mut self, key: &(String, String)) {
        if let Some(value) = self.sites.remove(key) {
            self.bytes = self
                .bytes
                .saturating_sub(key.0.len() + key.1.len() + value.bytes);
        }
    }
}
