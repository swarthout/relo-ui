use crate::{
    check_xml,
    contracts::{builtins, validate_classes},
    error, identifier, invalid, json,
    language::{self, Budget, CompiledExpression, Expr, Parser, RESERVED, Result, Statement},
};
use serde::{Deserialize, Serialize};
use serde_json::{Map, Value};
use std::{
    collections::{BTreeMap, BTreeSet},
    sync::Arc,
};

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct Element {
    pub tag: String,
    pub attributes: BTreeMap<String, String>,
    pub children: Vec<Element>,
    pub site: u32,
    pub location: String,
    pub attribute_spans: BTreeMap<String, SourceSpan>,
    pub expressions: BTreeMap<String, CompiledExpression>,
    pub handlers: BTreeMap<String, Handler>,
}
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
pub struct SourceSpan {
    pub start: usize,
    pub end: usize,
    pub line: u32,
    pub column: u32,
}
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct Handler {
    pub statements: Vec<Statement>,
    pub latest: bool,
    pub busy: Option<String>,
}
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct Definition {
    pub name: String,
    pub props: Vec<(String, Option<Expr>)>,
    pub root: Element,
    pub slots: BTreeSet<String>,
    pub events: BTreeSet<String>,
}
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct CompiledDocument {
    pub source: String,
    pub data: Map<String, Value>,
    pub root: Element,
    pub definitions: BTreeMap<String, Definition>,
    #[serde(skip)]
    sites: Vec<Option<SitePath>>,
}
#[derive(Debug, Clone)]
struct SitePath {
    definition: Option<Arc<str>>,
    children: Box<[usize]>,
}
#[derive(Debug, Clone, Serialize, Deserialize, Default)]
pub struct NativeContract {
    #[serde(default)]
    pub events: BTreeSet<String>,
    #[serde(default)]
    pub commands: BTreeSet<String>,
    #[serde(default)]
    pub maximum_children: usize,
}
#[derive(Debug, Clone, Serialize, Deserialize, Default)]
pub struct Registrations {
    #[serde(default)]
    pub components: BTreeMap<String, NativeContract>,
    #[serde(default)]
    pub actions: BTreeSet<String>,
    #[serde(default)]
    pub bindings: BTreeSet<String>,
    #[serde(default)]
    pub navigation: bool,
    #[serde(default)]
    pub unsupported_routes: BTreeSet<String>,
}
#[derive(Debug, Clone, Serialize, Deserialize, Default)]
pub struct Requirements {
    pub components: BTreeSet<String>,
    pub actions: BTreeSet<String>,
    pub bindings: BTreeSet<String>,
    pub routes: BTreeSet<String>,
    pub navigation: bool,
    pub custom_inputs_deferred: bool,
}

