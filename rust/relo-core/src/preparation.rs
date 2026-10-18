use crate::{
    contracts::validate_classes,
    document::{CompiledDocument, Element, Registrations, STRUCTURAL},
    error,
    icon::IconCommand,
    invalid,
    language::{self, Budget, Expr, Result, boolean, numeric, record, string},
    primitives::{PropValue, Theme, validate_builtin},
};
use serde::{Deserialize, Serialize};
use serde_json::{Map, Value, json};
use std::{collections::BTreeMap, sync::Arc};
mod cache;
mod evaluation;

pub type States = BTreeMap<String, Map<String, Value>>;
/// Preparation work for one accepted stage. These counts are diagnostics, not
/// resource limits: cached expansions still charge their original logical work.
#[derive(Debug, Clone, Copy, Default, Serialize, PartialEq, Eq)]
pub struct PreparationWork {
    pub visited_elements: usize,
    pub primitive_reuses: usize,
    pub component_reuses: usize,
    pub expression_evaluations: usize,
    pub expression_reuses: usize,
    pub charged_instances: usize,
    pub charged_expression_work: usize,
}
#[derive(Debug, Clone, Deserialize, PartialEq)]
pub struct RenderNode {
    pub id: String,
    #[serde(rename = "type")]
    pub tag: String,
    pub props: Map<String, Value>,
    pub classes: String,
    pub shown: bool,
    /// Immutable branches can be shared by committed graphs and expansion caches.
    pub children: Arc<[RenderNode]>,
    pub r#ref: Option<String>,
    pub theme: Theme,
    pub presentation_anchor: Option<String>,
    pub label_target: Option<String>,
    pub geometry: Option<Vec<IconCommand>>,
    #[serde(default)]
    pub observed_events: Vec<String>,
}
// One field list serves the canonical graph, compact host transport and exact
// retained-value counting. Keep field order stable for direct binding consumers.
#[derive(Serialize, PartialEq)]
struct NodeFields<'a, T, C> {
    id: &'a str,
    #[serde(rename = "type")]
    tag: &'a str,
    props: &'a Map<String, Value>,
    classes: &'a str,
    shown: bool,
    children: C,
    r#ref: &'a Option<String>,
    theme: T,
    presentation_anchor: &'a Option<String>,
    label_target: &'a Option<String>,
    geometry: &'a Option<Vec<IconCommand>>,
    observed_events: &'a Vec<String>,
}
impl RenderNode {
    fn fields<T, C>(&self, theme: T, children: C) -> NodeFields<'_, T, C> {
        NodeFields {
            id: &self.id,
            tag: &self.tag,
            props: &self.props,
            classes: &self.classes,
            shown: self.shown,
            children,
            r#ref: &self.r#ref,
            theme,
            presentation_anchor: &self.presentation_anchor,
            label_target: &self.label_target,
            geometry: &self.geometry,
            observed_events: &self.observed_events,
        }
    }
}
impl Serialize for RenderNode {
    fn serialize<S: serde::Serializer>(
        &self,
        serializer: S,
    ) -> std::result::Result<S::Ok, S::Error> {
        self.fields(&self.theme, &self.children)
            .serialize(serializer)
    }
}
#[derive(Debug, Clone, Default, PartialEq)]
pub struct Environment {
    pub values: Arc<Map<String, Value>>,
    /// Loop bindings share the base props/data and any enclosing item values.
    /// Adding an item must not copy an entire calendar page or feed per row.
    pub iteration_values: Arc<BTreeMap<String, Arc<Value>>>,
    pub scopes: Vec<String>,
    pub boundary: String,
    pub ref_scope: String,
    pub parent_ref_scope: Option<String>,
    pub theme: Theme,
    pub grid_columns: Option<Value>,
}
impl Environment {
    pub(crate) fn value(&self, name: &str) -> Option<&Value> {
        self.iteration_values
            .get(name)
            .map(Arc::as_ref)
            .or_else(|| self.values.get(name))
    }
}
#[derive(Debug, Clone)]
pub struct Target {
    pub site: u32,
    pub env: Environment,
}
#[derive(Debug, Clone)]
pub struct Boundary {
    pub caller: Option<String>,
    pub root: bool,
}
#[derive(Debug, Clone)]
struct Fill<'a> {
    // Fills live only during preparation. Borrow the immutable document AST
    // rather than cloning whole caller-authored screens for each template.
    children: Arc<Vec<&'a Element>>,
    env: Environment,
    inherited: Arc<BTreeMap<String, Fill<'a>>>,
}
impl Fill<'_> {
    fn identity(&self) -> cache::FillIdentity {
        cache::FillIdentity {
            sites: self.children.iter().map(|child| child.site).collect(),
            env: self.env.clone(),
            inherited: self
                .inherited
                .iter()
                .map(|(name, fill)| (name.clone(), fill.identity()))
                .collect(),
        }
    }
}
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct NativeSource {
    pub location: String,
    pub attributes: BTreeMap<String, crate::document::SourceSpan>,
}
#[derive(Debug, Clone)]
pub struct Stage {
    pub graph: RenderNode,
    pub states: States,
    pub targets: BTreeMap<String, Arc<Target>>,
    pub boundaries: BTreeMap<String, Boundary>,
    pub refs: BTreeMap<String, String>,
    pub busy: BTreeMap<(String, String), String>,
    pub native_inputs: BTreeMap<String, BTreeMap<String, PropValue>>,
    pub native_sources: BTreeMap<String, NativeSource>,
    pub work: PreparationWork,
    // Graph and native inputs/sources are immutable for the life of a stage.
    // Runtime writes only states, whose current size is counted on every check.
    serialized_payload_bytes: usize,
    cache: cache::Cache,
    components: cache::Components,
    evaluations: evaluation::Evaluations,
}
pub(crate) fn serialized_bytes(value: &impl Serialize) -> usize {
    struct Counter(usize);
    impl std::io::Write for Counter {
        fn write(&mut self, bytes: &[u8]) -> std::io::Result<usize> {
            self.0 = self.0.saturating_add(bytes.len());
            Ok(bytes.len())
        }
        fn flush(&mut self) -> std::io::Result<()> {
            Ok(())
        }
    }
    let mut counter = Counter(0);
    serde_json::to_writer(&mut counter, value).map_or(usize::MAX, |_| counter.0)
}
fn graph_bytes(graph: &RenderNode) -> usize {
    fn count(node: &RenderNode, themes: &mut Vec<(Theme, usize)>) -> usize {
        let theme_bytes =
            if let Some((_, bytes)) = themes.iter().find(|(theme, _)| theme == &node.theme) {
                *bytes
            } else {
                let bytes = serialized_bytes(&node.theme);
                if themes.len() < 64 {
                    themes.push((node.theme.clone(), bytes));
                }
                bytes
            };
        // Count each distinct theme once, but charge its full size on every
        // node. Replace the null theme (four bytes) and fill the empty [] list.
        let own = serialized_bytes(&node.fields((), &[] as &[RenderNode]));
        node.children
            .iter()
            .fold(
                own.saturating_sub(4).saturating_add(theme_bytes),
                |bytes, child| bytes.saturating_add(count(child, themes)),
            )
            .saturating_add(node.children.len().saturating_sub(1))
    }
    count(graph, &mut vec![])
}
impl Stage {
    pub fn retained_bytes(&self) -> usize {
        self.states.values().map(serialized_bytes).sum::<usize>() + self.serialized_payload_bytes
    }
    pub fn public_value(&self) -> Value {
        json!({"graph":self.graph,"native_inputs":self.native_inputs,"native_sources":self.native_sources})
    }
    /// Internal host transport: send each scoped theme once rather than once per node.
    /// The native public graph and retained-value accounting remain unchanged.
    pub fn compact_value(&self) -> Value {
        self.compact_update(None)
    }
    /// References only nodes from the committed stage; rejected candidates never
    /// become a transport baseline. Native prop inputs are part of reuse checks.
    fn compact_update(&self, previous: Option<&Stage>) -> Value {
        let mut reusable = std::collections::BTreeSet::new();
        if let Some(previous) = previous {
            fn collect<'a>(node: &'a RenderNode, nodes: &mut BTreeMap<&'a str, &'a RenderNode>) {
                nodes.insert(&node.id, node);
                for child in node.children.iter() {
                    collect(child, nodes);
                }
            }
            fn mark<'a>(
                node: &'a RenderNode,
                old: &BTreeMap<&str, &RenderNode>,
                stage: &Stage,
                previous: &Stage,
                same_native_inputs: bool,
                reusable: &mut std::collections::BTreeSet<&'a str>,
            ) -> bool {
                let prior = old.get(node.id.as_str());
                let same_node = prior.is_some_and(|old| {
                    node.fields(&node.theme, ()) == old.fields(&old.theme, ())
                        && stage.native_inputs.get(&node.id) == previous.native_inputs.get(&node.id)
                });
                // Shared immutable children need no recursive comparison when
                // native inputs also match. Otherwise still inspect descendants:
                // equal render values alone do not establish equal prop origins.
                if same_node
                    && same_native_inputs
                    && Arc::ptr_eq(&node.children, &prior.unwrap().children)
                {
                    reusable.insert(&node.id);
                    return true;
                }
                let mut same_children = true;
                for child in node.children.iter() {
                    same_children &=
                        mark(child, old, stage, previous, same_native_inputs, reusable);
                }
                let same = same_node
                    && same_children
                    && prior.is_some_and(|old| {
                        node.children.len() == old.children.len()
                            && node
                                .children
                                .iter()
                                .zip(old.children.iter())
                                .all(|(child, prior)| child.id == prior.id)
                    });
                if same {
                    reusable.insert(&node.id);
                }
                same
            }
            let mut old = BTreeMap::new();
            collect(&previous.graph, &mut old);
            mark(
                &self.graph,
                &old,
                self,
                previous,
                self.native_inputs == previous.native_inputs,
                &mut reusable,
            );
        }
        fn node_value(
            node: &RenderNode,
            themes: &mut Vec<Theme>,
            reusable: &std::collections::BTreeSet<&str>,
        ) -> Value {
            if reusable.contains(node.id.as_str()) {
                return json!({"reuse": node.id});
            }
            let index = themes
                .iter()
                .position(|theme| theme == &node.theme)
                .unwrap_or_else(|| {
                    themes.push(node.theme.clone());
                    themes.len() - 1
                });
            let children: Vec<_> = node
                .children
                .iter()
                .map(|node| node_value(node, themes, reusable))
                .collect();
            serde_json::to_value(node.fields(index, children)).expect("validated graph values")
        }
        let mut themes = vec![];
        let graph = node_value(&self.graph, &mut themes, &reusable);
        let mut value = json!({"themes":themes,"native_inputs":self.native_inputs,"native_sources":self.native_sources});
        value["graph"] = graph;
        value
    }
}
pub fn read(
    env: &Environment,
    name: &str,
    states: &States,
    host: &Map<String, Value>,
) -> Result<Value> {
    read_shared(env, name, states, host).map(std::borrow::Cow::into_owned)
}
pub fn read_shared<'a>(
    env: &'a Environment,
    name: &str,
    states: &'a States,
    host: &'a Map<String, Value>,
) -> Result<std::borrow::Cow<'a, Value>> {
    use std::borrow::Cow;
    if name == "host" {
        return Ok(Cow::Owned(Value::Object(host.clone())));
    }
    for id in env.scopes.iter().rev() {
        if let Some(value) = states.get(id).and_then(|state| state.get(name)) {
            return Ok(Cow::Borrowed(value));
        }
    }
    env.value(name)
        .map(Cow::Borrowed)
        .ok_or_else(|| error("expressionError", "Unbound identifier"))
}
pub fn prepare(
    document: &CompiledDocument,
    data: &Map<String, Value>,
    old: &States,
    registrations: &Registrations,
    host: &Map<String, Value>,
) -> Result<Stage> {
    prepare_cached(document, data, old, registrations, host, None)
}
fn prepare_cached(
    document: &CompiledDocument,
    data: &Map<String, Value>,
    old: &States,
    registrations: &Registrations,
    host: &Map<String, Value>,
    prior: Option<&Stage>,
) -> Result<Stage> {
    let mut builder = Builder {
        document,
        old,
        registrations,
        host,
        budget: Budget::default(),
        states: BTreeMap::new(),
        targets: BTreeMap::new(),
        boundaries: BTreeMap::from([(
            "root".into(),
            Boundary {
                caller: None,
                root: true,
            },
        )]),
        refs: BTreeMap::new(),
        busy: BTreeMap::new(),
        native_inputs: BTreeMap::new(),
        native_sources: BTreeMap::new(),
        count: 0,
        icon_segments: 0,
        icon_bytes: 0,
        prior,
        cache: cache::Cache::default(),
        components: cache::Components::default(),
        evaluations: evaluation::Evaluations::default(),
        evaluation_instance: String::new(),
        host_snapshot: Arc::new(host.clone()),
        host_reads: Default::default(),
        work: PreparationWork::default(),
    };
    let env = Environment {
        values: Arc::new(Map::from_iter([(
            "data".into(),
            Value::Object(data.clone()),
        )])),
        boundary: "root".into(),
        ref_scope: "root".into(),
        ..Default::default()
    };
    let mut roots = builder.expand(&document.root, &env, "root", &BTreeMap::new(), "")?;
    if roots.len() != 1 {
        return Err(invalid("Document root must render exactly one node"));
    }
    let graph = roots.remove(0);
    let graph = builder.anchors(&graph)?.unwrap_or(graph);
    let serialized_payload_bytes = graph_bytes(&graph)
        + serialized_bytes(&builder.native_inputs)
        + serialized_bytes(&builder.native_sources);
    let stage = Stage {
        graph,
        states: builder.states,
        targets: builder.targets,
        boundaries: builder.boundaries,
        refs: builder.refs,
        busy: builder.busy,
        native_inputs: builder.native_inputs,
        native_sources: builder.native_sources,
        work: PreparationWork {
            charged_instances: builder.count,
            charged_expression_work: builder.budget.spent_work(),
            ..builder.work
        },
        serialized_payload_bytes,
        cache: builder.cache,
        components: builder.components,
        evaluations: builder.evaluations,
    };
    if stage.retained_bytes() + serialized_bytes(data) > 8 * 1024 * 1024 {
        return Err(error("limitExceeded", "Retained value limit"));
    }
    Ok(stage)
}
struct Builder<'a> {
    document: &'a CompiledDocument,
    old: &'a States,
    registrations: &'a Registrations,
    host: &'a Map<String, Value>,
    budget: Budget,
    states: States,
    targets: BTreeMap<String, Arc<Target>>,
    boundaries: BTreeMap<String, Boundary>,
    refs: BTreeMap<String, String>,
    busy: BTreeMap<(String, String), String>,
    native_inputs: BTreeMap<String, BTreeMap<String, PropValue>>,
    native_sources: BTreeMap<String, NativeSource>,
    count: usize,
    icon_segments: usize,
    icon_bytes: usize,
    prior: Option<&'a Stage>,
    cache: cache::Cache,
    components: cache::Components,
    evaluations: evaluation::Evaluations,
    host_snapshot: Arc<Map<String, Value>>,
    host_reads: std::cell::Cell<usize>,
    work: PreparationWork,
    evaluation_instance: String,
}
impl<'a> Builder<'a> {
    fn eval(&mut self, binding: &str, expr: &Expr, env: &Environment) -> Result<Value> {
        let key = (self.evaluation_instance.clone(), binding.to_owned());
        if let Some(prior) = self
            .prior
            .and_then(|stage| stage.evaluations.get(&key.0, &key.1))
            .filter(|prior| prior.matches(expr, env, &self.states, self.host))
        {
            self.budget.tick(prior.work)?;
            self.work.expression_reuses += 1;
            if prior.reads.iter().any(|read| read.name == "host") {
                self.host_reads.set(self.host_reads.get() + 1);
            }
            let value = prior.result.clone();
            self.evaluations.insert(key, prior);
            return Ok(value);
        }
        self.work.expression_evaluations += 1;
        let work = self.budget.spent_work();
        let reads = std::cell::RefCell::new(Vec::new());
        let states = &self.states;
        let host = self.host;
        let host_reads = &self.host_reads;
        let result = expr.eval_observed(
            &|name| {
                if name == "host" {
                    host_reads.set(host_reads.get() + 1);
                }
                read_shared(env, name, states, host)
            },
            &mut self.budget,
            &|name, path, value| {
                reads.borrow_mut().push(evaluation::Read {
                    name: name.into(),
                    path: path.to_vec(),
                    value: value.clone(),
                    state_owner: env
                        .scopes
                        .iter()
                        .rev()
                        .find(|scope| {
                            states
                                .get(*scope)
                                .is_some_and(|state| state.contains_key(name))
                        })
                        .cloned(),
                })
            },
        )?;
        self.evaluations.insert(
            key,
            Arc::new(evaluation::Evaluation::new(
                expr.clone(),
                reads.into_inner(),
                result.clone(),
                self.budget.spent_work() - work,
            )),
        );
        Ok(result)
    }
    fn expand(
        &mut self,
        e: &'a Element,
        outer: &Environment,
        parent: &str,
        fills: &BTreeMap<String, Fill<'a>>,
        extra_class: &str,
    ) -> Result<Vec<RenderNode>> {
        let previous = std::mem::replace(
            &mut self.evaluation_instance,
            format!("{parent}/{}", e.site),
        );
        let result = self.expand_element(e, outer, parent, fills, extra_class);
        self.evaluation_instance = previous;
        result
    }
    fn expand_element(
        &mut self,
        e: &'a Element,
        outer: &Environment,
        parent: &str,
        fills: &BTreeMap<String, Fill<'a>>,
        extra_class: &str,
    ) -> Result<Vec<RenderNode>> {
        self.work.visited_elements += 1;
        self.budget.tick(1)?;
        self.count += 1;
        if self.count > 10_000 {
            return Err(error("limitExceeded", "Instance limit"));
        }
        if e.tag == "Slot" {
            let content = fills.get(
                e.attributes
                    .get("name")
                    .map(String::as_str)
                    .unwrap_or("default"),
            );
            let children: std::borrow::Cow<'_, [&'a Element]> = match content {
                Some(content) => std::borrow::Cow::Borrowed(content.children.as_slice()),
                None => std::borrow::Cow::Owned(e.children.iter().collect()),
            };
            let mut env = content
                .map(|content| content.env.clone())
                .unwrap_or(outer.clone());
            env.theme = outer.theme.clone();
            env.grid_columns = outer.grid_columns.clone();
            let inherited = content
                .map(|content| content.inherited.as_ref())
                .unwrap_or(fills);
            let mut nodes = vec![];
            for child in children.iter() {
                nodes.extend(self.expand(
                    child,
                    &env,
                    &format!("{parent}/slot{}", e.site),
                    inherited,
                    "",
                )?);
            }
            return Ok(nodes);
        }
        if e.tag == "For" {
            let variable = &e.attributes["each"];
            if outer.value(variable).is_some()
                || outer.scopes.iter().any(|scope| {
                    self.states
                        .get(scope)
                        .is_some_and(|state| state.contains_key(variable))
                })
            {
                return Err(invalid("Item variable shadows scope"));
            }
            let values = self.eval("in", &e.expressions["in"], outer)?;
            let items = values.as_array().ok_or_else(|| invalid("Expected list"))?;
            if items.len() > 10_000 {
                return Err(error("limitExceeded", "List item limit"));
            }
            let mut seen = std::collections::BTreeSet::new();
            let mut nodes = vec![];
            for (index, item) in items.iter().enumerate() {
                let mut env = outer.clone();
                Arc::make_mut(&mut env.iteration_values)
                    .insert(variable.clone(), Arc::new(item.clone()));
                let key = key(&self.eval(&format!("key/{index}"), &e.expressions["key"], &env)?)?;
                if !seen.insert(key.clone()) {
                    return Err(invalid("Duplicate repetition key"));
                }
                env.ref_scope = format!("{}/for{}/{key}", outer.ref_scope, e.site);
                for child in &e.children {
                    nodes.extend(self.expand(
                        child,
                        &env,
                        &format!("{parent}/for{}/{key}", e.site),
                        fills,
                        "",
                    )?);
                }
            }
            return Ok(nodes);
        }
        if STRUCTURAL.contains(&e.tag.as_str()) {
            return Err(invalid("Unexpected structural node"));
        }
        if let Some(expr) = e.expressions.get("if")
            && !boolean(&self.eval("if", expr, outer)?)?
        {
            return Ok(vec![]);
        }
        let explicit = if let Some(expr) = e.expressions.get("bind-key") {
            key(&self.eval("bind-key", expr, outer)?)?
        } else if let Some(value) = e.attributes.get("key") {
            key(&Value::String(value.clone()))?
        } else {
            String::new()
        };
        let id = format!("{parent}/{}:{}:{explicit}", e.site, e.tag);
        let mut env = outer.clone();
        if let Some(initializer) = e.expressions.get("state") {
            let value = if let Some(old) = self.old.get(&id) {
                old.clone()
            } else {
                record(&self.eval("state", initializer, outer)?)?.clone()
            };
            for field in value.keys() {
                language::local_name(field)?;
                if outer.value(field).is_some()
                    || outer.scopes.iter().any(|scope| {
                        self.states
                            .get(scope)
                            .is_some_and(|state| state.contains_key(field))
                    })
                {
                    return Err(invalid("State shadows scope"));
                }
            }
            self.states.insert(id.clone(), value);
            env.scopes.push(id.clone());
        }
        self.targets.insert(
            id.clone(),
            Arc::new(Target {
                site: e.site,
                env: env.clone(),
            }),
        );
        for (event, handler) in &e.handlers {
            if let Some(field) = &handler.busy {
                let owner = env
                    .scopes
                    .iter()
                    .rev()
                    .find(|scope| {
                        self.states
                            .get(*scope)
                            .is_some_and(|state| state.contains_key(field))
                    })
                    .ok_or_else(|| invalid("Missing busy field"))?;
                boolean(&self.states[owner][field])?;
                if !self.old.contains_key(owner) && self.states[owner][field] != Value::Bool(false)
                {
                    return Err(invalid("Busy must initialize false"));
                }
                if self
                    .busy
                    .insert((owner.clone(), field.clone()), format!("{id}/{event}"))
                    .is_some()
                {
                    return Err(invalid("Busy field has multiple owners"));
                }
            }
        }
        let shown = match e.expressions.get("show") {
            Some(expr) => boolean(&self.eval("show", expr, &env)?)?,
            None => true,
        };
        let classes = match e.expressions.get("bind-class") {
            Some(expr) => string(&self.eval("bind-class", expr, &env)?)?.to_owned(),
            None => e.attributes.get("class").cloned().unwrap_or_default(),
        };
        let classes = [classes, extra_class.into()]
            .into_iter()
            .filter(|value| !value.trim().is_empty())
            .collect::<Vec<_>>()
            .join(" ");
        let mut props = BTreeMap::new();
        for (attribute, value) in &e.attributes {
            if attribute.starts_with("on-")
                || [
                    "if",
                    "show",
                    "state",
                    "key",
                    "bind-key",
                    "class",
                    "bind-class",
                    "model",
                    "ref",
                ]
                .contains(&attribute.as_str())
            {
                continue;
            }
            let name = attribute.strip_prefix("bind-").unwrap_or(attribute);
            let literal = !attribute.starts_with("bind-");
            let value = if literal {
                Value::String(value.clone())
            } else {
                self.eval(attribute, &e.expressions[attribute], &env)?
            };
            props.insert(name.into(), PropValue { value, literal });
        }
        if let Some(model) = e.attributes.get("model") {
            props.insert(
                "value".into(),
                PropValue {
                    value: self.eval("model", &language::expression(model)?, &env)?,
                    literal: false,
                },
            );
        }
        if let Some(definition) = self.document.definitions.get(&e.tag) {
            let mut resolved = Map::new();
            for (name, default) in &definition.props {
                let value = if let Some(prop) = props.get(name) {
                    prop.value.clone()
                } else if let Some(expr) = default {
                    expr.eval(&|_| Err(invalid("Nonconstant default")), &mut self.budget)?
                } else {
                    return Err(invalid("Missing template prop"));
                };
                resolved.insert(name.clone(), value);
            }
            self.boundaries.insert(
                id.clone(),
                Boundary {
                    caller: Some(id.clone()),
                    root: parent == "root",
                },
            );
            let child_env = Environment {
                values: Arc::new(Map::from_iter([("props".into(), Value::Object(resolved))])),
                boundary: id.clone(),
                ref_scope: id.clone(),
                parent_ref_scope: Some(env.ref_scope.clone()),
                theme: env.theme.clone(),
                grid_columns: env.grid_columns.clone(),
                ..Default::default()
            };
            let mut supplied = BTreeMap::new();
            for child in e.children.iter().filter(|child| child.tag == "Fill") {
                supplied.insert(
                    child.attributes["slot"].clone(),
                    Fill {
                        children: Arc::new(child.children.iter().collect()),
                        env: env.clone(),
                        inherited: Arc::new(fills.clone()),
                    },
                );
            }
            let default = e
                .children
                .iter()
                .filter(|child| child.tag != "Fill")
                .collect::<Vec<_>>();
            if !default.is_empty() {
                supplied.insert(
                    "default".into(),
                    Fill {
                        children: Arc::new(default),
                        env: env.clone(),
                        inherited: Arc::new(fills.clone()),
                    },
                );
            }
            let prefix = format!("{id}/");
            let fill_identity = supplied
                .iter()
                .map(|(name, fill)| (name.clone(), fill.identity()))
                .collect::<BTreeMap<_, _>>();
            let cached = {
                self.prior
                    .and_then(|prior| prior.components.get(&id))
                    .filter(|cached| {
                        cached.env == child_env
                            && cached.classes == classes
                            && cached.fills == fill_identity
                            && cached
                                .state_reads
                                .iter()
                                .all(|read| read.state_matches(&self.states, self.old))
                            && cached
                                .host
                                .as_ref()
                                .is_none_or(|host| host.as_ref() == self.host)
                            && cached
                                .states
                                .iter()
                                .all(|(scope, state)| self.old.get(scope) == Some(state))
                    })
            };
            let work = self.budget.spent_work();
            let count = self.count;
            let segments = self.icon_segments;
            let icon_bytes = self.icon_bytes;
            let host_reads = self.host_reads.get();
            let mut rendered = if let Some(cached) = cached {
                self.work.component_reuses += 1;
                // Propagate a nested hit's dependency to any enclosing snapshot.
                if cached.host.is_some() {
                    self.host_reads.set(self.host_reads.get() + 1);
                }
                self.budget.tick(cached.work)?;
                self.count += cached.count;
                self.icon_segments += cached.icon_segments;
                self.icon_bytes += cached.icon_bytes;
                if self.count > 10_000 || self.icon_segments > 16384 || self.icon_bytes > 524288 {
                    return Err(error("limitExceeded", "Cached expansion limit"));
                }
                self.states.extend(cached.states.clone());
                self.targets.extend(cached.targets.clone());
                self.boundaries.extend(cached.boundaries.clone());
                self.busy.extend(cached.busy.clone());
                self.native_inputs.extend(cached.native_inputs.clone());
                self.native_sources.extend(cached.native_sources.clone());
                for (name, target) in &cached.refs {
                    if self.refs.insert(name.clone(), target.clone()).is_some() {
                        return Err(invalid("Duplicate ref"));
                    }
                }
                if let Some(prior) = self.prior {
                    self.evaluations.retain_subtree(&prior.evaluations, &prefix);
                    for (key, value) in prior.components.descendants(&prefix) {
                        self.components.insert(key.clone(), value.clone());
                    }
                    for (key, value) in prior.cache.descendants(&prefix) {
                        self.cache.insert(key.clone(), value.clone());
                    }
                }
                self.components.insert(id.clone(), cached.clone());
                cached.rendered.clone()
            } else {
                let rendered = self.expand(
                    &definition.root,
                    &child_env,
                    &format!("{id}/component"),
                    &supplied,
                    &classes,
                )?;
                if self.count - count >= 8 {
                    let snapshot = cache::Expansion::capture(
                        self,
                        &prefix,
                        child_env,
                        fill_identity,
                        classes.clone(),
                        rendered.clone(),
                        cache::ExpansionWork {
                            work: self.budget.spent_work() - work,
                            count: self.count - count,
                            icon_segments: self.icon_segments - segments,
                            icon_bytes: self.icon_bytes - icon_bytes,
                            reads_host: self.host_reads.get() != host_reads,
                        },
                    );
                    self.components.insert(id.clone(), Arc::new(snapshot));
                }
                rendered
            };
            for node in &mut rendered {
                node.shown = shown && node.shown;
            }
            if let Some(name) = e.attributes.get("ref") {
                if rendered.len() != 1 {
                    return Err(invalid("Template ref requires one native root"));
                }
                self.add_ref(&env.ref_scope, name, &rendered[0].id)?;
            }
            return Ok(rendered);
        }
        let native = self.registrations.components.get(&e.tag);
        if native.is_some() {
            self.native_inputs.insert(id.clone(), props.clone());
            self.native_sources.insert(
                id.clone(),
                NativeSource {
                    location: e.location.clone(),
                    attributes: e.attribute_spans.clone(),
                },
            );
        }
        if e.tag == "Grid" && !props.contains_key("columns") {
            props.insert(
                "columns".into(),
                PropValue {
                    value: env.grid_columns.clone().unwrap_or(json!(1)),
                    literal: false,
                },
            );
        }
        let cached = self.prior.and_then(|prior| prior.cache.get(&id));
        let same_inputs = cached.as_ref().is_some_and(|cached| cached.inputs == props);
        let values = if same_inputs {
            cached.as_ref().unwrap().values.clone()
        } else if native.is_some() {
            props
                .iter()
                .map(|(key, prop)| (key.clone(), prop.value.clone()))
                .collect()
        } else {
            validate_builtin(&e.tag, &props).map_err(|mut error| {
                error.location = Some(e.location.clone());
                error
            })?
        };
        if values.get("semantics").and_then(Value::as_str) == Some("table") {
            env.grid_columns = Some(values.get("columns").cloned().unwrap_or(json!(3)));
        }
        let inherited_theme = env.theme.clone();
        if e.tag == "Theme"
            && same_inputs
            && cached
                .as_ref()
                .is_some_and(|cached| cached.inherited_theme == env.theme)
        {
            env.theme = cached.as_ref().unwrap().theme.clone();
        } else if e.tag == "Theme" {
            env.theme = env.theme.merging(record(&values["tokens"])?)?;
            if let Some(policy) = values.get("motion") {
                let next = serde_json::from_value(policy.clone())
                    .map_err(|_| invalid("Invalid motion policy"))?;
                env.theme.motion = env.theme.motion.restricting(next);
            }
        }
        let source_classes = classes;
        let same_classes = cached.as_ref().is_some_and(|cached| {
            cached.source_classes == source_classes && cached.theme == env.theme
        });
        let classes = if same_classes {
            cached.as_ref().unwrap().classes.clone()
        } else {
            env.theme.validate_tokens(&source_classes)?;
            let classes = env.theme.expand(
                &source_classes,
                [
                    "Pressable",
                    "Button",
                    "TextField",
                    "TextArea",
                    "Toggle",
                    "Checkable",
                    "Range",
                    "Split",
                ]
                .contains(&e.tag.as_str()),
            )?;
            env.theme.validate_tokens(&classes)?;
            validate_classes(&classes, &e.tag)?;
            classes
        };
        if let Some(name) = e.attributes.get("ref") {
            self.add_ref(&env.ref_scope, name, &id)?;
        }
        let mut children = vec![];
        if e.tag == "List" {
            let item = &e.children[0];
            let variable = &item.attributes["name"];
            if env.value(variable).is_some()
                || env.scopes.iter().any(|scope| {
                    self.states
                        .get(scope)
                        .is_some_and(|state| state.contains_key(variable))
                })
            {
                return Err(invalid("Item variable shadows scope"));
            }
            let entries = values["items"]
                .as_array()
                .ok_or_else(|| invalid("Expected list"))?;
            if entries.len() > 10_000 {
                return Err(error("limitExceeded", "List item limit"));
            }
            if entries.is_empty() {
                if let Some(empty) = e.children.get(1) {
                    for child in &empty.children {
                        children.extend(self.expand(
                            child,
                            &env,
                            &format!("{id}/empty"),
                            fills,
                            "",
                        )?);
                    }
                }
            } else {
                let mut seen = std::collections::BTreeSet::new();
                for (index, value) in entries.iter().enumerate() {
                    let mut item_env = env.clone();
                    Arc::make_mut(&mut item_env.iteration_values)
                        .insert(variable.clone(), Arc::new(value.clone()));
                    let key = key(&self.eval(
                        &format!("item-key/{index}"),
                        &item.expressions["key"],
                        &item_env,
                    )?)?;
                    if !seen.insert(key.clone()) {
                        return Err(invalid("Duplicate list key"));
                    }
                    item_env.ref_scope = format!("{}/list{}/{key}", env.ref_scope, e.site);
                    children.extend(self.expand(
                        &item.children[0],
                        &item_env,
                        &format!("{id}/item/{key}"),
                        fills,
                        "",
                    )?);
                }
            }
        } else {
            for child in &e.children {
                children.extend(self.expand(child, &env, &id, fills, "")?);
            }
        }
        if e.tag == "View" && children.len() > 1
            || [
                "Scroll",
                "Theme",
                "Direction",
                "Popup",
                "Checkable",
                "Gesture",
            ]
            .contains(&e.tag.as_str())
                && children.len() != 1
            || e.tag == "Split" && children.len() != 3
            || native.is_some_and(|native| children.len() > native.maximum_children)
        {
            return Err(invalid("Invalid child count"));
        }
        let geometry = if e.tag == "Icon" && values.contains_key("paths") {
            let paths = values["paths"]
                .as_array()
                .unwrap()
                .iter()
                .map(|value| string(value).map(str::to_owned))
                .collect::<Result<Vec<_>>>()?;
            let commands = if cached
                .as_ref()
                .is_some_and(|cached| cached.values.get("paths") == values.get("paths"))
            {
                cached.as_ref().unwrap().geometry.clone().unwrap()
            } else {
                crate::icon::parse(&paths)?
            };
            self.icon_segments += commands.len();
            self.icon_bytes += paths.iter().map(String::len).sum::<usize>()
                + commands
                    .iter()
                    .map(|command| 8 + command.values.len() * 8)
                    .sum::<usize>();
            if self.icon_segments > 16384 || self.icon_bytes > 524288 {
                return Err(error("limitExceeded", "Document icon geometry limit"));
            }
            self.budget.tick(commands.len())?;
            Some(commands)
        } else {
            None
        };
        let prepared = if same_inputs
            && same_classes
            && cached
                .as_ref()
                .is_some_and(|cached| cached.inherited_theme == inherited_theme)
        {
            self.work.primitive_reuses += 1;
            cached.unwrap()
        } else {
            let mut value = cache::Primitive {
                inputs: props,
                values: values.clone(),
                inherited_theme,
                theme: env.theme.clone(),
                source_classes,
                classes: classes.clone(),
                geometry: geometry.clone(),
                bytes: 0,
            };
            value.bytes = value.cost();
            Arc::new(value)
        };
        self.cache.insert(id.clone(), prepared);
        Ok(vec![RenderNode {
            id,
            tag: e.tag.clone(),
            props: values,
            classes,
            shown,
            children: children.into(),
            r#ref: e.attributes.get("ref").cloned(),
            theme: env.theme,
            presentation_anchor: None,
            label_target: None,
            geometry,
            observed_events: e.handlers.keys().cloned().collect(),
        }])
    }
    fn add_ref(&mut self, scope: &str, name: &str, id: &str) -> Result<()> {
        if self
            .refs
            .insert(format!("{scope}/{name}"), id.into())
            .is_some()
        {
            return Err(invalid("Duplicate ref"));
        }
        Ok(())
    }
    /// Resolve late refs by copying only paths whose anchors actually change.
    /// Reused immutable branches must not be deep-cloned on every preparation.
    fn anchors(&self, node: &RenderNode) -> Result<Option<RenderNode>> {
        let mut result = None;
        let target = &self.targets[&node.id];
        let resolve = |name: &str| {
            self.refs
                .get(&format!("{}/{name}", target.env.ref_scope))
                .or_else(|| {
                    target
                        .env
                        .parent_ref_scope
                        .as_ref()
                        .and_then(|scope| self.refs.get(&format!("{scope}/{name}")))
                })
                .cloned()
        };
        if node.tag == "Popup" && node.props.get("mode").and_then(Value::as_str) == Some("anchored")
        {
            let anchor = node
                .props
                .get("anchor")
                .and_then(Value::as_str)
                .and_then(resolve);
            if node.props.get("value") == Some(&Value::Bool(true)) && anchor.is_none() {
                return Err(error("missingRef", "Popup anchor unavailable"));
            }
            if anchor != node.presentation_anchor {
                result
                    .get_or_insert_with(|| node.clone())
                    .presentation_anchor = anchor;
            }
        }
        if node.tag == "Text"
            && let Some(name) = node
                .props
                .get("target")
                .and_then(Value::as_str)
                .filter(|name| !name.is_empty())
        {
            let label = resolve(name);
            if label.is_none() {
                return Err(error("missingRef", "Label target unavailable"));
            }
            if label != node.label_target {
                result.get_or_insert_with(|| node.clone()).label_target = label;
            }
        }
        let mut children = None;
        for (index, child) in node.children.iter().enumerate() {
            if let Some(resolved) = self.anchors(child)? {
                children.get_or_insert_with(|| node.children.to_vec())[index] = resolved;
            }
        }
        if let Some(children) = children {
            result.get_or_insert_with(|| node.clone()).children = children.into();
        }
        Ok(result)
    }
}
pub fn key(value: &Value) -> Result<String> {
    if let Some(value) = value.as_str() {
        Ok(format!(
            "s{}:{}",
            value.len(),
            value
                .as_bytes()
                .iter()
                .map(|b| format!("{b:02x}"))
                .collect::<String>()
        ))
    } else if value.is_number() {
        let value = numeric(value)?;
        Ok(format!("n{}", if value == 0.0 { 0.0 } else { value }))
    } else {
        Err(invalid("Key must be string or number"))
    }
}

