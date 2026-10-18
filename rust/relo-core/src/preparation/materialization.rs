//! A deliberately narrow static proof. A layout wrapper around inert built-ins
//! can disappear from the native hierarchy without changing focus, IME, custom
//! containment or semantics. Unknown/dynamic cases always materialize.
use crate::document::Element;

fn layout_token(token: &str) -> bool {
    // State variants, paint, typography, clipping, motion and arbitrary utility
    // forms are excluded. The normal utility validator still checks syntax.
    !token.contains(':')
        && (matches!(
            token,
            "fill"
                | "flex-1"
                | "flex-auto"
                | "flex-initial"
                | "flex-none"
                | "flex-row"
                | "flex-col"
                | "flex-row-reverse"
                | "flex-col-reverse"
                | "flex-wrap"
                | "flex-nowrap"
                | "flex-wrap-reverse"
                | "grow"
                | "grow-0"
                | "shrink"
                | "shrink-0"
        ) || [
            "w-", "h-", "min-w-", "min-h-", "max-w-", "max-h-", "basis-", "gap-", "gap-x-",
            "gap-y-", "items-", "self-", "justify-", "content-", "p-", "px-", "py-", "pt-", "pb-",
            "pl-", "pr-", "ps-", "pe-", "aspect-",
        ]
        .iter()
        .any(|prefix| token.starts_with(prefix)))
}
fn inert_subtree(element: &Element) -> bool {
    matches!(
        element.tag.as_str(),
        "Row" | "Column" | "View" | "Text" | "Icon" | "Divider" | "Spacer"
    ) && element.handlers.is_empty()
        && !element.attributes.keys().any(|name| {
            matches!(
                name.as_str(),
                "ref"
                    | "show"
                    | "if"
                    | "state"
                    | "model"
                    | "semantics"
                    | "target"
                    | "label"
                    | "accessibilityHint"
            )
        })
        && element.children.iter().all(inert_subtree)
}
pub(super) fn layout_only(element: &Element, resolved_classes: &str) -> bool {
    matches!(element.tag.as_str(), "Row" | "Column" | "View")
        && element.attributes.keys().all(|name| name == "class")
        && resolved_classes.split_whitespace().all(layout_token)
        && element
            .attributes
            .get("class")
            .is_none_or(|classes| classes.split_whitespace().all(layout_token))
        && inert_subtree(element)
}