pub const STRUCTURAL: &[&str] = &["UI", "Component", "For", "Item", "Empty", "Slot", "Fill"];
/// Shared host registration policy for every facade.
pub fn valid_registration_name(name: &str, kind: &str) -> bool {
    match kind {
        "identifier" => identifier(name),
        "binding" => identifier(name) && !RESERVED.contains(&name),
        "component" => {
            identifier(name) && !builtins().contains_key(name) && !STRUCTURAL.contains(&name)
        }
        "action" => {
            let pieces: Vec<_> = name.split('.').collect();
            pieces.len() == 2
                && pieces
                    .iter()
                    .all(|part| identifier(part) && !RESERVED.contains(part))
        }
        _ => false,
    }
}
impl Element {
    pub fn walk(&self, visitor: &mut dyn FnMut(&Element) -> Result<()>) -> Result<()> {
        visitor(self)?;
        for child in &self.children {
            child.walk(visitor)?;
        }
        Ok(())
    }
}
impl CompiledDocument {
    pub fn decode(input: &str) -> Result<Self> {
        if input.len() > crate::MAX_INPUT_BYTES {
            return Err(error("limitExceeded", "JSON size limit"));
        }
        let envelope = json::decode(input).map_err(|_| invalid("Invalid JSON or duplicate key"))?;
        let envelope = language::record(&envelope)?;
        if ["entry", "requires", "props"]
            .iter()
            .any(|key| envelope.contains_key(*key))
        {
            return Err(invalid("Removed envelope fields: migrate to source/data"));
        }
        if envelope
            .get("format")
            .is_some_and(|value| value.as_f64() != Some(1.0))
        {
            return Err(invalid("Unsupported format"));
        }
        let data = match envelope.get("data") {
            None => Map::new(),
            Some(value) => language::record(value)?.clone(),
        };
        let source = language::string(
            envelope
                .get("source")
                .ok_or_else(|| invalid("Missing source"))?,
        )?;
        Self::compile(source, data)
    }
    pub fn compile(source: &str, data: Map<String, Value>) -> Result<Self> {
        check_xml(source)?;
        let xml = roxmltree::Document::parse(source).map_err(|_| invalid("Invalid XML"))?;
        let mut site = 0;
        let positions = crate::source_map::SourceMap::new(source);
        fn element(
            node: roxmltree::Node<'_, '_>,
            site: &mut u32,
            positions: &crate::source_map::SourceMap,
        ) -> Result<Element> {
            *site += 1;
            let id = *site;
            let pos = positions.position(node.range().start);
            let location = format!("line {}, column {}", pos.row, pos.col);
            let attributes = node
                .attributes()
                .map(|attribute| (attribute.name().to_owned(), attribute.value().to_owned()))
                .collect::<BTreeMap<_, _>>();
            let attribute_spans = node
                .attributes()
                .map(|attribute| {
                    let range = attribute.range_value();
                    let pos = positions.position(range.start);
                    (
                        attribute.name().to_owned(),
                        SourceSpan {
                            start: range.start,
                            end: range.end,
                            line: pos.row,
                            column: pos.col,
                        },
                    )
                })
                .collect();
            let mut expressions = BTreeMap::new();
            let mut handlers = BTreeMap::new();
            for (key, value) in &attributes {
                if key.starts_with("bind-")
                    || ["state", "if", "show", "in", "model"].contains(&key.as_str())
                    || key == "key" && ["For", "Item"].contains(&node.tag_name().name())
                {
                    expressions.insert(
                        key.clone(),
                        CompiledExpression::new(
                            language::expression(value)
                                .map_err(|error| attribute_error(node, key, error))?,
                        ),
                    );
                }
                if key.starts_with("on-") && !key.ends_with(".busy") {
                    let parts = key[3..].split('.').collect::<Vec<_>>();
                    if parts.len() > 2
                        || parts.len() == 2 && parts[1] != "latest"
                        || !identifier(parts[0])
                        || handlers.contains_key(parts[0])
                    {
                        return Err(invalid("Unknown or duplicate event modifier"));
                    }
                    handlers.insert(
                        parts[0].into(),
                        Handler {
                            statements: language::script(value)
                                .map_err(|error| attribute_error(node, key, error))?,
                            latest: parts.len() == 2,
                            busy: attributes.get(&format!("on-{}.busy", parts[0])).cloned(),
                        },
                    );
                }
            }
            for key in attributes.keys().filter(|key| key.ends_with(".busy")) {
                if !key.starts_with("on-") || !handlers.contains_key(&key[3..key.len() - 5]) {
                    return Err(invalid("Busy requires a handler"));
                }
            }
            let children = node
                .children()
                .filter(roxmltree::Node::is_element)
                .map(|node| element(node, site, positions))
                .collect::<Result<Vec<_>>>()?;
            Ok(Element {
                tag: node.tag_name().name().into(),
                attributes,
                children,
                site: id,
                location,
                attribute_spans,
                expressions,
                handlers,
            })
        }
        let mut root = element(xml.root_element(), &mut site, &positions)?;
        let mut definitions = BTreeMap::new();
        if root.tag == "UI" {
            let invocation = root.children.pop().ok_or_else(|| invalid("Missing root"))?;
            for definition in root.children {
                let name = definition
                    .attributes
                    .get("name")
                    .cloned()
                    .ok_or_else(|| invalid("Component needs name"))?;
                let mut parser = Parser::new(
                    definition
                        .attributes
                        .get("props")
                        .map(String::as_str)
                        .unwrap_or(""),
                )?;
                let mut props = vec![];
                if parser.text() != "EOF" {
                    loop {
                        let key = parser.name()?;
                        language::local_name(&key)?;
                        if key == "class" || props.iter().any(|(name, _)| name == &key) {
                            return Err(invalid("Invalid prop"));
                        }
                        let default = if parser.accept("=") {
                            let expression = parser.expression()?;
                            expression.eval(
                                &|_| Err(invalid("Prop defaults must be constant")),
                                &mut Budget::default(),
                            )?;
                            Some(expression)
                        } else {
                            None
                        };
                        props.push((key, default));
                        if !parser.accept(",") {
                            break;
                        }
                    }
                }
                parser.end()?;
                let body = definition
                    .children
                    .into_iter()
                    .next()
                    .ok_or_else(|| invalid("Missing component body"))?;
                let mut slots = BTreeSet::new();
                let mut events = BTreeSet::new();
                body.walk(&mut |node| {
                    if node.tag == "Slot"
                        && !slots.insert(
                            node.attributes
                                .get("name")
                                .cloned()
                                .unwrap_or("default".into()),
                        )
                    {
                        return Err(invalid("Duplicate slot"));
                    }
                    for handler in node.handlers.values() {
                        for statement in &handler.statements {
                            statement.walk(&mut |statement| {
                                if statement.kind == "emit" {
                                    events.insert(statement.name.clone());
                                }
                                Ok(())
                            })?;
                        }
                    }
                    Ok(())
                })?;
                definitions.insert(
                    name.clone(),
                    Definition {
                        name,
                        props,
                        root: body,
                        slots,
                        events,
                    },
                );
            }
            root = invocation;
        }
        let mut document = Self {
            source: source.into(),
            data,
            root,
            definitions,
            sites: Vec::new(),
        };
        document.index_sites();
        Ok(document)
    }
    fn index_sites(&mut self) {
        fn visit(
            node: &Element,
            definition: Option<Arc<str>>,
            path: &mut Vec<usize>,
            sites: &mut Vec<Option<SitePath>>,
        ) {
            let site = node.site as usize;
            if sites.len() <= site {
                sites.resize_with(site + 1, || None);
            }
            sites[site] = Some(SitePath {
                definition: definition.clone(),
                children: path.clone().into_boxed_slice(),
            });
            for (index, child) in node.children.iter().enumerate() {
                path.push(index);
                visit(child, definition.clone(), path, sites);
                path.pop();
            }
        }
        let mut sites = Vec::new();
        visit(&self.root, None, &mut Vec::new(), &mut sites);
        for (name, definition) in &self.definitions {
            visit(
                &definition.root,
                Some(Arc::from(name.as_str())),
                &mut Vec::new(),
                &mut sites,
            );
        }
        self.sites = sites;
    }
    /// Handler dispatch resolves a compiled site without searching every AST.
    pub fn element(&self, site: u32) -> Option<&Element> {
        if let Some(path) = self.sites.get(site as usize).and_then(Option::as_ref) {
            let mut node = path
                .definition
                .as_ref()
                .and_then(|name| self.definitions.get(name.as_ref()))
                .map_or(&self.root, |definition| &definition.root);
            let mut valid = true;
            for index in &path.children {
                if let Some(child) = node.children.get(*index) {
                    node = child;
                } else {
                    valid = false;
                    break;
                }
            }
            if valid && node.site == site {
                return Some(node);
            }
        }
        // Serialized CompiledDocument values predate the private index. Keep
        // their diagnostic/debug round trip valid without changing wire format.
        fn find(node: &Element, site: u32) -> Option<&Element> {
            if node.site == site {
                Some(node)
            } else {
                node.children.iter().find_map(|child| find(child, site))
            }
        }
        find(&self.root, site).or_else(|| {
            self.definitions
                .values()
                .find_map(|definition| find(&definition.root, site))
        })
    }
    /// Portable mode discovers native requirements; mounted clients supply their live registrations.
    pub fn validate(&self, registrations: Option<&Registrations>) -> Result<Requirements> {
        for name in self.definitions.keys() {
            if builtins().contains_key(name)
                || STRUCTURAL.contains(&name.as_str())
                || registrations.is_some_and(|r| r.components.contains_key(name))
            {
                return Err(invalid("Component shadows registration"));
            }
        }
        for definition in self.definitions.values() {
            self.syntax(&definition.root, None, Some(definition))?;
        }
        self.syntax(&self.root, None, None)?;
        // Check potential rendered depth before entering the evaluator. XML
        // depth alone does not bound chains of named component invocations.
        self.rendered_height(&self.root, &mut BTreeSet::new(), &mut BTreeMap::new())?;
        let mut requirements = Requirements::default();
        self.reachable(
            &self.root,
            &mut BTreeSet::new(),
            &BTreeMap::new(),
            &mut requirements,
            registrations,
        )?;
        Ok(requirements)
    }
    fn rendered_height(
        &self,
        node: &Element,
        visiting: &mut BTreeSet<String>,
        heights: &mut BTreeMap<String, usize>,
    ) -> Result<usize> {
        let mut children = 0;
        for child in &node.children {
            children = children.max(self.rendered_height(child, visiting, heights)?);
        }
        let own = if let Some(definition) = self.definitions.get(&node.tag) {
            if let Some(height) = heights.get(&node.tag) {
                *height
            } else {
                if !visiting.insert(node.tag.clone()) {
                    return Err(invalid("Recursive component"));
                }
                let height = self.rendered_height(&definition.root, visiting, heights)?;
                visiting.remove(&node.tag);
                heights.insert(node.tag.clone(), height);
                height
            }
        } else {
            usize::from(!STRUCTURAL.contains(&node.tag.as_str()))
        };
        // Invocation fills can be inserted at the deepest slot. This conservative
        // potential bound also covers inactive branches without expanding them.
        let height = own + children;
        if height > 128 {
            return Err(error("limitExceeded", "Rendered tree nesting limit"));
        }
        Ok(height)
    }
    fn syntax(
        &self,
        node: &Element,
        parent: Option<&str>,
        definition: Option<&Definition>,
    ) -> Result<()> {
        let structural = match node.tag.as_str() {
            "For" => Some(vec!["each", "in", "key"]),
            "Item" => Some(vec!["name", "key"]),
            "Empty" => Some(vec![]),
            "Slot" => Some(vec!["name"]),
            "Fill" => Some(vec!["slot"]),
            _ => None,
        };
        if let Some(attributes) = structural {
            if node
                .attributes
                .keys()
                .any(|key| !attributes.contains(&key.as_str()))
            {
                return Err(invalid("Invalid structural directive"));
            }
            match node.tag.as_str() {
                "For" => {
                    if !["each", "in", "key"]
                        .iter()
                        .all(|key| node.attributes.contains_key(*key))
                        || node.children.is_empty()
                    {
                        return Err(invalid("Invalid For"));
                    }
                    language::local_name(&node.attributes["each"])?;
                }
                "Item" => {
                    if parent != Some("List")
                        || node.children.len() != 1
                        || node.attributes.len() != 2
                    {
                        return Err(invalid("Invalid Item"));
                    }
                    language::local_name(
                        node.attributes
                            .get("name")
                            .ok_or_else(|| invalid("Item needs name"))?,
                    )?;
                }
                "Empty" => {
                    if parent != Some("List") || node.children.len() != 1 {
                        return Err(invalid("Invalid Empty"));
                    }
                }
                "Slot" => {
                    if definition.is_none() {
                        return Err(invalid("Slot outside definition"));
                    }
                }
                "Fill"
                    if !parent.is_some_and(|parent| self.definitions.contains_key(parent))
                        || !node.attributes.contains_key("slot") =>
                {
                    return Err(invalid("Invalid Fill"));
                }
                _ => (),
            }
        } else {
            let mut inputs = BTreeSet::new();
            let builtin = builtins().get(&node.tag);
            let template = self.definitions.get(&node.tag);
            for key in node.attributes.keys() {
                if key.starts_with("on-")
                    || [
                        "state",
                        "if",
                        "show",
                        "ref",
                        "model",
                        "key",
                        "bind-key",
                        "class",
                        "bind-class",
                    ]
                    .contains(&key.as_str())
                {
                    continue;
                }
                let name = key.strip_prefix("bind-").unwrap_or(key);
                if !identifier(name) || !inputs.insert(name.to_owned()) {
                    return Err(invalid("Duplicate or invalid prop"));
                }
                if builtin.is_some_and(|builtin| !builtin.props.contains_key(name))
                    || template
                        .is_some_and(|template| !template.props.iter().any(|(key, _)| key == name))
                {
                    return Err(invalid("Unknown component prop"));
                }
            }
            for (literal, bound) in [("key", "bind-key"), ("class", "bind-class")] {
                if node.attributes.contains_key(literal) && node.attributes.contains_key(bound) {
                    return Err(invalid("Duplicate input"));
                }
            }
            if let Some(path) = node.attributes.get("model") {
                if inputs.contains("value") {
                    return Err(invalid("model conflicts with value"));
                }
                let mut parser = Parser::new(path)?;
                parser.path()?;
                parser.end()?;
            }
            if let Some(name) = node.attributes.get("ref") {
                language::local_name(name)?;
            }
            let events = builtin
                .map(|contract| contract.events.iter().cloned().collect::<BTreeSet<_>>())
                .or_else(|| template.map(|definition| definition.events.clone()));
            if let Some(events) = events {
                if node.handlers.keys().any(|name| !events.contains(name)) {
                    return Err(invalid("Unknown component event"));
                }
                if node.attributes.contains_key("model")
                    && (!events.contains("change")
                        || template.is_some_and(|template| {
                            !template.props.iter().any(|(name, _)| name == "value")
                        }))
                {
                    return Err(invalid("Component does not support model"));
                }
            }
            if builtin.is_some() {
                if let Some(classes) = node.attributes.get("class") {
                    validate_classes(classes, &node.tag)?;
                }
                if node.tag == "List" {
                    if !(1..=2).contains(&node.children.len())
                        || node.children[0].tag != "Item"
                        || node
                            .children
                            .get(1)
                            .is_some_and(|child| child.tag != "Empty")
                    {
                        return Err(invalid("List requires Item and optional Empty"));
                    }
                } else if ![
                    "View",
                    "Row",
                    "Column",
                    "Overlay",
                    "Scroll",
                    "Pressable",
                    "Theme",
                    "Direction",
                    "Popup",
                    "Checkable",
                    "SelectionGroup",
                    "Grid",
                    "Gesture",
                    "Split",
                ]
                .contains(&node.tag.as_str())
                    && !node.children.is_empty()
                {
                    return Err(invalid("Component is a leaf"));
                }
                if [
                    "Pressable",
                    "Theme",
                    "Direction",
                    "Popup",
                    "Checkable",
                    "Gesture",
                ]
                .contains(&node.tag.as_str())
                    && node.children.len() != 1
                {
                    return Err(invalid("Component requires one child"));
                }
            }
            if let Some(template) = template {
                let mut filled = BTreeSet::new();
                for child in node.children.iter().filter(|child| child.tag == "Fill") {
                    let slot = child
                        .attributes
                        .get("slot")
                        .ok_or_else(|| invalid("Fill needs slot"))?;
                    if !filled.insert(slot.clone()) {
                        return Err(invalid("Duplicate fill"));
                    }
                }
                if node.children.iter().any(|child| child.tag != "Fill")
                    && !filled.insert("default".into())
                {
                    return Err(invalid("Conflicting default fill"));
                }
                if !filled.is_subset(&template.slots) {
                    return Err(invalid("Unknown slot"));
                }
                if node.attributes.contains_key("model") {
                    inputs.insert("value".into());
                }
                if template
                    .props
                    .iter()
                    .any(|(name, default)| default.is_none() && !inputs.contains(name))
                {
                    return Err(invalid("Missing required template prop"));
                }
            }
            for handler in node.handlers.values() {
                if let Some(busy) = &handler.busy {
                    language::local_name(busy)?;
                }
                for statement in &handler.statements {
                    statement.walk(&mut |statement| {
                        if statement.kind == "let" {
                            language::local_name(&statement.name)?;
                        }
                        if let Some(name) = &statement.into {
                            language::local_name(name)?;
                        }
                        if statement.kind == "try" && !statement.name.is_empty() {
                            language::local_name(&statement.name)?;
                        }
                        if statement.kind == "call" && !statement.name.starts_with("refs.") {
                            let parts = statement.name.split('.').collect::<Vec<_>>();
                            if parts.len() != 2
                                || parts
                                    .iter()
                                    .any(|part| !identifier(part) || RESERVED.contains(part))
                            {
                                return Err(invalid("Invalid action name"));
                            }
                        }
                        Ok(())
                    })?;
                }
            }
        }
        for child in &node.children {
            self.syntax(child, Some(&node.tag), definition)?;
        }
        Ok(())
    }
    fn reachable(
        &self,
        node: &Element,
        visiting: &mut BTreeSet<String>,
        inherited_refs: &BTreeMap<String, String>,
        out: &mut Requirements,
        registrations: Option<&Registrations>,
    ) -> Result<()> {
        let mut refs = inherited_refs.clone();
        node.walk(&mut |node| {
            if let Some(name) = node.attributes.get("ref") {
                refs.insert(name.clone(), node.tag.clone());
            }
            Ok(())
        })?;
        if let Some(definition) = self.definitions.get(&node.tag) {
            if !visiting.insert(node.tag.clone()) {
                return Err(invalid("Recursive component"));
            }
            self.reachable(
                &definition.root,
                visiting,
                &BTreeMap::new(),
                out,
                registrations,
            )?;
            visiting.remove(&node.tag);
        } else if !builtins().contains_key(&node.tag) && !STRUCTURAL.contains(&node.tag.as_str()) {
            out.components.insert(node.tag.clone());
            out.custom_inputs_deferred = true;
            if let Some(registrations) = registrations {
                let native = registrations
                    .components
                    .get(&node.tag)
                    .ok_or_else(|| invalid("Missing component"))?;
                if node
                    .handlers
                    .keys()
                    .any(|event| !native.events.contains(event))
                    || node.attributes.contains_key("model") && !native.events.contains("change")
                    || node.children.len() > native.maximum_children
                {
                    return Err(invalid("Native component contract exceeded"));
                }
            }
        }
        for handler in node.handlers.values() {
            for statement in &handler.statements {
                statement.walk(&mut |statement| {
                    if statement.kind == "call" {
                        if statement.name.starts_with("refs.") {
                            let parts = statement.name.split('.').collect::<Vec<_>>();
                            if parts.len() != 3 {
                                return Err(invalid("Invalid ref command"));
                            }
                            let target =
                                refs.get(parts[1]).ok_or_else(|| invalid("Unknown ref"))?;
                            let mut target = target.as_str();
                            let mut seen = BTreeSet::new();
                            while let Some(definition) = self.definitions.get(target) {
                                if !seen.insert(target) {
                                    return Err(invalid("Recursive ref target"));
                                }
                                target = &definition.root.tag;
                            }
                            if let Some(builtin) = builtins().get(target) {
                                if !builtin.commands.iter().any(|command| command == parts[2]) {
                                    return Err(invalid("Unsupported command"));
                                }
                            } else if registrations.is_some_and(|registrations| {
                                !registrations
                                    .components
                                    .get(target)
                                    .is_some_and(|contract| contract.commands.contains(parts[2]))
                            }) {
                                return Err(invalid("Unsupported native command"));
                            }
                        } else {
                            out.actions.insert(statement.name.clone());
                            if registrations.is_some_and(|registrations| {
                                !registrations.actions.contains(&statement.name)
                            }) {
                                return Err(invalid("Missing action"));
                            }
                        }
                    }
                    if ["navigate", "present", "dismiss"].contains(&statement.kind.as_str()) {
                        out.navigation = true;
                        if statement.kind != "dismiss" {
                            out.routes.insert(statement.name.clone());
                        }
                        if registrations.is_some_and(|registrations| !registrations.navigation) {
                            return Err(invalid("Missing navigation adapter"));
                        }
                        if registrations.is_some_and(|registrations| {
                            registrations.unsupported_routes.contains(&statement.name)
                        }) {
                            return Err(error("routeUnavailable", "Unsupported route"));
                        }
                    }
                    Ok(())
                })?;
            }
        }
        // Inspect compiled expressions, including inactive branches. A label or
        // quoted handler value containing "host.name" is ordinary text.
        let mut bindings = BTreeSet::new();
        let mut inspect = |expression: &Expr| {
            if let Expr::Access(root, key) = expression
                && matches!(root.as_ref(), Expr::Name(name) if name == "host")
                && let Expr::Value(Value::String(name)) = key.as_ref()
            {
                bindings.insert(name.clone());
            }
        };
        for expression in node.expressions.values() {
            expression.walk(&mut inspect);
        }
        if let Some(path) = node.attributes.get("model") {
            language::expression(path)?.walk(&mut inspect);
        }
        for handler in node.handlers.values() {
            for statement in &handler.statements {
                statement.walk(&mut |statement| {
                    if let Some(value) = &statement.value {
                        value.walk(&mut inspect);
                    }
                    if matches!(statement.kind.as_str(), "set" | "toggle") {
                        language::expression(&statement.name)?.walk(&mut inspect);
                    }
                    Ok(())
                })?;
            }
        }
        for name in bindings {
            if registrations.is_some_and(|registrations| !registrations.bindings.contains(&name)) {
                return Err(invalid("Missing host binding"));
            }
            out.bindings.insert(name);
        }
        for child in &node.children {
            self.reachable(child, visiting, &refs, out, registrations)?;
        }
        Ok(())
    }
}

