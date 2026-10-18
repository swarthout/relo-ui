use crate::{
    contracts::builtins,
    error, invalid, json,
    language::{Result, boolean, numeric, record, string},
};
use serde::{Deserialize, Serialize};
use serde_json::{Map, Value, json};
use std::{collections::BTreeMap, sync::Arc};

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct PropValue {
    pub value: Value,
    pub literal: bool,
}
#[derive(Debug, Clone, Default, Serialize, Deserialize)]
pub struct Theme {
    pub colors: Arc<Map<String, Value>>,
    pub radii: Arc<Map<String, Value>>,
    pub fonts: Arc<Map<String, Value>>,
    pub recipes: Arc<Map<String, Value>>,
    #[serde(default)]
    pub motion: crate::motion::Policy,
}
impl PartialEq for PropValue {
    fn eq(&self, other: &Self) -> bool {
        self.literal == other.literal
            && crate::preparation::equality::value(&self.value, &other.value)
    }
}
impl PartialEq for Theme {
    fn eq(&self, other: &Self) -> bool {
        use crate::preparation::equality::record;
        self.motion == other.motion
            && record(&self.colors, &other.colors)
            && record(&self.radii, &other.radii)
            && record(&self.fonts, &other.fonts)
            && record(&self.recipes, &other.recipes)
    }
}
fn token_name(name: &str) -> bool {
    !name.is_empty()
        && name.len() <= 64
        && name.as_bytes()[0].is_ascii_lowercase()
        && name
            .bytes()
            .all(|byte| byte.is_ascii_lowercase() || byte.is_ascii_digit() || byte == b'-')
}
fn recipe_classes(value: &Value) -> Result<String> {
    let fields = record(value)?;
    if fields.len() > 12 {
        return Err(invalid("Recipe property limit"));
    }
    let mut classes = vec![];
    for (key, value) in fields {
        let token = match key.as_str() {
            "foreground" | "background" | "borderColor" | "radius" | "font" => {
                let name = string(value)?;
                if !token_name(name) {
                    return Err(invalid("Invalid recipe token"));
                }
                let prefix = match key.as_str() {
                    "foreground" => "text",
                    "background" => "bg",
                    "borderColor" => "border",
                    "radius" => "rounded",
                    _ => "font",
                };
                format!("{prefix}-{name}")
            }
            "opacity" => {
                let n = numeric(value)?;
                if !(0.0..=1.0).contains(&n) {
                    return Err(invalid("Invalid opacity"));
                }
                format!("opacity-{}", (n * 100.0).round() as i32)
            }
            "borderWidth" => {
                let n = numeric(value)?;
                if ![0.0, 1.0, 2.0].contains(&n) {
                    return Err(invalid("Invalid border width"));
                }
                if n == 1.0 {
                    "border".into()
                } else {
                    format!("border-{}", n as i32)
                }
            }
            "weight" => {
                let name = string(value)?;
                if !["normal", "medium", "semibold", "bold"].contains(&name) {
                    return Err(invalid("Invalid weight"));
                }
                format!("font-{name}")
            }
            _ => return Err(invalid("Unknown recipe property")),
        };
        classes.push(token);
    }
    Ok(classes.join(" "))
}
impl Theme {
    pub fn merging(&self, tokens: &Map<String, Value>) -> Result<Self> {
        let mut result = self.clone();
        for (family, entries) in tokens {
            if !["colors", "radii", "fonts", "recipes"].contains(&family.as_str()) {
                return Err(invalid("Unknown theme family"));
            }
            let entries = record(entries)?;
            if entries.len() > 128 {
                return Err(invalid("Theme dictionary limit"));
            }
            for (name, item) in entries {
                if !token_name(name) {
                    return Err(invalid("Invalid theme token"));
                }
                let value = match family.as_str() {
                    "colors" => {
                        let variants = item.as_object().cloned().unwrap_or_else(|| {
                            Map::from_iter([
                                ("light".into(), item.clone()),
                                ("dark".into(), item.clone()),
                            ])
                        });
                        if variants.is_empty()
                            || variants.keys().any(|key| key != "light" && key != "dark")
                        {
                            return Err(invalid("Invalid theme color"));
                        }
                        for value in variants.values() {
                            let color = string(value)?;
                            if ![7, 9].contains(&color.len())
                                || !color.starts_with('#')
                                || !color[1..].bytes().all(|c| c.is_ascii_hexdigit())
                            {
                                return Err(invalid("Invalid theme color"));
                            }
                        }
                        Value::Object(variants)
                    }
                    "radii" | "fonts" => {
                        let number = numeric(item)?;
                        if !(0.0..=256.0).contains(&number) || family == "fonts" && number < 8.0 {
                            return Err(invalid("Invalid theme geometry"));
                        }
                        item.clone()
                    }
                    "recipes" => {
                        let buckets = record(item)?;
                        if buckets.is_empty()
                            || buckets.keys().any(|key| {
                                ![
                                    "base", "selected", "expanded", "pressed", "focused",
                                    "invalid", "disabled",
                                ]
                                .contains(&key.as_str())
                            })
                        {
                            return Err(invalid("Invalid recipe states"));
                        }
                        for value in buckets.values() {
                            recipe_classes(value)?;
                        }
                        item.clone()
                    }
                    _ => return Err(invalid("Unknown theme field")),
                };
                match family.as_str() {
                    "colors" => Arc::make_mut(&mut result.colors).insert(name.clone(), value),
                    "radii" => Arc::make_mut(&mut result.radii).insert(name.clone(), value),
                    "fonts" => Arc::make_mut(&mut result.fonts).insert(name.clone(), value),
                    _ => Arc::make_mut(&mut result.recipes).insert(name.clone(), value),
                };
            }
        }
        Ok(result)
    }
    pub fn validate_tokens(&self, classes: &str) -> Result<()> {
        for full in classes.split_whitespace() {
            let token = full.rsplit(':').next().unwrap();
            for prefix in ["text-", "bg-", "border-", "rounded-", "font-"] {
                if token.starts_with(&format!("{prefix}rc-")) {
                    let name = &token[prefix.len()..];
                    let family = match prefix {
                        "rounded-" => &self.radii,
                        "font-" => &self.fonts,
                        _ => &self.colors,
                    };
                    if !family.contains_key(name) {
                        return Err(invalid("Undefined scoped token"));
                    }
                }
            }
            if token.starts_with("rc-") && !self.recipes.contains_key(token) {
                return Err(invalid("Undefined recipe"));
            }
        }
        Ok(())
    }
    pub fn expand(&self, classes: &str, control: bool) -> Result<String> {
        let mut bases = vec![];
        let mut states = vec![];
        let mut utilities = vec![];
        for token in classes.split_whitespace() {
            if let Some(recipe) = self.recipes.get(token).and_then(Value::as_object) {
                if let Some(base) = recipe.get("base") {
                    bases.push(recipe_classes(base)?);
                }
                if control {
                    for state in [
                        "selected", "expanded", "pressed", "focused", "invalid", "disabled",
                    ] {
                        if let Some(value) = recipe.get(state) {
                            for token in recipe_classes(value)?.split_whitespace() {
                                states.push(format!("{state}:{token}"));
                            }
                        }
                    }
                }
            } else {
                utilities.push(token.to_owned());
            }
        }
        bases.extend(states);
        bases.extend(utilities);
        Ok(bases.join(" "))
    }
}

