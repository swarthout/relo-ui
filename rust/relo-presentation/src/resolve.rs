//! Shared lowering of resolved utilities. Hosts own typography, native control
//! chrome and paint; they supply physical insets after resolving state/direction.
use crate::{
    Result,
    style::{Align, Display, Justify, LayoutStyle, Length, Track},
};
use serde::Deserialize;
use serde_json::{Map, Value};
use std::collections::BTreeMap;

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum Paging {
    Wrapper,
    Strip(u16),
    Page(u16),
}

#[derive(Deserialize)]
#[serde(default, deny_unknown_fields, rename_all = "camelCase")]
pub struct StyleInput {
    pub kind: String,
    pub classes: String,
    pub props: Map<String, Value>,
    pub padding: [f32; 4],
    pub border: [f32; 4],
    pub rtl: bool,
    pub shown: bool,
    pub stacked: bool,
    pub paging: Option<Paging>,
    pub split_handle: f32,
    pub fill_width: bool,
    pub fill_height: bool,
    pub scroll_child: bool,
    pub minimum_height: f32,
}
impl Default for StyleInput {
    fn default() -> Self {
        Self {
            kind: "View".into(),
            classes: String::new(),
            props: Map::new(),
            padding: [0.0; 4],
            border: [0.0; 4],
            rtl: false,
            shown: true,
            stacked: false,
            paging: None,
            split_handle: 8.0,
            fill_width: false,
            fill_height: false,
            scroll_child: false,
            minimum_height: 0.0,
        }
    }
}
pub fn resolve(input: &StyleInput) -> Result<LayoutStyle> {
    lower(input, &relo_core::layout_style::parse(&input.classes))
}

