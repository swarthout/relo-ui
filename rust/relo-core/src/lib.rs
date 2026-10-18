//! Experimental envelope/XML-structure validation, not full Relo validation.
mod class_tokens;
mod clock;
pub mod contracts;
pub mod document;
pub mod icon;
mod json;
pub mod language;
pub mod layout;
pub mod layout_style;
pub mod motion;
pub mod preparation;
pub mod primitives;
mod source_map;

use roxmltree::{Document, Node, ParsingOptions};
use serde::{Deserialize, Serialize};
use std::collections::HashSet;

pub const MAX_INPUT_BYTES: usize = 8 * 1024 * 1024;
const MAX_SOURCE_BYTES: usize = 1024 * 1024;
const STRUCTURAL: &[&str] = &["UI", "Component", "For", "Item", "Empty", "Slot", "Fill"];

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
pub struct Diagnostic {
    pub code: String,
    pub message: String,
    pub location: Option<String>,
}

#[derive(Debug, Clone, Serialize, PartialEq, Eq)]
pub struct ValidationReport {
    /// True only for the checks named by scope. This is not mountability.
    pub valid: bool,
    pub scope: String,
    pub complete: bool,
    pub diagnostics: Vec<Diagnostic>,
    pub node_count: u32,
}

impl ValidationReport {
    fn from_result(result: Result<u32, Diagnostic>) -> Self {
        let (valid, diagnostics, node_count) = match result {
            Ok(count) => (true, vec![], count),
            Err(error) => (false, vec![error], 0),
        };
        Self {
            valid,
            scope: "envelope-xml-structure".into(),
            complete: false,
            diagnostics,
            node_count,
        }
    }
}

pub(crate) fn error(code: &str, message: &str) -> Diagnostic {
    Diagnostic {
        code: code.into(),
        message: message.into(),
        location: None,
    }
}

pub(crate) fn invalid(message: &str) -> Diagnostic {
    error("invalidArguments", message)
}

fn at(node: Node<'_, '_>, message: &str) -> Diagnostic {
    let position = node.document().text_pos_at(node.range().start);
    Diagnostic {
        location: Some(format!("line {}, column {}", position.row, position.col)),
        ..invalid(message)
    }
}

/// Validate a UTF-8 JSON envelope without normalizing or repairing its source.
pub fn validate_document(document_json: &str) -> ValidationReport {
    ValidationReport::from_result(decode_document(document_json))
}

/// Bare XML is explicit; JSON and XML are never guessed from input contents.
pub fn validate_source(source: &str) -> ValidationReport {
    ValidationReport::from_result(check_xml(source))
}

fn decode_document(input: &str) -> Result<u32, Diagnostic> {
    if input.len() > MAX_INPUT_BYTES {
        return Err(error("limitExceeded", "JSON size limit"));
    }
    let envelope = json::decode(input).map_err(|failure| {
        let nesting_limit = failure.to_string().starts_with("JSON nesting limit");
        Diagnostic {
            location: Some(format!(
                "line {}, column {}",
                failure.line(),
                failure.column()
            )),
            ..error(
                if nesting_limit {
                    "limitExceeded"
                } else {
                    "invalidArguments"
                },
                if nesting_limit {
                    "JSON nesting limit"
                } else {
                    "Invalid JSON or duplicate key"
                },
            )
        }
    })?;
    let envelope = envelope
        .as_object()
        .ok_or_else(|| invalid("Envelope must be a record"))?;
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
    if envelope.get("data").is_some_and(|value| !value.is_object()) {
        return Err(invalid("data must be a record"));
    }
    let source = envelope
        .get("source")
        .and_then(|value| value.as_str())
        .ok_or_else(|| invalid("Missing or non-string source"))?;
    check_xml(source)
}

pub fn identifier(value: &str) -> bool {
    let mut bytes = value.bytes();
    bytes
        .next()
        .is_some_and(|byte| byte.is_ascii_alphabetic() || byte == b'_')
        && bytes.all(|byte| byte.is_ascii_alphanumeric() || byte == b'_')
        && ![
            "let", "be", "set", "to", "toggle", "call", "with", "into", "emit", "navigate",
            "present", "dismiss", "if", "then", "else", "try", "catch", "finally", "end", "return",
            "true", "false", "null", "not", "and", "or",
        ]
        .contains(&value)
}