pub fn validate_builtin(
    tag: &str,
    props: &BTreeMap<String, PropValue>,
) -> Result<Map<String, Value>> {
    let contract = builtins()
        .get(tag)
        .ok_or_else(|| invalid("Unknown built-in"))?;
    if contract.required.iter().any(|key| !props.contains_key(key)) {
        return Err(invalid("Missing required component prop"));
    }
    let mut values = Map::new();
    for (name, prop) in props {
        let kind = contract
            .props
            .get(name)
            .ok_or_else(|| invalid("Unknown component prop"))?;
        let value = if prop.literal
            && ["boolean", "integer", "nonnegativeInteger", "number"].contains(&kind.as_str())
        {
            json::decode(string(&prop.value)?).map_err(|_| invalid("Invalid literal prop"))?
        } else {
            prop.value.clone()
        };
        match kind.as_str() {
            "string" => {
                string(&value)?;
            }
            "nullableString" => {
                if !value.is_null() {
                    string(&value)?;
                }
            }
            "boolean" => {
                boolean(&value)?;
            }
            "integer" | "nonnegativeInteger" => {
                let n = numeric(&value)?;
                let min = if kind == "integer" { 1.0 } else { 0.0 };
                if n < min || n > i32::MAX as f64 || n.fract() != 0.0 {
                    return Err(invalid("Expected bounded integer"));
                }
            }
            "number" => {
                numeric(&value)?;
            }
            "record" => {
                record(&value)?;
            }
            "list" if !value.is_array() => {
                return Err(invalid("Expected list"));
            }
            _ => (),
        }
        values.insert(name.clone(), value);
    }
    let choice = |name: &str, choices: &[&str]| -> Result<()> {
        if let Some(value) = values.get(name)
            && !choices.contains(&string(value)?)
        {
            return Err(invalid("Invalid semantic prop"));
        }
        Ok(())
    };
    let n = |name: &str, default: f64| -> Result<f64> {
        values.get(name).map(numeric).unwrap_or(Ok(default))
    };
    let true_value = |name: &str| values.get(name) == Some(&Value::Bool(true));
    choice(
        "semantics",
        &[
            "none",
            "heading",
            "table",
            "row",
            "cell",
            "columnHeader",
            "rowHeader",
        ],
    )?;
    if tag == "Column"
        && values.contains_key("columns")
        && (values.get("semantics").and_then(Value::as_str) != Some("table")
            || !(1.0..=32.0).contains(&n("columns", 3.0)?))
    {
        return Err(invalid("Columns require bounded table scope"));
    }
    if ["TextField", "TextArea"].contains(&tag) {
        choice(
            "keyboard",
            &["default", "email", "number", "decimal", "phone"],
        )?;
        choice(
            "contentType",
            &[
                "none",
                "name",
                "email",
                "username",
                "password",
                "newPassword",
                "oneTimeCode",
            ],
        )?;
        choice("presentation", &["labeled", "editor"])?;
        if values
            .get("contentType")
            .and_then(Value::as_str)
            .is_some_and(|value| ["password", "newPassword"].contains(&value))
            && !true_value("secure")
        {
            return Err(invalid("Password fields require secure=true"));
        }
    }
    choice("axis", &["vertical", "horizontal"])?;
    choice("fit", &["contain", "cover"])?;
    match tag {
        "Icon" => {
            if values.contains_key("name") == values.contains_key("paths") {
                return Err(invalid("Icon requires exactly one of name or paths"));
            }
            if let Some(name) = values.get("name")
                && ![
                    "search",
                    "heart",
                    "heart.fill",
                    "suitcase",
                    "ski",
                    "gift",
                    "tag",
                    "news",
                    "shield",
                    "bell",
                    "menu",
                    "back",
                    "more",
                    "check",
                    "star",
                    "circle",
                    "person",
                ]
                .contains(&string(name)?)
            {
                return Err(invalid("Unknown icon"));
            }
            if let Some(paths) = values.get("paths") {
                let paths = paths.as_array().ok_or_else(|| invalid("Expected paths"))?;
                let strings = paths
                    .iter()
                    .map(|value| Ok(string(value)?.to_owned()))
                    .collect::<Result<Vec<_>>>()?;
                crate::icon::parse(&strings)?;
                if let Some(box_value) = values.get("viewBox") {
                    let numbers = box_value
                        .as_array()
                        .ok_or_else(|| invalid("Invalid viewBox"))?
                        .iter()
                        .map(numeric)
                        .collect::<Result<Vec<_>>>()?;
                    if numbers.len() != 4
                        || numbers.iter().any(|n| n.abs() > 4096.0)
                        || numbers[2] < 1.0
                        || numbers[3] < 1.0
                    {
                        return Err(invalid("Invalid icon viewBox"));
                    }
                }
                if !(0.0..=32.0).contains(&n("strokeWidth", 2.0)?) {
                    return Err(invalid("Stroke width limit"));
                }
                choice("fill", &["none", "currentColor"])?;
                choice("stroke", &["none", "currentColor"])?;
                choice("lineCap", &["round", "butt", "square"])?;
                choice("lineJoin", &["round", "miter", "bevel"])?;
                choice("fillRule", &["nonzero", "evenodd"])?;
            } else if [
                "viewBox",
                "strokeWidth",
                "fill",
                "stroke",
                "lineCap",
                "lineJoin",
                "fillRule",
            ]
            .iter()
            .any(|key| values.contains_key(*key))
            {
                return Err(invalid("Path appearance requires paths"));
            }
        }
        "Theme" => {
            if let Some(policy) = values.get("motion")
                && !["system", "reduced", "off"].contains(&string(policy)?)
            {
                return Err(invalid("Invalid motion policy"));
            }
            Theme::default().merging(record(&values["tokens"])?)?;
        }
        "View" => {
            if values
                .get("part")
                .is_some_and(|value| !value.as_str().is_some_and(token_name))
            {
                return Err(invalid("Invalid layout part"));
            }
        }
        "Text" => choice("live", &["off", "polite", "assertive"])?,
        "Image" => choice("placeholder", &["default", "none"])?,
        "Direction" => choice("value", &["ltr", "rtl"])?,
        "Grid" => {
            if !(1.0..=32.0).contains(&n("columns", 1.0)?)
                || !(0.0..=4096.0).contains(&n("gap", 0.0)?)
            {
                return Err(invalid("Grid geometry limit"));
            }
        }
        "Popup" => {
            choice("mode", &["modal", "anchored", "edge", "notification"])?;
            choice("side", &["top", "bottom", "left", "right"])?;
            if let Some(detents) = values.get("detents") {
                let numbers = detents
                    .as_array()
                    .ok_or_else(|| invalid("Expected detents"))?
                    .iter()
                    .map(numeric)
                    .collect::<Result<Vec<_>>>()?;
                let mode = values.get("mode").and_then(Value::as_str);
                let side = values
                    .get("side")
                    .and_then(Value::as_str)
                    .unwrap_or("bottom");
                if mode != Some("edge")
                    || !["top", "bottom"].contains(&side)
                    || !(1..=8).contains(&numbers.len())
                    || numbers.iter().any(|n| !(0.1..=1.0).contains(n))
                    || numbers.windows(2).any(|pair| pair[0] >= pair[1])
                    || n("detent", 0.0)? >= numbers.len() as f64
                {
                    return Err(invalid("Invalid popup detents"));
                }
            } else if values.contains_key("detent") {
                return Err(invalid("Detent requires detents"));
            }
            if values.get("mode").and_then(Value::as_str) == Some("anchored")
                && values
                    .get("anchor")
                    .and_then(Value::as_str)
                    .is_none_or(str::is_empty)
            {
                return Err(invalid("Anchored Popup requires local ref"));
            }
        }
        "Checkable" => {
            choice("role", &["checkbox", "radio", "switch", "toggle"])?;
            if let Some(value) = values.get("value")
                && !value.is_null()
            {
                boolean(value)?;
            }
        }
        "Pressable" => choice("role", &["button", "link", "tab", "menuitem", "radio"])?,
        "SelectionGroup" => {
            choice("mode", &["single", "multiple", "focus"])?;
            choice("orientation", &["horizontal", "vertical", "grid"])?;
            choice("activation", &["automatic", "manual"])?;
            if !(1.0..=32.0).contains(&n("columns", 1.0)?) {
                return Err(invalid("Focus grid column limit"));
            }
        }
        "Divider" => choice("orientation", &["horizontal", "vertical"])?,
        "Gesture" => {
            choice("kind", &["longPress", "drag"])?;
            if !(0.0..=2.0).contains(&n("duration", 0.5)?) {
                return Err(invalid("Gesture duration limit"));
            }
        }
        "Scroll" => {
            choice("pageExtent", &["content", "viewport"])?;
            choice("follow", &["none", "end"])?;
            if true_value("paging")
                && values.get("axis").and_then(Value::as_str) != Some("horizontal")
            {
                return Err(invalid("Paging requires horizontal Scroll"));
            }
            if (values.contains_key("page")
                || values.get("pageExtent").and_then(Value::as_str) == Some("viewport"))
                && !true_value("paging")
            {
                return Err(invalid("Page requires paged Scroll"));
            }
            if values.get("follow").and_then(Value::as_str) == Some("end")
                && values.get("axis").and_then(Value::as_str) == Some("horizontal")
            {
                return Err(invalid("Follow requires vertical Scroll"));
            }
        }
        "Scrollbar" => {
            if !(0.0..=1.0).contains(&n("value", 0.0)?)
                || !(0.0..=1.0).contains(&n("thumbFraction", 1.0)?)
                || n("thumbFraction", 1.0)? <= 0.0
            {
                return Err(invalid("Invalid scrollbar geometry"));
            }
        }
        "Split" => {
            choice("orientation", &["horizontal", "vertical"])?;
            let min = n("min", 10.0)?;
            let max = n("max", 90.0)?;
            if min < 0.0 || max > 100.0 || min >= max || !(min..=max).contains(&n("value", 50.0)?) {
                return Err(invalid("Invalid splitter"));
            }
        }
        "Range" | "Meter" => {
            let min = n("min", 0.0)?;
            let max = n("max", 100.0)?;
            if min >= max || min.abs() > 1e6 || max.abs() > 1e6 {
                return Err(invalid("Invalid range bounds"));
            }
            if tag == "Range" {
                let step = n("step", 1.0)?;
                if step <= 0.0 || step > max - min {
                    return Err(invalid("Invalid step"));
                }
                let value = values.get("value").cloned().unwrap_or(json!(min));
                let list = value.as_array().cloned().unwrap_or(vec![value]);
                let numbers = list.iter().map(numeric).collect::<Result<Vec<_>>>()?;
                if !(1..=2).contains(&numbers.len())
                    || numbers.iter().any(|n| !(min..=max).contains(n))
                    || numbers.len() == 2 && numbers[0] > numbers[1]
                {
                    return Err(invalid("Invalid range value"));
                }
            } else if let Some(value) = values.get("value")
                && !value.is_null()
                && !(min..=max).contains(&numeric(value)?)
            {
                return Err(invalid("Invalid progress"));
            }
        }
        "RichText" => {
            if let Some(runs) = values.get("runs") {
                let runs = runs.as_array().ok_or_else(|| invalid("Expected runs"))?;
                if runs.len() > 512 {
                    return Err(error("limitExceeded", "RichText run limit"));
                }
                for item in runs {
                    let run = record(item)?;
                    if run.keys().any(|key| {
                        !["text", "bold", "italic", "code", "url"].contains(&key.as_str())
                    }) {
                        return Err(invalid("Invalid rich text run"));
                    }
                    string(
                        run.get("text")
                            .ok_or_else(|| invalid("Run requires text"))?,
                    )?;
                    for flag in ["bold", "italic", "code"] {
                        if let Some(value) = run.get(flag) {
                            boolean(value)?;
                        }
                    }
                    if let Some(value) = run.get("url") {
                        let url = string(value)?;
                        let scheme = url.split(':').next().unwrap_or("").to_ascii_lowercase();
                        if !["https", "mailto"].contains(&scheme.as_str())
                            || url.chars().any(char::is_whitespace)
                        {
                            return Err(invalid("Unsafe rich text link"));
                        }
                    }
                }
            }
        }
        _ => (),
    }
    Ok(values)
}
