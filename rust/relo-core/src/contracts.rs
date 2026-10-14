use crate::{invalid, language::Result};
use serde::{Deserialize, Serialize};
use std::{collections::BTreeMap, sync::OnceLock};

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct BuiltinContract {
    pub props: BTreeMap<String, String>,
    pub required: Vec<String>,
    pub events: Vec<String>,
    pub commands: Vec<String>,
}
pub fn builtins() -> &'static BTreeMap<String, BuiltinContract> {
    static CONTRACTS: OnceLock<BTreeMap<String, BuiltinContract>> = OnceLock::new();
    CONTRACTS.get_or_init(|| {
        serde_json::from_str(include_str!("../../../fixtures/builtin-contracts.json"))
            .expect("reviewed Android contract fixture")
    })
}
pub fn layout_accepts(token: &str) -> bool {
    static PATTERN: OnceLock<regex::Regex> = OnceLock::new();
    PATTERN.get_or_init(||regex::Regex::new(concat!(
        "^(fill|aspect-(square|video)|flex-(row|col)(-reverse)?|flex-(wrap|wrap-reverse|nowrap|1|auto|initial|none)|",
        "grow(-0)?|shrink(-0)?|self-(auto|start|center|end|stretch)|items-(start|center|end|stretch)|",
        "(justify|content)-(start|center|end|between|around|evenly)|content-stretch|",
        "gap(-x|-y)?-(0|[1-9][0-9]{0,2})(\\.5)?|",
        "(w|h|min-w|min-h|max-w|max-h|basis)-(auto|full|1/2|1/3|2/3|1/4|3/4|(0|[1-9][0-9]{0,2})(\\.5)?)|max-(w|h)-none)$"
    )).unwrap()).is_match(token)
}
pub fn validate_classes(classes: &str, tag: &str) -> Result<()> {
    static SPACING: OnceLock<regex::Regex> = OnceLock::new();
    static EXTENDED: OnceLock<regex::Regex> = OnceLock::new();
    let spacing = SPACING.get_or_init(|| {
        regex::Regex::new(r"^p(x|y|t|b|s|e|l|r)?-(0|[1-9][0-9]{0,2})(\.5)?$").unwrap()
    });
    let extended=EXTENDED.get_or_init(||regex::Regex::new(r"^((rc-|text-rc-|bg-rc-|border-rc-|rounded-rc-|font-rc-)[a-z0-9-]+|opacity-(100|[0-9]{1,2}))$").unwrap());
    let colors = [
        "primary",
        "secondary",
        "disabled",
        "background",
        "surface",
        "accent",
        "on-accent",
        "danger",
        "on-danger",
        "surface-disabled",
        "separator",
        "foreground",
        "muted",
        "muted-foreground",
        "card",
        "card-foreground",
        "border",
        "input",
        "ring",
        "accent-foreground",
        "primary-foreground",
        "secondary-foreground",
        "destructive",
        "destructive-foreground",
        "success",
        "on-success",
        "warning",
    ];
    let controls = [
        "fill",
        "flex-1",
        "items-start",
        "items-center",
        "items-end",
        "items-stretch",
        "justify-start",
        "justify-center",
        "justify-end",
        "justify-between",
        "rounded-card",
        "rounded-control",
        "rounded-full",
        "button-prominent",
        "button-plain",
        "button-bordered",
        "input-outlined",
        "input-filled",
        "toggle-default",
        "border",
        "border-0",
        "border-2",
        "rounded-none",
        "rounded-sm",
        "rounded-md",
        "rounded-lg",
        "rounded-xl",
        "rounded-2xl",
        "shadow-sm",
        "shadow-none",
        "font-medium",
        "font-semibold",
        "font-bold",
        "font-normal",
        "text-left",
        "text-center",
        "text-right",
        "line-through",
        "underline",
        "overflow-hidden",
        "aspect-square",
        "aspect-video",
        "animate-spin",
        "animate-pulse",
    ];
    let motion =
        crate::motion::compile(classes, 1 << 31, false).map_err(|message| invalid(&message))?;
    let mut control = false;
    for full in classes.split_whitespace() {
        if motion.recognized.iter().any(|token| token == full) {
            let token = full.rsplit(':').next().unwrap();
            if motion
                .enter
                .iter()
                .chain(&motion.exit)
                .any(|endpoint| endpoint == token)
                && !token.starts_with("scale-")
                && !token.contains("translate-")
                && !token.contains("rotate-")
                && !token.starts_with("origin-")
            {
                validate_classes(token, tag)?;
            } else if full.starts_with("motion-safe:") || full.starts_with("motion-reduce:") {
                validate_classes(full.split_once(':').unwrap().1, tag)?;
            }
            continue;
        }
        let parts = full.split(':').collect::<Vec<_>>();
        if parts.len() > 2 {
            return Err(invalid("Unknown style"));
        }
        let token = parts[parts.len() - 1];
        if parts.len() == 2 {
            let state = parts[0];
            if ![
                "disabled", "invalid", "focused", "pressed", "selected", "expanded",
            ]
            .contains(&state)
                || (![
                    "Button",
                    "TextField",
                    "TextArea",
                    "Toggle",
                    "Pressable",
                    "Checkable",
                    "Range",
                    "Split",
                ]
                .contains(&tag)
                    && state != "selected")
                || (state == "invalid"
                    && !["TextField", "TextArea", "Pressable", "Checkable"].contains(&tag))
            {
                return Err(invalid("Unsupported state style"));
            }
            if layout_accepts(token) {
                return Err(invalid("Layout cannot depend on control state"));
            }
        }
        let color = ["text-", "bg-", "border-"].iter().any(|prefix| {
            token
                .strip_prefix(prefix)
                .is_some_and(|color| colors.contains(&color))
        });
        let font = token.strip_prefix("font-").is_some_and(|font| {
            [
                "large-title",
                "title",
                "headline",
                "body",
                "callout",
                "caption",
                "button",
            ]
            .contains(&font)
        });
        if !(layout_accepts(token)
            || controls.contains(&token)
            || spacing.is_match(token)
            || extended.is_match(token)
            || color
            || font)
        {
            return Err(invalid("Unknown style"));
        }
        if token == "line-through" && tag != "Text" {
            return Err(invalid("Line-through requires Text"));
        }
        let container = ["items-", "justify-", "content-", "gap-"]
            .iter()
            .any(|prefix| token.starts_with(prefix))
            || [
                "flex-row",
                "flex-col",
                "flex-row-reverse",
                "flex-col-reverse",
                "flex-wrap",
                "flex-wrap-reverse",
                "flex-nowrap",
            ]
            .contains(&token);
        if container
            && ![
                "Row",
                "Column",
                "Grid",
                "SelectionGroup",
                "Theme",
                "Direction",
                "Gesture",
                "Split",
            ]
            .contains(&tag)
            && !(tag == "Overlay" && (token.starts_with("items-") || token.starts_with("justify-")))
        {
            return Err(invalid("Flex container style requires container"));
        }
        for (prefix, tags) in [
            ("button-", vec!["Button"]),
            ("input-", vec!["TextField", "TextArea"]),
            ("toggle-", vec!["Toggle"]),
        ] {
            if token.starts_with(prefix) {
                if !tags.contains(&tag) {
                    return Err(invalid("Inapplicable control style"));
                }
                if control {
                    return Err(invalid("Multiple control styles"));
                }
                control = true;
            }
        }
    }
    Ok(())
}
