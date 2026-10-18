//! The finite Tailwind-style token grammar. No regex engine is needed at runtime.

fn spacing(value: &str) -> bool {
    let integer = value.strip_suffix(".5").unwrap_or(value);
    !integer.is_empty()
        && integer.len() <= 3
        && (integer == "0" || !integer.starts_with('0'))
        && integer.bytes().all(|byte| byte.is_ascii_digit())
}

pub(crate) fn layout(token: &str) -> bool {
    if matches!(
        token,
        "fill" | "aspect-square" | "aspect-video" | "content-stretch" | "max-w-none" | "max-h-none"
    ) {
        return true;
    }
    for (prefix, values) in [
        (
            "flex-",
            &[
                "row",
                "col",
                "row-reverse",
                "col-reverse",
                "wrap",
                "wrap-reverse",
                "nowrap",
                "1",
                "auto",
                "initial",
                "none",
            ][..],
        ),
        ("grow", &["", "-0"][..]),
        ("shrink", &["", "-0"][..]),
        ("self-", &["auto", "start", "center", "end", "stretch"][..]),
        ("items-", &["start", "center", "end", "stretch"][..]),
        (
            "justify-",
            &["start", "center", "end", "between", "around", "evenly"][..],
        ),
        (
            "content-",
            &["start", "center", "end", "between", "around", "evenly"][..],
        ),
    ] {
        if token
            .strip_prefix(prefix)
            .is_some_and(|value| values.contains(&value))
        {
            return true;
        }
    }
    if ["gap-", "gap-x-", "gap-y-"]
        .iter()
        .any(|prefix| token.strip_prefix(prefix).is_some_and(spacing))
    {
        return true;
    }
    ["w-", "h-", "min-w-", "min-h-", "max-w-", "max-h-", "basis-"]
        .iter()
        .any(|prefix| {
            token.strip_prefix(prefix).is_some_and(|value| {
                matches!(
                    value,
                    "auto" | "full" | "1/2" | "1/3" | "2/3" | "1/4" | "3/4"
                ) || spacing(value)
            })
        })
}

pub(crate) fn padding(token: &str) -> bool {
    ["p-", "px-", "py-", "pt-", "pb-", "ps-", "pe-", "pl-", "pr-"]
        .iter()
        .any(|prefix| token.strip_prefix(prefix).is_some_and(spacing))
}

pub(crate) fn extended(token: &str) -> bool {
    [
        "rc-",
        "text-rc-",
        "bg-rc-",
        "border-rc-",
        "rounded-rc-",
        "font-rc-",
    ]
    .iter()
    .any(|prefix| {
        token.strip_prefix(prefix).is_some_and(|value| {
            !value.is_empty()
                && value
                    .bytes()
                    .all(|byte| byte.is_ascii_lowercase() || byte.is_ascii_digit() || byte == b'-')
        })
    }) || token.strip_prefix("opacity-").is_some_and(|value| {
        value == "100"
            || !value.is_empty()
                && value.len() <= 2
                && value.bytes().all(|byte| byte.is_ascii_digit())
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn numeric_and_named_tokens_match_the_previous_contract() {
        let layout_pattern = regex::Regex::new(concat!(
            "^(fill|aspect-(square|video)|flex-(row|col)(-reverse)?|flex-(wrap|wrap-reverse|nowrap|1|auto|initial|none)|",
            "grow(-0)?|shrink(-0)?|self-(auto|start|center|end|stretch)|items-(start|center|end|stretch)|",
            "(justify|content)-(start|center|end|between|around|evenly)|content-stretch|",
            "gap(-x|-y)?-(0|[1-9][0-9]{0,2})(\\.5)?|",
            "(w|h|min-w|min-h|max-w|max-h|basis)-(auto|full|1/2|1/3|2/3|1/4|3/4|(0|[1-9][0-9]{0,2})(\\.5)?)|max-(w|h)-none)$"
        )).unwrap();
        let padding_pattern =
            regex::Regex::new(r"^p(x|y|t|b|s|e|l|r)?-(0|[1-9][0-9]{0,2})(\.5)?$").unwrap();
        let extended_pattern = regex::Regex::new(r"^((rc-|text-rc-|bg-rc-|border-rc-|rounded-rc-|font-rc-)[a-z0-9-]+|opacity-(100|[0-9]{1,2}))$").unwrap();
        let mut values: Vec<String> = (0..=1100)
            .flat_map(|n| [n.to_string(), format!("{n}.5"), format!("0{n}")])
            .collect();
        values.extend(
            [
                "",
                "-1",
                "1.0",
                "1.25",
                "auto",
                "full",
                "none",
                "1/2",
                "1/3",
                "2/3",
                "1/4",
                "3/4",
                "row",
                "col",
                "row-reverse",
                "wrap",
                "wrap-reverse",
                "nowrap",
                "initial",
                "start",
                "center",
                "end",
                "stretch",
                "between",
                "around",
                "evenly",
                "square",
                "video",
                "accent",
                "A",
                "é",
                "a-b",
                "--",
                "x/y",
            ]
            .map(String::from),
        );
        for prefix in [
            "", "flex-", "grow", "shrink", "self-", "items-", "justify-", "content-", "gap-",
            "gap-x-", "gap-y-", "w-", "h-", "min-w-", "max-h-", "basis-", "aspect-", "p-", "px-",
            "ps-", "rc-", "bg-rc-", "opacity-",
        ] {
            for value in &values {
                let token = format!("{prefix}{value}");
                assert_eq!(
                    layout(&token),
                    layout_pattern.is_match(&token),
                    "layout {token}"
                );
                assert_eq!(
                    padding(&token),
                    padding_pattern.is_match(&token),
                    "padding {token}"
                );
                assert_eq!(
                    extended(&token),
                    extended_pattern.is_match(&token),
                    "extended {token}"
                );
            }
        }
        assert!(layout("fill"));
    }
}
