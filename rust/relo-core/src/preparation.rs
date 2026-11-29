use crate::{
    contracts::validate_classes,
    document::{CompiledDocument, Element, Registrations, STRUCTURAL},
    error,
    icon::IconCommand,
    invalid,
    language::{self, Budget, CompiledExpression, Result, boolean, numeric, record, string},
    primitives::{PropValue, Theme, validate_builtin},
};
use serde::{Deserialize, Serialize};
use serde_json::{Map, Value, json};
use std::{collections::BTreeMap, sync::Arc};
mod cache;
mod cost;
mod dependencies;
pub(crate) mod equality;
mod evaluation;
mod instances;
mod materialization;
mod state;
#[cfg(test)]
mod tests;
use imbl::{HashMap, OrdMap};
pub use state::{StateEdit, StateRecord};

pub type States = OrdMap<String, StateRecord>;
/// Preparation work for one accepted stage. These counts are diagnostics, not
/// resource limits: cached expansions still charge their original logical work.
#[derive(Debug, Clone, Copy, Default, Serialize, PartialEq, Eq)]
pub struct PreparationWork {
    pub visited_elements: usize,
    pub primitive_reuses: usize,
    pub component_reuses: usize,
    pub expression_evaluations: usize,
    pub expression_reuses: usize,
    pub fragment_reuses: usize,
    pub metadata_writes: usize,
    pub graph_writes: usize,
    pub dependency_checks: usize,
    pub charged_instances: usize,
    pub charged_expression_work: usize,
}
pub type RenderNode = Arc<RenderNodeData>;
#[derive(Debug, Clone, Deserialize)]
pub struct RenderNodeData {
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
    /// Internal compiled materialization proof; never authored or sent through
    /// the public graph. The retained mount planner consumes it directly.
    #[serde(skip)]
    pub layout_only: bool,
    #[serde(skip)]
    native_revision: u64,
    #[serde(skip)]
    subtree_depth: usize,
    #[serde(skip)]
    payload_bytes: usize,
    #[serde(skip)]
    theme_bytes: usize,
    #[serde(skip)]
    needs_anchors: bool,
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
impl PartialEq for RenderNodeData {
    fn eq(&self, other: &Self) -> bool {
        self.layout_only == other.layout_only
            && self.fields(&self.theme, &self.children)
                == other.fields(&other.theme, &other.children)
    }
}
impl RenderNodeData {
    /// Exact native-input/content identity, excluding child structure. Native
    /// decoding can observe literal-vs-bound origins even for equal JSON props.
    pub fn same_presentation_content(&self, other: &Self) -> bool {
        self.layout_only == other.layout_only
            && self.native_revision == other.native_revision
            && equality::record(&self.props, &other.props)
            && self.fields(&self.theme, ()) == other.fields(&other.theme, ())
    }
    fn refresh_cost(&mut self) {
        self.payload_bytes = serialized_bytes(&self.fields((), &[] as &[RenderNode]))
            .saturating_sub(4)
            + self.theme_bytes
            + self.children.iter().map(graph_bytes).sum::<usize>()
            + self.children.len().saturating_sub(1);
    }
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
impl Serialize for RenderNodeData {
    fn serialize<S: serde::Serializer>(
        &self,
        serializer: S,
    ) -> std::result::Result<S::Ok, S::Error> {
        self.fields(&self.theme, &self.children)
            .serialize(serializer)
    }
}
#[derive(Debug, Clone, Default)]
pub struct Environment {
    /// Root and caller-fill scopes read data from the selected stage.
    pub has_data: bool,
    /// Dynamic recipe dictionaries can change a layout utility into paint.
    pub materialization_blocked: bool,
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
impl PartialEq for Environment {
    fn eq(&self, other: &Self) -> bool {
        self.has_data == other.has_data
            && self.materialization_blocked == other.materialization_blocked
            && equality::record(&self.values, &other.values)
            && self.iteration_values.len() == other.iteration_values.len()
            && self.iteration_values.iter().all(|(key, value)| {
                other
                    .iteration_values
                    .get(key)
                    .is_some_and(|other| equality::value(value, other))
            })
            && self.scopes == other.scopes
            && self.boundary == other.boundary
            && self.ref_scope == other.ref_scope
            && self.parent_ref_scope == other.parent_ref_scope
            && self.theme == other.theme
            && match (&self.grid_columns, &other.grid_columns) {
                (Some(a), Some(b)) => equality::value(a, b),
                (None, None) => true,
                _ => false,
            }
    }
}
impl Environment {
    pub(crate) fn value(&self, name: &str) -> Option<&Value> {
        self.iteration_values
            .get(name)
            .map(Arc::as_ref)
            .or_else(|| self.values.get(name))
    }
}
#[derive(Debug, Clone, PartialEq)]
pub struct Target {
    pub site: u32,
    pub env: Environment,
}
#[derive(Debug, Clone, PartialEq)]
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
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
pub struct NativeSource {
    pub location: String,
    pub attributes: BTreeMap<String, crate::document::SourceSpan>,
}
#[derive(Debug, Clone)]
pub struct Stage {
    pub graph: RenderNode,
    pub(crate) data_snapshot: Arc<Value>,
    pub(crate) data_bytes: usize,
    prepared_states: States,
    host_snapshot: Arc<Value>,
    states: state::StateStore,
    pub targets: HashMap<String, Arc<Target>>,
    pub boundaries: OrdMap<String, Boundary>,
    pub refs: OrdMap<String, String>,
    pub busy: OrdMap<(String, String), String>,
    pub native_inputs: OrdMap<String, BTreeMap<String, PropValue>>,
    pub native_sources: OrdMap<String, NativeSource>,
    pub work: PreparationWork,
    // Graph and native inputs/sources are immutable for the life of a stage.
    // Runtime writes only states, whose current size is counted on every check.
    serialized_payload_bytes: usize,
    cache: cache::Cache,
    instances: instances::Instances,
    evaluations: evaluation::Evaluations,
    native_costs: cost::NativeCosts,
    // Full routes share long prefixes; hash lookup avoids comparing each prefix
    // at every level of an ordered tree. Journal order comes from graph traversal.
    nodes: HashMap<String, RenderNode>,
    native_dirty: std::collections::HashSet<String>,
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
    if graph.payload_bytes != 0 {
        graph.payload_bytes
    } else {
        serialized_bytes(graph)
    }
}

impl Stage {
    pub fn node(&self, id: &str) -> Option<&RenderNode> {
        self.nodes.get(id)
    }
    pub fn states(&self) -> &States {
        &self.states
    }
    pub fn state_mut(&mut self, scope: &str) -> Option<StateEdit<'_>> {
        self.states.edit(scope)
    }
    pub fn set_state(
        &mut self,
        scope: String,
        record: impl Into<StateRecord>,
    ) -> Option<StateRecord> {
        self.states.insert(scope, record.into())
    }
    pub(crate) fn clear_states(&mut self) {
        self.states.clear();
        self.prepared_states.clear();
    }
    pub fn retained_bytes(&self) -> usize {
        self.states.bytes() + self.serialized_payload_bytes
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
        let mut reusable = std::collections::HashSet::new();
        if let Some(previous) = previous {
            fn mark<'a>(
                node: &'a RenderNode,
                old: &HashMap<String, RenderNode>,
                stage: &Stage,
                previous: &Stage,
                reusable: &mut std::collections::HashSet<&'a str>,
            ) -> bool {
                let prior = old.get(node.id.as_str());
                if prior.is_some_and(|prior| Arc::ptr_eq(node, prior))
                    && !stage.native_dirty.contains(&node.id)
                {
                    reusable.insert(&node.id);
                    return true;
                }
                let same_node = prior.is_some_and(|old| {
                    node.fields(&node.theme, ()) == old.fields(&old.theme, ())
                        && equality::record(&node.props, &old.props)
                        && stage.native_inputs.get(&node.id) == previous.native_inputs.get(&node.id)
                });
                let mut same_children = true;
                for child in node.children.iter() {
                    same_children &= mark(child, old, stage, previous, reusable);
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
            let old = &previous.nodes;
            mark(&self.graph, old, self, previous, &mut reusable);
        }
        fn node_value(
            node: &RenderNode,
            themes: &mut Vec<Theme>,
            reusable: &std::collections::HashSet<&str>,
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
            // Children are already materialized JSON. Move them into the parent
            // instead of serializing each descendant again at every ancestor.
            let mut value =
                serde_json::to_value(node.fields(index, ())).expect("validated graph values");
            value["children"] = Value::Array(children);
            value
        }
        let mut themes = vec![];
        let graph = node_value(&self.graph, &mut themes, &reusable);
        let mut value = json!({"themes":themes,"native_inputs":self.native_inputs,"native_sources":self.native_sources});
        value["graph"] = graph;
        value
    }
}
/// Immutable values visible to one pure evaluation. Data belongs to the
/// accepted stage; host values belong to the live observable binding owner.
#[derive(Clone, Copy)]
pub struct ReadContext<'a> {
    pub states: &'a States,
    pub host: &'a Value,
    pub data: &'a Value,
}
pub fn read(env: &Environment, name: &str, context: ReadContext<'_>) -> Result<Value> {
    read_shared(env, name, context).map(std::borrow::Cow::into_owned)
}
pub fn read_shared<'a>(
    env: &'a Environment,
    name: &str,
    context: ReadContext<'a>,
) -> Result<std::borrow::Cow<'a, Value>> {
    use std::borrow::Cow;
    if name == "data" && env.has_data {
        return Ok(Cow::Borrowed(context.data));
    }
    if name == "host" {
        return Ok(Cow::Borrowed(context.host));
    }
    for id in env.scopes.iter().rev() {
        if let Some(value) = context.states.get(id).and_then(|state| state.get(name)) {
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
    prepare_cached(
        document,
        Arc::new(Value::Object(data.clone())),
        old,
        registrations,
        Arc::new(Value::Object(host.clone())),
        None,
    )
}
fn prepare_cached(
    document: &CompiledDocument,
    data: Arc<Value>,
    old: &States,
    registrations: &Registrations,
    host: Arc<Value>,
    prior: Option<&Stage>,
) -> Result<Stage> {
    let data_bytes = prior
        .filter(|prior| Arc::ptr_eq(&prior.data_snapshot, &data))
        .map_or_else(|| serialized_bytes(&data), |prior| prior.data_bytes);
    let (dirty, dependency_checks) = if let Some(prior) = prior {
        let sources = dependencies::changes(prior, old, &data, &host);
        prior.instances.dirty(&sources, old, &data, &host)
    } else {
        (Default::default(), 0)
    };
    let mut builder = Builder {
        document,
        old,
        registrations,
        host_snapshot: host.clone(),
        data_snapshot: data,
        budget: Budget::default(),
        states: prior.map_or_else(state::StateStore::default, |stage| stage.states.clone()),
        targets: prior.map_or_else(HashMap::new, |stage| stage.targets.clone()),
        boundaries: prior.map_or_else(
            || {
                OrdMap::from_iter([(
                    "root".to_owned(),
                    Boundary {
                        caller: None,
                        root: true,
                    },
                )])
            },
            |stage| stage.boundaries.clone(),
        ),
        refs: prior.map_or_else(OrdMap::new, |stage| stage.refs.clone()),
        busy: prior.map_or_else(OrdMap::new, |stage| stage.busy.clone()),
        native_inputs: prior.map_or_else(OrdMap::new, |stage| stage.native_inputs.clone()),
        native_sources: prior.map_or_else(OrdMap::new, |stage| stage.native_sources.clone()),
        count: 0,
        expansion_depth: 0,
        icon_segments: 0,
        icon_bytes: 0,
        prior,
        cache: prior.map_or_else(cache::Cache::default, |stage| stage.cache.clone()),
        instances: prior.map_or_else(instances::Instances::default, |stage| {
            stage.instances.clone()
        }),
        frame: instances::Frame::default(),
        claims: Default::default(),
        dirty,
        initializer_work: 0,
        uncacheable: 0,
        theme_bytes: Vec::new(),
        evaluations: prior.map_or_else(evaluation::Evaluations::default, |stage| {
            stage.evaluations.clone()
        }),
        native_costs: prior.map_or_else(cost::NativeCosts::default, |stage| {
            stage.native_costs.clone()
        }),
        nodes: prior.map_or_else(HashMap::new, |stage| stage.nodes.clone()),
        native_dirty: Default::default(),
        evaluation_instance: String::new(),
        work: PreparationWork {
            dependency_checks,
            ..Default::default()
        },
    };
    let env = Environment {
        has_data: true,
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
    let serialized_payload_bytes = graph_bytes(&graph) + builder.native_costs.bytes();
    let stage = Stage {
        graph,
        data_snapshot: builder.data_snapshot,
        data_bytes,
        prepared_states: (*builder.states).clone(),
        host_snapshot: host,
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
        instances: builder.instances,
        evaluations: builder.evaluations,
        native_costs: builder.native_costs,
        nodes: builder.nodes,
        native_dirty: builder.native_dirty,
    };
    if stage.retained_bytes() + stage.data_bytes > 8 * 1024 * 1024 {
        return Err(error("limitExceeded", "Retained value limit"));
    }
    Ok(stage)
}
struct Builder<'a> {
    document: &'a CompiledDocument,
    old: &'a States,
    registrations: &'a Registrations,
    host_snapshot: Arc<Value>,
    data_snapshot: Arc<Value>,
    budget: Budget,
    states: state::StateStore,
    targets: HashMap<String, Arc<Target>>,
    boundaries: OrdMap<String, Boundary>,
    refs: OrdMap<String, String>,
    busy: OrdMap<(String, String), String>,
    native_inputs: OrdMap<String, BTreeMap<String, PropValue>>,
    native_sources: OrdMap<String, NativeSource>,
    count: usize,
    expansion_depth: usize,
    icon_segments: usize,
    icon_bytes: usize,
    prior: Option<&'a Stage>,
    cache: cache::Cache,
    instances: instances::Instances,
    evaluations: evaluation::Evaluations,
    native_costs: cost::NativeCosts,
    nodes: HashMap<String, RenderNode>,
    native_dirty: std::collections::HashSet<String>,
    work: PreparationWork,
    evaluation_instance: String,
    frame: instances::Frame,
    claims: instances::Claims,
    dirty: std::collections::HashSet<String>,
    initializer_work: usize,
    uncacheable: usize,
    theme_bytes: Vec<(Theme, usize)>,
}
impl<'a> Builder<'a> {
    fn eval(
        &mut self,
        binding: &str,
        expr: &CompiledExpression,
        env: &Environment,
    ) -> Result<Value> {
        let context = ReadContext {
            states: &self.states,
            host: &self.host_snapshot,
            data: &self.data_snapshot,
        };
        if binding == "state" {
            self.work.expression_evaluations += 1;
            let before = self.budget.spent_work();
            let result =
                expr.eval_shared(&|name| read_shared(env, name, context), &mut self.budget)?;
            self.initializer_work += self.budget.spent_work() - before;
            return Ok(result);
        }
        let key = (self.evaluation_instance.clone(), binding.to_owned());
        self.frame.owned.evaluations.push(key.clone());
        if let Some(prior) = self
            .prior
            .and_then(|stage| stage.evaluations.get(&key.0, &key.1))
            .filter(|prior| prior.matches(expr, env, context))
        {
            self.budget.tick(prior.work)?;
            self.work.expression_reuses += 1;
            let value = prior.result.clone();

            return Ok(value);
        }
        self.work.expression_evaluations += 1;
        let work = self.budget.spent_work();
        let reads = std::cell::RefCell::new(Vec::new());
        let states = &self.states;
        let result = expr.eval_observed(
            &|name| read_shared(env, name, context),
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
        let evaluation = Arc::new(evaluation::Evaluation::new(
            expr.clone(),
            reads.into_inner(),
            result.clone(),
            self.budget.spent_work() - work,
        ));
        if !self.evaluations.insert(key, evaluation) {
            self.uncacheable += 1;
        }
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
        if self.expansion_depth >= 512 {
            return Err(error("limitExceeded", "Expansion nesting limit"));
        }
        self.expansion_depth += 1;
        let result = self.expand_retained(e, outer, parent, fills, extra_class);
        self.expansion_depth -= 1;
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
            let mut seen = std::collections::HashSet::new();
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
        self.frame.logical_root = Some(id.clone());
        let mut env = outer.clone();
        if let Some(initializer) = e.expressions.get("state") {
            let value = if let Some(old) = self.old.get(&id) {
                old.clone()
            } else {
                StateRecord::from(record(&self.eval("state", initializer, outer)?)?.clone())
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
            self.frame.owned.states.push(id.clone());
            if self.states.get(&id) != Some(&value) {
                self.work.metadata_writes += 1;
            }
            self.states.insert(id.clone(), value);
            env.scopes.push(id.clone());
        }
        self.frame.owned.targets.push(id.clone());
        let target = Target {
            site: e.site,
            env: env.clone(),
        };
        if !self
            .targets
            .get(&id)
            .is_some_and(|prior| prior.as_ref() == &target)
        {
            self.targets.insert(id.clone(), Arc::new(target));
            self.work.metadata_writes += 1;
        }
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
                let claim = instances::Claim::Busy(owner.clone(), field.clone());
                self.claims.apply(&claim)?;
                self.frame.claims.push(claim);
                self.frame.owned.busy.push((owner.clone(), field.clone()));
                let key = (owner.clone(), field.clone());
                let target = format!("{id}/{event}");
                if self.busy.get(&key) != Some(&target) {
                    self.busy.insert(key, target);
                    self.work.metadata_writes += 1;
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
        if e.attributes.contains_key("model") {
            props.insert(
                "value".into(),
                PropValue {
                    value: self.eval("model", &e.expressions["model"], &env)?,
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
            self.frame.owned.boundaries.push(id.clone());
            let boundary = Boundary {
                caller: Some(id.clone()),
                root: parent == "root",
            };
            if self.boundaries.get(&id) != Some(&boundary) {
                self.boundaries.insert(id.clone(), boundary);
                self.work.metadata_writes += 1;
            }
            let child_env = Environment {
                values: Arc::new(Map::from_iter([("props".into(), Value::Object(resolved))])),
                boundary: id.clone(),
                ref_scope: id.clone(),
                parent_ref_scope: Some(env.ref_scope.clone()),
                theme: env.theme.clone(),
                materialization_blocked: env.materialization_blocked,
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
            let mut rendered = self.expand(
                &definition.root,
                &child_env,
                &format!("{id}/component"),
                &supplied,
                &classes,
            )?;
            for node in &mut rendered {
                let visible = shown && node.shown;
                if node.shown != visible {
                    let node_data = Arc::make_mut(node);
                    node_data.shown = visible;
                    node_data.refresh_cost();
                }
                if !self
                    .nodes
                    .get(&node.id)
                    .is_some_and(|prior| Arc::ptr_eq(prior, node))
                {
                    self.register_node(node);
                }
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
            self.set_native(
                &id,
                &props,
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
            && e.expressions.get("bind-tokens").is_some_and(|expr| {
                let mut names = Vec::new();
                expr.names(&mut names);
                !names.is_empty()
            })
        {
            env.materialization_blocked = true;
        }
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
                let mut seen = std::collections::HashSet::new();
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
        self.frame.owned.primitives.push(id.clone());
        self.cache.insert(id.clone(), prepared);
        let theme_bytes = if let Some((_, bytes)) = self
            .theme_bytes
            .iter()
            .find(|(theme, _)| theme == &env.theme)
        {
            *bytes
        } else {
            let bytes = serialized_bytes(&env.theme);
            if self.theme_bytes.len() < 64 {
                self.theme_bytes.push((env.theme.clone(), bytes));
            }
            bytes
        };
        let needs_anchors = children.iter().any(|child| child.needs_anchors)
            || e.tag == "Popup" && values.get("mode").and_then(Value::as_str) == Some("anchored")
            || e.tag == "Text"
                && values
                    .get("target")
                    .and_then(Value::as_str)
                    .is_some_and(|name| !name.is_empty());
        let previous = self.prior.and_then(|stage| stage.nodes.get(&id));
        let native_revision = previous
            .map_or(0, |node| node.native_revision)
            .saturating_add(u64::from(
                native.is_some()
                    && self.prior.is_some_and(|stage| {
                        stage.native_inputs.get(&id) != self.native_inputs.get(&id)
                    }),
            ));
        let mut node = RenderNodeData {
            id,
            tag: e.tag.clone(),
            props: values,
            layout_only: extra_class.is_empty()
                && !env.materialization_blocked
                && !self
                    .document
                    .definitions
                    .values()
                    .any(|definition| definition.root.site == e.site)
                && materialization::layout_only(e, &classes),
            classes,
            shown,
            subtree_depth: 1 + children
                .iter()
                .map(|child| child.subtree_depth)
                .max()
                .unwrap_or(0),
            children: children.into(),
            r#ref: e.attributes.get("ref").cloned(),
            theme: env.theme,
            presentation_anchor: None,
            label_target: None,
            geometry,
            observed_events: e.handlers.keys().cloned().collect(),
            native_revision,
            payload_bytes: 0,
            theme_bytes,
            needs_anchors,
        };
        if node.subtree_depth > 128 {
            return Err(error("limitExceeded", "Rendered tree nesting limit"));
        }
        let previous = self.prior.and_then(|stage| stage.nodes.get(&node.id));
        let reusable = previous.filter(|previous| {
            previous.same_presentation_content(&node)
                && previous.children.len() == node.children.len()
                && previous
                    .children
                    .iter()
                    .zip(node.children.iter())
                    .all(|(a, b)| Arc::ptr_eq(a, b))
        });
        let mut node = if let Some(previous) = reusable {
            previous.clone()
        } else {
            node.refresh_cost();
            Arc::new(node)
        };
        self.frame.owned.graph.push(node.id.clone());
        self.register_node(&mut node);
        Ok(vec![node])
    }
    fn register_node(&mut self, node: &mut RenderNode) {
        if let Some(previous) = self.prior.and_then(|stage| stage.nodes.get(&node.id))
            && !Arc::ptr_eq(previous, node)
            && previous.same_presentation_content(node)
            && previous.children.len() == node.children.len()
            && previous
                .children
                .iter()
                .zip(node.children.iter())
                .all(|(a, b)| Arc::ptr_eq(a, b))
        {
            *node = previous.clone();
        }
        if !self
            .nodes
            .get(&node.id)
            .is_some_and(|old| Arc::ptr_eq(old, node))
        {
            self.nodes.insert(node.id.clone(), node.clone());
            self.work.graph_writes += 1;
        }
    }
    fn add_ref(&mut self, scope: &str, name: &str, id: &str) -> Result<()> {
        let key = format!("{scope}/{name}");
        let claim = instances::Claim::Ref(key.clone());
        self.claims.apply(&claim)?;
        self.frame.claims.push(claim);
        self.frame.owned.refs.push(key.clone());
        if self.refs.get(&key).map(String::as_str) != Some(id) {
            self.refs.insert(key, id.into());
            self.work.metadata_writes += 1;
        }
        Ok(())
    }
    /// Resolve late refs by copying only paths whose anchors actually change.
    /// Reused immutable branches must not be deep-cloned on every preparation.
    fn anchors(&mut self, node: &RenderNode) -> Result<Option<RenderNode>> {
        if !node.needs_anchors {
            return Ok(None);
        }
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
                Arc::make_mut(result.get_or_insert_with(|| node.clone())).presentation_anchor =
                    anchor;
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
                Arc::make_mut(result.get_or_insert_with(|| node.clone())).label_target = label;
            }
        }
        let mut children = None;
        for (index, child) in node.children.iter().enumerate() {
            if let Some(resolved) = self.anchors(child)? {
                children.get_or_insert_with(|| node.children.to_vec())[index] = resolved;
            }
        }
        if let Some(children) = children {
            Arc::make_mut(result.get_or_insert_with(|| node.clone())).children = children.into();
        }
        if let Some(node) = &mut result {
            Arc::make_mut(node).refresh_cost();
            self.register_node(node);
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

type PendingPreparation = (u64, Arc<CompiledDocument>, Stage);
/// No host code is invoked while preparing or committing a Rust candidate.
pub struct PreparedSession {
    pub document: Arc<CompiledDocument>,
    pub registrations: Registrations,
    host: Arc<Value>,
    host_bytes: usize,
    pub stage: Stage,
    pub revision: u64,
    /// Opt-in host transport; the canonical public graph remains stable.
    pub compact_transport: bool,
    pending: Option<PendingPreparation>,
}
impl PreparedSession {
    pub(crate) fn clear_caches(&mut self) {
        self.stage.cache = cache::Cache::default();
        self.stage.instances = instances::Instances::default();
        self.stage.evaluations = evaluation::Evaluations::default();
        self.stage.nodes.clear();
        self.stage.native_dirty.clear();
    }
    pub fn new(
        mut document: CompiledDocument,
        registrations: Registrations,
        host: Map<String, Value>,
    ) -> Result<Self> {
        document.validate(Some(&registrations))?;
        let data = Arc::new(Value::Object(std::mem::take(&mut document.data)));
        let host = Arc::new(Value::Object(host));
        let stage = prepare_cached(
            &document,
            data,
            &States::new(),
            &registrations,
            host.clone(),
            None,
        )?;
        let host_bytes = serialized_bytes(&host);
        Ok(Self {
            document: Arc::new(document),
            registrations,
            host,
            host_bytes,
            stage,
            revision: 0,
            compact_transport: false,
            pending: None,
        })
    }
    pub fn data(&self) -> &Map<String, Value> {
        self.stage
            .data_snapshot
            .as_object()
            .expect("Document data is an object")
    }
    pub fn host(&self) -> &Map<String, Value> {
        self.host.as_object().expect("Host bindings are an object")
    }
    pub fn set_host(&mut self, host: Map<String, Value>) -> bool {
        if self.host() == &host {
            return false;
        }
        self.replace_host(host);
        true
    }
    fn replace_host(&mut self, host: Map<String, Value>) {
        self.host_bytes = serialized_bytes(&host);
        self.host = Arc::new(Value::Object(host));
    }
    pub(crate) fn set_host_binding(&mut self, name: String, value: Value) -> bool {
        if self.host().get(&name) == Some(&value) {
            return false;
        }
        let mut host: Map<_, _> = self
            .host()
            .iter()
            .filter(|(key, _)| *key != &name)
            .map(|(key, value)| (key.clone(), value.clone()))
            .collect();
        host.insert(name, value);
        self.replace_host(host);
        true
    }
    pub(crate) fn host_bytes(&self) -> usize {
        self.host_bytes
    }
    pub(crate) fn read_context(&self) -> ReadContext<'_> {
        ReadContext {
            states: &self.stage.states,
            host: &self.host,
            data: &self.stage.data_snapshot,
        }
    }
    pub fn prepare_update(&mut self, data: Map<String, Value>, reset: bool) -> Result<Value> {
        self.prepare_document(self.document.clone(), Some(data), reset)
    }
    pub fn prepare_replace(&mut self, mut document: CompiledDocument) -> Result<Value> {
        self.abort();
        document.validate(Some(&self.registrations))?;
        let data = std::mem::take(&mut document.data);
        self.prepare_document(Arc::new(document), Some(data), true)
    }
    pub(crate) fn prepare_current(&mut self) -> Result<Value> {
        self.prepare_document(self.document.clone(), None, false)
    }
    fn prepare_document(
        &mut self,
        document: Arc<CompiledDocument>,
        data: Option<Map<String, Value>>,
        reset: bool,
    ) -> Result<Value> {
        // Failed/superseding attempts invalidate previous preparation tokens.
        self.pending = None;
        self.revision += 1;
        let empty_states = States::new();
        let snapshot = data.map_or_else(
            || self.stage.data_snapshot.clone(),
            |data| Arc::new(Value::Object(data)),
        );
        let stage = prepare_cached(
            &document,
            snapshot,
            if reset {
                &empty_states
            } else {
                &self.stage.states
            },
            &self.registrations,
            self.host.clone(),
            if reset { None } else { Some(&self.stage) },
        )?;
        if stage.retained_bytes()
            + self.stage.retained_bytes()
            + stage.data_bytes
            + self.stage.data_bytes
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
        self.pending = Some((self.revision, document, stage));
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
        let (_, document, stage) = self.pending.take().unwrap();
        self.document = document;
        self.stage = stage;
        Ok(())
    }
    pub fn abort(&mut self) {
        self.pending = None;
    }
    pub fn find_element(&self, site: u32) -> Option<&Element> {
        self.document.element(site)
    }
}