/// Attachment-owned, bounded utility parsing. Only immutable class text and
/// numeric parser results are retained; candidate/host objects never enter it.
const STYLE_ENTRIES: usize = 512;
const STYLE_BYTES: usize = 512 * 1024;
struct ParsedStyle {
    value: Value,
    bytes: usize,
}
#[derive(Default)]
pub(crate) struct StyleResolver {
    parsed: BTreeMap<String, ParsedStyle>,
    bytes: usize,
}
impl StyleResolver {
    pub fn resolve(&mut self, input: &StyleInput) -> Result<LayoutStyle> {
        if let Some(parsed) = self.parsed.get(&input.classes) {
            return lower(input, &parsed.value);
        }
        let parsed = relo_core::layout_style::parse(&input.classes);
        let style = lower(input, &parsed)?;
        let bytes = input.classes.len() + parsed.to_string().len() * 4 + 256;
        if bytes <= STYLE_BYTES {
            while !self.parsed.is_empty()
                && (self.parsed.len() >= STYLE_ENTRIES || self.bytes + bytes > STYLE_BYTES)
            {
                self.bytes -= self.parsed.pop_first().unwrap().1.bytes;
            }
            self.bytes += bytes;
            self.parsed.insert(
                input.classes.clone(),
                ParsedStyle {
                    value: parsed,
                    bytes,
                },
            );
        }
        Ok(style)
    }
}
fn lower(input: &StyleInput, parsed: &Value) -> Result<LayoutStyle> {
    let length = |name: &str| {
        parsed[name]["fixed"]
            .as_f64()
            .map(|n| Length::Fixed(n as f32))
            .or_else(|| {
                parsed[name]["fraction"]
                    .as_f64()
                    .map(|n| Length::Percent(n as f32))
            })
            .unwrap_or(Length::Auto)
    };
    let align = |name: &str| match parsed[name].as_str() {
        Some("start") => Align::Start,
        Some("center") => Align::Center,
        Some("end") => Align::End,
        Some("baseline") => Align::Baseline,
        _ => Align::Stretch,
    };
    let justify = |name: &str| match parsed[name].as_str() {
        Some("center") => Justify::Center,
        Some("end") => Justify::End,
        Some("between") => Justify::Between,
        Some("around") => Justify::Around,
        Some("evenly") => Justify::Evenly,
        _ => Justify::Start,
    };
    let horizontal = parsed["horizontal"].as_bool().unwrap_or(
        input.kind == "Row"
            || input.kind == "SelectionGroup"
                && input
                    .props
                    .get("orientation")
                    .and_then(Value::as_str)
                    .is_none_or(|orientation| orientation == "horizontal"),
    );
    let mut style = LayoutStyle {
        hidden: !input.shown,
        display: if input.kind == "Grid" {
            Display::Grid
        } else if input.kind == "Overlay" {
            Display::Overlay
        } else if horizontal {
            Display::Row
        } else {
            Display::Column
        },
        width: length("width"),
        height: length("height"),
        min_width: length("minWidth"),
        min_height: length("minHeight"),
        max_width: length("maxWidth"),
        max_height: length("maxHeight"),
        basis: length("basis"),
        grow: parsed["grow"].as_f64().unwrap() as f32,
        shrink: parsed["shrink"].as_f64().unwrap() as f32,
        aspect: parsed["aspect"].as_f64().map(|n| n as f32),
        padding: input.padding,
        border: input.border,
        gap_x: parsed["gapX"].as_f64().unwrap() as f32,
        gap_y: parsed["gapY"].as_f64().unwrap() as f32,
        align: align("align"),
        align_self: parsed["self"].as_str().map(|_| align("self")),
        justify: justify("justify"),
        content: if parsed["stretchLines"] == true {
            Justify::Stretch
        } else {
            justify("content")
        },
        wrap: parsed["wrap"] == true,
        reverse: parsed["reverse"] == true,
        wrap_reverse: parsed["wrapReverse"] == true,
        rtl: input.rtl,
        stacked: input.stacked,
        ..Default::default()
    };
    // CSS/Tailwind flex: 1 is 1 1 0%, whose basis becomes intrinsic on an
    // indefinite axis. Preserve the utility surface while removing host hacks.
    for token in input.classes.split_whitespace() {
        match token {
            "flex-1" => style.basis = Length::Percent(0.0),
            "flex-auto" | "flex-initial" | "flex-none" => style.basis = Length::Auto,
            _ if token.starts_with("basis-") => style.basis = length("basis"),
            _ => {}
        }
    }
    if input.kind == "Grid" {
        let columns = input
            .props
            .get("columns")
            .and_then(Value::as_u64)
            .unwrap_or(1);
        if columns == 0 || columns > 128 {
            return Err(crate::PresentationError("Invalid grid columns".into()));
        }
        style.columns = vec![Track::Fraction(1.0); columns as usize];
        if let Some(gap) = input.props.get("gap").and_then(Value::as_f64) {
            style.gap_x = gap as f32;
            style.gap_y = gap as f32;
        }
    }
    if input.kind == "Scroll" || input.kind == "List" {
        style.scroll_x = input.kind == "Scroll"
            && input.props.get("axis").and_then(Value::as_str) == Some("horizontal");
        style.scroll_y = !style.scroll_x;
        if style.scroll_x {
            style.display = Display::Row;
        }
    }
    if input.kind == "Split" {
        let fraction = input
            .props
            .get("value")
            .and_then(Value::as_f64)
            .unwrap_or(50.0) as f32
            / 100.0;
        if !(0.0..=1.0).contains(&fraction) {
            return Err(crate::PresentationError("Invalid split value".into()));
        }
        let tracks = vec![
            Track::Fraction(fraction),
            Track::Fixed(input.split_handle),
            Track::Fraction(1.0 - fraction),
        ];
        style.display = Display::Grid;
        if input.props.get("orientation").and_then(Value::as_str) == Some("vertical") {
            style.rows = tracks;
        } else {
            style.columns = tracks;
        }
    }
    if let Some(paging) = &input.paging {
        let pages = match paging {
            Paging::Wrapper => 1,
            Paging::Strip(pages) | Paging::Page(pages) => *pages,
        };
        if pages == 0 || pages > 10_000 {
            return Err(crate::PresentationError(
                "Invalid viewport page count".into(),
            ));
        }
        style.width = Length::Percent(match paging {
            Paging::Strip(_) => pages as f32,
            Paging::Page(_) => 1.0 / pages as f32,
            Paging::Wrapper => 1.0,
        });
        style.shrink = 0.0;
    }
    if !input.minimum_height.is_finite() || input.minimum_height < 0.0 {
        return Err(crate::PresentationError(
            "Invalid native minimum height".into(),
        ));
    }
    if input.fill_width && style.width == Length::Auto {
        style.width = Length::Percent(1.0);
    }
    if input.fill_height && style.height == Length::Auto {
        style.height = Length::Percent(1.0);
    }
    if input.scroll_child {
        style.shrink = 0.0;
    }
    if input.minimum_height > 0.0 && style.min_height == Length::Auto {
        style.min_height = Length::Fixed(input.minimum_height);
    }
    if input.kind == "Popup" {
        style.width = Length::Fixed(0.0);
        style.height = Length::Fixed(0.0);
        style.padding = [0.0; 4];
        style.border = [0.0; 4];
    }
    style.lower()?;
    Ok(style)
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn cached_utility_parsing_is_bounded_and_keeps_per_node_policy_independent() {
        let mut resolver = StyleResolver::default();
        let mut input = StyleInput {
            classes: "flex-1 p-2".into(),
            ..Default::default()
        };
        assert_eq!(resolver.resolve(&input).unwrap().width, Length::Auto);
        input.fill_width = true;
        assert_eq!(
            resolver.resolve(&input).unwrap().width,
            Length::Percent(1.0)
        );
        assert_eq!(resolver.parsed.len(), 1);
        for width in 0..1000 {
            input.classes = format!("w-{width}");
            resolver.resolve(&input).unwrap();
        }
        assert!(resolver.parsed.len() <= 512);
        assert!(resolver.bytes <= 512 * 1024);
    }
}