fn elements<'a, 'input>(node: Node<'a, 'input>) -> Vec<Node<'a, 'input>> {
    node.children().filter(Node::is_element).collect()
}

fn check_xml(source: &str) -> Result<u32, Diagnostic> {
    if source.len() > MAX_SOURCE_BYTES {
        return Err(error("limitExceeded", "Source size limit"));
    }
    // Match the existing clients' conservative DTD/entity guard, including empty DTDs.
    let lower = source.to_ascii_lowercase();
    if lower.split("<!").skip(1).any(|part| {
        let part = part.trim_start();
        part.starts_with("doctype") || part.starts_with("entity")
    }) {
        return Err(invalid("DTD and entities are forbidden"));
    }
    let document = Document::parse_with_options(
        source,
        ParsingOptions {
            allow_dtd: false,
            // Includes comments/text, unlike the portable 10,000-element limit below.
            // Separate conservative allocation guard for this experiment.
            nodes_limit: 50_000,
            ..ParsingOptions::default()
        },
    )
    .map_err(|failure| Diagnostic {
        location: Some(format!(
            "line {}, column {}",
            failure.pos().row,
            failure.pos().col
        )),
        ..match failure {
            roxmltree::Error::NodesLimitReached => error("limitExceeded", "XML allocation limit"),
            _ => invalid("Invalid XML"),
        }
    })?;
    let mut count = 0;
    for node in document.descendants() {
        if node.is_text() && !node.text().unwrap_or("").trim().is_empty() {
            return Err(at(node, "Text must use a Text element"));
        }
        if !node.is_element() {
            continue;
        }
        count += 1;
        if count > 10_000 || node.ancestors().filter(Node::is_element).count() > 64 {
            return Err(error("limitExceeded", "XML complexity limit"));
        }
        if !identifier(node.tag_name().name())
            || node.tag_name().namespace().is_some()
            || node
                .attributes()
                .any(|attribute| attribute.namespace().is_some())
            || node.namespaces().len() != 0
        {
            return Err(at(node, "Invalid element name or namespace"));
        }
    }
    let top = document.root_element();
    let root = if top.tag_name().name() == "UI" {
        let children = elements(top);
        if top.attributes().len() != 0
            || children.is_empty()
            || children
                .last()
                .is_some_and(|node| node.tag_name().name() == "Component")
            || children[..children.len() - 1]
                .iter()
                .any(|node| node.tag_name().name() != "Component")
        {
            return Err(at(
                top,
                "UI requires definitions followed by one rendered root",
            ));
        }
        let mut names = HashSet::new();
        for definition in &children[..children.len() - 1] {
            let name = definition.attribute("name").unwrap_or("");
            let body = elements(*definition);
            if !identifier(name)
                || !names.insert(name)
                || definition
                    .attributes()
                    .any(|attribute| !["name", "props"].contains(&attribute.name()))
                || body.len() != 1
            {
                return Err(at(*definition, "Invalid or duplicate Component definition"));
            }
            check_rendered_root(body[0])?;
        }
        *children.last().expect("nonempty children checked above")
    } else {
        top
    };
    check_rendered_root(root)?;
    Ok(count)
}

fn check_rendered_root(root: Node<'_, '_>) -> Result<(), Diagnostic> {
    if STRUCTURAL.contains(&root.tag_name().name()) {
        return Err(at(root, "A rendered root is required"));
    }
    if let Some(nested) = root
        .descendants()
        .find(|node| node.is_element() && ["UI", "Component"].contains(&node.tag_name().name()))
    {
        return Err(at(nested, "Nested document/definition"));
    }
    Ok(())
}

/// Strict bounded values for internal transports; preserves scalar key identity.
pub fn decode_value(input: &str) -> Result<serde_json::Value, Diagnostic> {
    if input.len() > MAX_INPUT_BYTES {
        return Err(error("limitExceeded", "Input byte limit"));
    }
    json::decode(input).map_err(|_| invalid("Invalid JSON value"))
}

/// SDK-owned graph/layout transport only. Public input values retain depth 64.
#[doc(hidden)]
pub fn decode_engine_value(input: &str) -> Result<serde_json::Value, Diagnostic> {
    if input.len() > MAX_INPUT_BYTES {
        return Err(error("limitExceeded", "Input byte limit"));
    }
    json::decode_with_limit(input, 512).map_err(|_| invalid("Invalid engine JSON value"))
}

pub mod runtime;

pub mod server;