pub fn validate_portable(input: &str) -> Result<Requirements> {
    CompiledDocument::decode(input)?.validate(None)
}

fn attribute_error(
    node: roxmltree::Node<'_, '_>,
    key: &str,
    mut error: crate::Diagnostic,
) -> crate::Diagnostic {
    let attribute = node
        .attributes()
        .find(|attribute| attribute.name() == key)
        .expect("parsed attribute");
    let range = attribute.range_value();
    let raw = &node.document().input_text()[range.clone()];
    let offset = error
        .location
        .as_deref()
        .and_then(|location| location.strip_prefix("offset "))
        .and_then(|value| value.parse::<usize>().ok())
        .unwrap_or(0);
    let mut authored = 0;
    let mut normalized = 0;
    while authored < raw.len() && normalized < offset {
        let rest = &raw[authored..];
        if rest.starts_with('&') {
            let length = rest.find(';').map(|index| index + 1).unwrap_or(1);
            let entity = &rest[1..length.saturating_sub(1)];
            let character = entity
                .strip_prefix("#x")
                .and_then(|value| u32::from_str_radix(value, 16).ok())
                .or_else(|| {
                    entity
                        .strip_prefix('#')
                        .and_then(|value| value.parse::<u32>().ok())
                })
                .and_then(char::from_u32);
            normalized += character.map(char::len_utf8).unwrap_or(1);
            authored += length;
        } else if rest.starts_with("\r\n") {
            authored += 2;
            normalized += 1;
        } else {
            let character = rest.chars().next().unwrap();
            authored += character.len_utf8();
            normalized += if character == '\r' || character == '\n' || character == '\t' {
                1
            } else {
                character.len_utf8()
            };
        }
    }
    let position = node.document().text_pos_at(range.start + authored);
    error.location = Some(format!(
        "line {}, column {}, {}.{key}, offset {}",
        position.row,
        position.col,
        node.tag_name().name(),
        range.start + authored
    ));
    error
}