type PendingPreparation = (u64, Arc<CompiledDocument>, Map<String, Value>, Stage);
/// No host code is invoked while preparing or committing a Rust candidate.
pub struct PreparedSession {
    pub document: Arc<CompiledDocument>,
    pub registrations: Registrations,
    pub host: Map<String, Value>,
    pub data: Map<String, Value>,
    pub stage: Stage,
    pub revision: u64,
    /// Opt-in host transport; the canonical public graph remains stable.
    pub compact_transport: bool,
    pending: Option<PendingPreparation>,
}
impl PreparedSession {
    pub(crate) fn clear_caches(&mut self) {
        self.stage.cache = cache::Cache::default();
        self.stage.components = cache::Components::default();
        self.stage.evaluations = evaluation::Evaluations::default();
    }
    pub fn new(
        document: CompiledDocument,
        registrations: Registrations,
        host: Map<String, Value>,
    ) -> Result<Self> {
        document.validate(Some(&registrations))?;
        let data = document.data.clone();
        let stage = prepare(&document, &data, &States::new(), &registrations, &host)?;
        Ok(Self {
            document: Arc::new(document),
            registrations,
            host,
            data,
            stage,
            revision: 0,
            compact_transport: false,
            pending: None,
        })
    }
    pub fn prepare_update(&mut self, data: Map<String, Value>, reset: bool) -> Result<Value> {
        self.prepare_document(self.document.clone(), data, reset)
    }
    pub fn prepare_replace(&mut self, document: CompiledDocument) -> Result<Value> {
        self.abort();
        document.validate(Some(&self.registrations))?;
        let data = document.data.clone();
        self.prepare_document(Arc::new(document), data, true)
    }
    fn prepare_document(
        &mut self,
        document: Arc<CompiledDocument>,
        data: Map<String, Value>,
        reset: bool,
    ) -> Result<Value> {
        // Failed/superseding attempts invalidate previous preparation tokens.
        self.pending = None;
        self.revision += 1;
        let empty_states = States::new();
        let stage = prepare_cached(
            &document,
            &data,
            if reset {
                &empty_states
            } else {
                &self.stage.states
            },
            &self.registrations,
            &self.host,
            if reset { None } else { Some(&self.stage) },
        )?;
        if stage.retained_bytes()
            + self.stage.retained_bytes()
            + serialized_bytes(&data)
            + serialized_bytes(&self.data)
            > 8 * 1024 * 1024
        {
            return Err(error("limitExceeded", "Replacement retained value limit"));
        }
        let mut value = if self.compact_transport {
            stage.compact_update(if reset { None } else { Some(&self.stage) })
        } else {
            stage.public_value()
        };
        value
            .as_object_mut()
            .unwrap()
            .insert("token".into(), json!(self.revision));
        self.pending = Some((self.revision, document, data, stage));
        Ok(value)
    }
    pub fn commit(&mut self, token: u64) -> Result<()> {
        if self
            .pending
            .as_ref()
            .is_none_or(|pending| pending.0 != token)
        {
            return Err(invalid("Stale preparation"));
        }
        let (_, document, data, stage) = self.pending.take().unwrap();
        self.document = document;
        self.data = data;
        self.stage = stage;
        Ok(())
    }
    pub fn abort(&mut self) {
        self.pending = None;
    }
    pub fn find_element(&self, site: u32) -> Option<&Element> {
        fn find(e: &Element, site: u32) -> Option<&Element> {
            if e.site == site {
                return Some(e);
            }
            e.children.iter().find_map(|child| find(child, site))
        }
        find(&self.document.root, site).or_else(|| {
            self.document
                .definitions
                .values()
                .find_map(|definition| find(&definition.root, site))
        })
    }
}
