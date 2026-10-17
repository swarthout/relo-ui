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
use std::collections::BTreeMap;

pub type States = BTreeMap<String, Map<String, Value>>;
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
pub struct RenderNode {
    pub id: String,
    #[serde(rename = "type")]
    pub tag: String,
    pub props: Map<String, Value>,
    pub classes: String,
    pub shown: bool,
    pub children: Vec<RenderNode>,
    pub r#ref: Option<String>,
    pub theme: Theme,
    pub presentation_anchor: Option<String>,
    pub label_target: Option<String>,
    pub geometry: Option<Vec<IconCommand>>,
    #[serde(default)]
    pub observed_events: Vec<String>,
}
#[derive(Debug, Clone, Default)]
pub struct Environment {
    pub values: Map<String, Value>,
    pub scopes: Vec<String>,
    pub boundary: String,
    pub ref_scope: String,
    pub parent_ref_scope: Option<String>,
    pub theme: Theme,
    pub grid_columns: Option<Value>,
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
struct Fill {
    children: Vec<Element>,
    env: Environment,
    inherited: BTreeMap<String, Fill>,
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
    pub targets: BTreeMap<String, Target>,
    pub boundaries: BTreeMap<String, Boundary>,
    pub refs: BTreeMap<String, String>,
    pub busy: BTreeMap<(String, String), String>,
    pub native_inputs: BTreeMap<String, BTreeMap<String, PropValue>>,
    pub native_sources: BTreeMap<String, NativeSource>,
}
impl Stage {
    pub fn retained_bytes(&self) -> usize {
        self.states
            .values()
            .map(|state| Value::Object(state.clone()).to_string().len())
            .sum::<usize>()
            + serde_json::to_vec(&self.graph).map_or(usize::MAX, |bytes| bytes.len())
            + serde_json::to_vec(&self.native_inputs).map_or(usize::MAX, |bytes| bytes.len())
            + serde_json::to_vec(&self.native_sources).map_or(usize::MAX, |bytes| bytes.len())
    }
    pub fn public_value(&self) -> Value {
        json!({"graph":self.graph,"native_inputs":self.native_inputs,"native_sources":self.native_sources})
    }
}
pub fn read(
    env: &Environment,
    name: &str,
    states: &States,
    host: &Map<String, Value>,
) -> Result<Value> {
    if name == "host" {
        return Ok(Value::Object(host.clone()));
    }
    for id in env.scopes.iter().rev() {
        if let Some(value) = states.get(id).and_then(|state| state.get(name)) {
            return Ok(value.clone());
        }
    }
    env.values
        .get(name)
        .cloned()
        .ok_or_else(|| error("expressionError", "Unbound identifier"))
}
pub fn prepare(
    document: &CompiledDocument,
    data: &Map<String, Value>,
    old: &States,
    registrations: &Registrations,
    host: &Map<String, Value>,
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
    };
    let env = Environment {
        values: Map::from_iter([("data".into(), Value::Object(data.clone()))]),
        boundary: "root".into(),
        ref_scope: "root".into(),
        ..Default::default()
    };
    let mut roots = builder.expand(&document.root, &env, "root", &BTreeMap::new(), "")?;
    if roots.len() != 1 {
        return Err(invalid("Document root must render exactly one node"));
    }
    let graph = builder.anchors(roots.remove(0))?;
    let stage = Stage {
        graph,
        states: builder.states,
        targets: builder.targets,
        boundaries: builder.boundaries,
        refs: builder.refs,
        busy: builder.busy,
        native_inputs: builder.native_inputs,
        native_sources: builder.native_sources,
    };
    if stage.retained_bytes() + Value::Object(data.clone()).to_string().len() > 8 * 1024 * 1024 {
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
    targets: BTreeMap<String, Target>,
    boundaries: BTreeMap<String, Boundary>,
    refs: BTreeMap<String, String>,
    busy: BTreeMap<(String, String), String>,
    native_inputs: BTreeMap<String, BTreeMap<String, PropValue>>,
    native_sources: BTreeMap<String, NativeSource>,
    count: usize,
    icon_segments: usize,
    icon_bytes: usize,
}
impl Builder<'_> {
    fn eval(&mut self, expr: &Expr, env: &Environment) -> Result<Value> {
        let states = &self.states;
        let host = self.host;
        expr.eval(&|name| read(env, name, states, host), &mut self.budget)
    }
    fn expand(
        &mut self,
        e: &Element,
        outer: &Environment,
        parent: &str,
        fills: &BTreeMap<String, Fill>,
        extra_class: &str,
    ) -> Result<Vec<RenderNode>> {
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
            let children = content
                .map(|content| &content.children)
                .unwrap_or(&e.children);
            let mut env = content
                .map(|content| content.env.clone())
                .unwrap_or(outer.clone());
            env.theme = outer.theme.clone();
            env.grid_columns = outer.grid_columns.clone();
            let inherited = content.map(|content| &content.inherited).unwrap_or(fills);
            let mut nodes = vec![];
            for child in children {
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
            if outer.values.contains_key(variable)
                || outer.scopes.iter().any(|scope| {
                    self.states
                        .get(scope)
                        .is_some_and(|state| state.contains_key(variable))
                })
            {
                return Err(invalid("Item variable shadows scope"));
            }
            let values = self.eval(&e.expressions["in"], outer)?;
            let items = values.as_array().ok_or_else(|| invalid("Expected list"))?;
            if items.len() > 10_000 {
                return Err(error("limitExceeded", "List item limit"));
            }
            let mut seen = std::collections::BTreeSet::new();
            let mut nodes = vec![];
            for item in items {
                let mut env = outer.clone();
                env.values.insert(variable.clone(), item.clone());
                let key = key(&self.eval(&e.expressions["key"], &env)?)?;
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
            && !boolean(&self.eval(expr, outer)?)?
        {
            return Ok(vec![]);
        }
        let explicit = if let Some(expr) = e.expressions.get("bind-key") {
            key(&self.eval(expr, outer)?)?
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
                record(&self.eval(initializer, outer)?)?.clone()
            };
            for field in value.keys() {
                language::local_name(field)?;
                if outer.values.contains_key(field)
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
            Target {
                site: e.site,
                env: env.clone(),
            },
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
            Some(expr) => boolean(&self.eval(expr, &env)?)?,
            None => true,
        };
        let classes = match e.expressions.get("bind-class") {
            Some(expr) => string(&self.eval(expr, &env)?)?.to_owned(),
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
                self.eval(&e.expressions[attribute], &env)?
            };
            props.insert(name.into(), PropValue { value, literal });
        }
        if let Some(model) = e.attributes.get("model") {
            props.insert(
                "value".into(),
                PropValue {
                    value: self.eval(&language::expression(model)?, &env)?,
                    literal: false,
                },
            );
        }
        if let Some(definition) = self.document.definitions.get(&e.tag) {
            let definition = definition.clone();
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
                values: Map::from_iter([("props".into(), Value::Object(resolved))]),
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
                        children: child.children.clone(),
                        env: env.clone(),
                        inherited: fills.clone(),
                    },
                );
            }
            let default = e
                .children
                .iter()
                .filter(|child| child.tag != "Fill")
                .cloned()
                .collect::<Vec<_>>();
            if !default.is_empty() {
                supplied.insert(
                    "default".into(),
                    Fill {
                        children: default,
                        env: env.clone(),
                        inherited: fills.clone(),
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
        let values = if native.is_some() {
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
        if e.tag == "Theme" {
            env.theme = env.theme.merging(record(&values["tokens"])?)?;
            if let Some(policy) = values.get("motion") {
                let next = serde_json::from_value(policy.clone())
                    .map_err(|_| invalid("Invalid motion policy"))?;
                env.theme.motion = env.theme.motion.restricting(next);
            }
        }
        env.theme.validate_tokens(&classes)?;
        let classes = env.theme.expand(
            &classes,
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
        if let Some(name) = e.attributes.get("ref") {
            self.add_ref(&env.ref_scope, name, &id)?;
        }
        let mut children = vec![];
        if e.tag == "List" {
            let item = &e.children[0];
            let variable = &item.attributes["name"];
            if env.values.contains_key(variable)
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
                for value in entries {
                    let mut item_env = env.clone();
                    item_env.values.insert(variable.clone(), value.clone());
                    let key = key(&self.eval(&item.expressions["key"], &item_env)?)?;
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
            let commands = crate::icon::parse(&paths)?;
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
        Ok(vec![RenderNode {
            id,
            tag: e.tag.clone(),
            props: values,
            classes,
            shown,
            children,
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
    fn anchors(&self, mut node: RenderNode) -> Result<RenderNode> {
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
            node.presentation_anchor = node
                .props
                .get("anchor")
                .and_then(Value::as_str)
                .and_then(resolve);
            if node.props.get("value") == Some(&Value::Bool(true))
                && node.presentation_anchor.is_none()
            {
                return Err(error("missingRef", "Popup anchor unavailable"));
            }
        }
        if node.tag == "Text"
            && let Some(name) = node
                .props
                .get("target")
                .and_then(Value::as_str)
                .filter(|name| !name.is_empty())
        {
            node.label_target = resolve(name);
            if node.label_target.is_none() {
                return Err(error("missingRef", "Label target unavailable"));
            }
        }
        node.children = node
            .children
            .into_iter()
            .map(|child| self.anchors(child))
            .collect::<Result<Vec<_>>>()?;
        Ok(node)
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

/// No host code is invoked while preparing or committing a Rust candidate.
pub struct PreparedSession {
    pub document: CompiledDocument,
    pub registrations: Registrations,
    pub host: Map<String, Value>,
    pub data: Map<String, Value>,
    pub stage: Stage,
    pub revision: u64,
    pending: Option<(u64, CompiledDocument, Map<String, Value>, Stage)>,
}
impl PreparedSession {
    pub fn new(
        document: CompiledDocument,
        registrations: Registrations,
        host: Map<String, Value>,
    ) -> Result<Self> {
        document.validate(Some(&registrations))?;
        let data = document.data.clone();
        let stage = prepare(&document, &data, &States::new(), &registrations, &host)?;
        Ok(Self {
            document,
            registrations,
            host,
            data,
            stage,
            revision: 0,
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
        self.prepare_document(document, data, true)
    }
    fn prepare_document(
        &mut self,
        document: CompiledDocument,
        data: Map<String, Value>,
        reset: bool,
    ) -> Result<Value> {
        // Failed/superseding attempts invalidate previous preparation tokens.
        self.pending = None;
        self.revision += 1;
        let empty_states = States::new();
        let stage = prepare(
            &document,
            &data,
            if reset {
                &empty_states
            } else {
                &self.stage.states
            },
            &self.registrations,
            &self.host,
        )?;
        if stage.retained_bytes()
            + self.stage.retained_bytes()
            + Value::Object(data.clone()).to_string().len()
            + Value::Object(self.data.clone()).to_string().len()
            > 8 * 1024 * 1024
        {
            return Err(error("limitExceeded", "Replacement retained value limit"));
        }
        let mut value = stage.public_value();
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
