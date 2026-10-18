//! Shared lowering of resolved utilities. Hosts own typography, native control
//! chrome and paint; they supply physical insets after resolving state/direction.
use crate::{
    Result,
    style::{Align, Display, Justify, LayoutStyle, Length, Track},
};
use serde::Deserialize;
use serde_json::{Map, Value};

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
        }
    }
}
pub fn resolve(input: &StyleInput) -> Result<LayoutStyle> {
    let parsed = relo_core::layout_style::parse(&input.classes);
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
        display: if !input.shown {
            Display::None
        } else if input.kind == "Grid" {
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
    }
    style.lower()?;
    Ok(style)
}
