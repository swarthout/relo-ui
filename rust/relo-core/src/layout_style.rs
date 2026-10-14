//! Android-baseline utility policy, shared by validation and native style facades.
use serde_json::{Value, json};
pub fn accepts(token: &str) -> bool {
    crate::contracts::layout_accepts(token)
}
fn number(raw: &str) -> Option<f64> {
    raw.parse::<f64>()
        .ok()
        .filter(|_| accepts(&format!("gap-{raw}")))
}
fn length(raw: &str) -> Value {
    match raw {
        "full" => json!({"fraction":1.0}),
        "1/2" => json!({"fraction":0.5}),
        "1/3" => json!({"fraction":1.0/3.0}),
        "2/3" => json!({"fraction":2.0/3.0}),
        "1/4" => json!({"fraction":0.25}),
        "3/4" => json!({"fraction":0.75}),
        _ => number(raw).map_or(Value::Null, |n| json!({"fixed":n*4.0})),
    }
}
pub fn parse(classes: &str) -> Value {
    let mut style = json!({"horizontal":null,"reverse":false,"wrap":false,"wrapReverse":false,"grow":0.0,"shrink":1.0,
        "basis":null,"width":null,"height":null,"aspect":null,"minWidth":null,"minHeight":null,"maxWidth":null,"maxHeight":null,
        "gapX":0.0,"gapY":0.0,"align":"stretch","self":null,"justify":"start","content":"start","stretchLines":true});
    for token in classes.split_whitespace().filter(|token| accepts(token)) {
        match token {
            "aspect-square" => style["aspect"] = json!(1.0),
            "aspect-video" => style["aspect"] = json!(16.0 / 9.0),
            "fill" => {
                style["width"] = length("full");
                style["height"] = length("full");
            }
            "flex-row" | "flex-row-reverse" | "flex-col" | "flex-col-reverse" => {
                style["horizontal"] = json!(token.starts_with("flex-row"));
                style["reverse"] = json!(token.ends_with("reverse"));
            }
            "flex-wrap" | "flex-wrap-reverse" | "flex-nowrap" => {
                style["wrap"] = json!(token != "flex-nowrap");
                style["wrapReverse"] = json!(token == "flex-wrap-reverse");
            }
            "flex-1" | "flex-auto" | "flex-initial" | "flex-none" => {
                style["grow"] = json!(if token == "flex-1" || token == "flex-auto" {
                    1.0
                } else {
                    0.0
                });
                style["shrink"] = json!(if token == "flex-none" { 0.0 } else { 1.0 });
                style["basis"] = if token == "flex-1" {
                    length("0")
                } else {
                    Value::Null
                };
            }
            "grow" | "grow-0" => style["grow"] = json!(if token == "grow" { 1.0 } else { 0.0 }),
            "shrink" | "shrink-0" => {
                style["shrink"] = json!(if token == "shrink" { 1.0 } else { 0.0 })
            }
            "self-auto" => style["self"] = Value::Null,
            "content-stretch" => {
                style["content"] = json!("start");
                style["stretchLines"] = json!(true);
            }
            _ => {
                let (prefix, suffix) = token.rsplit_once('-').unwrap();
                match prefix {
                    "items" => style["align"] = json!(suffix),
                    "self" => style["self"] = json!(suffix),
                    "justify" => style["justify"] = json!(suffix),
                    "content" => {
                        style["content"] = json!(suffix);
                        style["stretchLines"] = json!(false);
                    }
                    "gap" => {
                        style["gapX"] = json!(number(suffix).unwrap() * 4.0);
                        style["gapY"] = style["gapX"].clone();
                    }
                    "gap-x" => style["gapX"] = json!(number(suffix).unwrap() * 4.0),
                    "gap-y" => style["gapY"] = json!(number(suffix).unwrap() * 4.0),
                    _ => {
                        let name = match prefix {
                            "w" => "width",
                            "h" => "height",
                            "min-w" => "minWidth",
                            "min-h" => "minHeight",
                            "max-w" => "maxWidth",
                            "max-h" => "maxHeight",
                            _ => "basis",
                        };
                        style[name] = length(suffix);
                    }
                }
            }
        }
    }
    style
}
