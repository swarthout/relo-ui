//! Axis-independent flex geometry. Native hosts measure only after main allocation.
use crate::{invalid, language::Result};
use serde::{Deserialize, Serialize};

#[derive(Clone, Debug, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Item {
    pub basis: f64,
    pub grow: f64,
    pub shrink: f64,
    pub min_main: f64,
    pub max_main: Option<f64>,
    pub align: Option<String>,
}
#[derive(Clone, Debug, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Config {
    pub main_limit: Option<f64>,
    pub exact_main: bool,
    pub cross_limit: Option<f64>,
    pub exact_cross: bool,
    pub wrap: bool,
    pub main_gap: f64,
    pub cross_gap: f64,
    pub align: String,
    pub justify: String,
    pub content: String,
    pub stretch_lines: bool,
    pub reverse_main: bool,
    pub reverse_cross: bool,
}
#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct Request {
    pub items: Vec<Item>,
    pub config: Config,
}
#[derive(Debug, Serialize, Deserialize, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct Box {
    pub main: f64,
    pub cross: f64,
    pub main_size: f64,
    pub cross_size: f64,
}
#[derive(Debug, Serialize, Deserialize, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct Geometry {
    pub main_size: f64,
    pub cross_size: f64,
    pub boxes: Vec<Box>,
}
struct Plan {
    lines: Vec<Vec<usize>>,
    sizes: Vec<f64>,
    main: f64,
}
fn nonnegative(value: f64) -> bool {
    value.is_finite() && value >= 0.0
}
fn alignment(value: &str) -> bool {
    ["start", "center", "end", "stretch"].contains(&value)
}
fn justification(value: &str) -> bool {
    ["start", "center", "end", "between", "around", "evenly"].contains(&value)
}
fn clamped(item: &Item, value: f64) -> f64 {
    value
        .max(item.min_main)
        .min(item.max_main.unwrap_or(f64::INFINITY))
}
fn sum(values: &[f64]) -> Result<f64> {
    let total: f64 = values.iter().sum();
    if total.is_finite() {
        Ok(total)
    } else {
        Err(invalid("Nonfinite layout arithmetic"))
    }
}
fn distribute(items: &[&Item], available: f64) -> Result<Vec<f64>> {
    let mut sizes: Vec<_> = items.iter().map(|item| clamped(item, item.basis)).collect();
    let growing = available > sum(&sizes)?;
    let mut frozen = vec![false; items.len()];
    for _ in 0..=items.len() {
        let free = available - sum(&sizes)?;
        if free.abs() < 0.0001 {
            break;
        }
        let weights: Vec<_> = items
            .iter()
            .enumerate()
            .map(|(i, item)| {
                if frozen[i] {
                    0.0
                } else if growing {
                    item.grow
                } else {
                    item.shrink * item.basis
                }
            })
            .collect();
        let total = sum(&weights)?;
        if total == 0.0 {
            break;
        }
        let proposals: Vec<_> = sizes
            .iter()
            .zip(&weights)
            .map(|(size, weight)| size + free * (weight / total))
            .collect();
        if proposals.iter().any(|n| !n.is_finite()) {
            return Err(invalid("Nonfinite layout arithmetic"));
        }
        let mut constrained = false;
        for i in 0..items.len() {
            if !frozen[i] && weights[i] > 0.0 {
                let value = clamped(items[i], proposals[i]);
                if value != proposals[i] {
                    sizes[i] = value;
                    frozen[i] = true;
                    constrained = true;
                }
            }
        }
        if !constrained {
            return Ok(proposals);
        }
    }
    Ok(sizes)
}
fn plan(request: &Request) -> Result<Plan> {
    let c = &request.config;
    if request.items.len() > 10_000
        || !nonnegative(c.main_gap)
        || !nonnegative(c.cross_gap)
        || c.main_limit.is_some_and(|n| !nonnegative(n))
        || c.cross_limit.is_some_and(|n| !nonnegative(n))
        || !alignment(&c.align)
        || !justification(&c.justify)
        || !justification(&c.content)
    {
        return Err(invalid("Invalid flex configuration"));
    }
    for item in &request.items {
        if !nonnegative(item.basis)
            || !nonnegative(item.grow)
            || !nonnegative(item.shrink)
            || !nonnegative(item.min_main)
            || item
                .max_main
                .is_some_and(|n| !nonnegative(n) || n < item.min_main)
            || item.align.as_deref().is_some_and(|s| !alignment(s))
        {
            return Err(invalid("Invalid flex item"));
        }
    }
    if request.items.is_empty() {
        return Ok(Plan {
            lines: vec![],
            sizes: vec![],
            main: if c.exact_main {
                c.main_limit.unwrap_or(0.0)
            } else {
                0.0
            },
        });
    }
    let mut lines = vec![vec![]];
    let mut used = 0.0;
    for (i, item) in request.items.iter().enumerate() {
        let size = clamped(item, item.basis);
        let gap = if lines.last().unwrap().is_empty() {
            0.0
        } else {
            c.main_gap
        };
        if c.wrap
            && c.main_limit.is_some_and(|limit| used + size + gap > limit)
            && !lines.last().unwrap().is_empty()
        {
            lines.push(vec![]);
            used = 0.0;
        }
        used += size
            + if lines.last().unwrap().is_empty() {
                0.0
            } else {
                c.main_gap
            };
        if !used.is_finite() {
            return Err(invalid("Nonfinite layout arithmetic"));
        }
        lines.last_mut().unwrap().push(i);
    }
    let mut natural: f64 = 0.0;
    for line in &lines {
        natural = natural.max(
            sum(&line
                .iter()
                .map(|i| clamped(&request.items[*i], request.items[*i].basis))
                .collect::<Vec<_>>())?
                + c.main_gap * (line.len() - 1) as f64,
        );
    }
    if !natural.is_finite() {
        return Err(invalid("Nonfinite layout arithmetic"));
    }
    let main = if c.exact_main {
        c.main_limit.unwrap_or(natural)
    } else {
        natural.min(c.main_limit.unwrap_or(natural))
    };
    let mut sizes = vec![0.0; request.items.len()];
    for line in &lines {
        // Preserve Android's negative available space when gaps exceed the constraint.
        let resolved = distribute(
            &line.iter().map(|i| &request.items[*i]).collect::<Vec<_>>(),
            main - c.main_gap * (line.len() - 1) as f64,
        )?;
        for (i, size) in line.iter().zip(resolved) {
            sizes[*i] = size;
        }
    }
    Ok(Plan { lines, sizes, main })
}
pub fn measure_sizes(request: &Request) -> Result<Vec<f64>> {
    Ok(plan(request)?.sizes)
}
fn spacing(value: &str, free: f64, count: usize) -> (f64, f64) {
    match value {
        "center" => (free / 2.0, 0.0),
        "end" => (free, 0.0),
        "between" => (
            0.0,
            if count > 1 {
                free / (count - 1) as f64
            } else {
                0.0
            },
        ),
        "around" if count > 0 => (free / count as f64 / 2.0, free / count as f64),
        "evenly" => (free / (count + 1) as f64, free / (count + 1) as f64),
        _ => (0.0, 0.0),
    }
}
pub struct PreparedLayout {
    request: Request,
    plan: Plan,
}
impl PreparedLayout {
    pub fn new(request: Request) -> Result<Self> {
        let plan = plan(&request)?;
        Ok(Self { request, plan })
    }
    pub fn main_sizes(&self) -> &[f64] {
        &self.plan.sizes
    }
    pub fn finish(&self, crosses: &[f64]) -> Result<Geometry> {
        finish_plan(&self.request, &self.plan, crosses)
    }
}
pub fn finish(request: &Request, crosses: &[f64]) -> Result<Geometry> {
    let p = plan(request)?;
    finish_plan(request, &p, crosses)
}
fn finish_plan(request: &Request, p: &Plan, crosses: &[f64]) -> Result<Geometry> {
    let c = &request.config;
    if crosses.len() != request.items.len() || crosses.iter().any(|n| !nonnegative(*n)) {
        return Err(invalid("Invalid native cross measurement"));
    }
    if p.lines.is_empty() {
        return Ok(Geometry {
            main_size: p.main,
            cross_size: if c.exact_cross {
                c.cross_limit.unwrap_or(0.0)
            } else {
                0.0
            },
            boxes: vec![],
        });
    }
    let mut line_crosses: Vec<_> = p
        .lines
        .iter()
        .map(|line| line.iter().map(|i| crosses[*i]).fold(0.0, f64::max))
        .collect();
    let natural = sum(&line_crosses)? + c.cross_gap * (p.lines.len() - 1) as f64;
    if !natural.is_finite() {
        return Err(invalid("Nonfinite layout arithmetic"));
    }
    let cross = if c.exact_cross {
        c.cross_limit.unwrap_or(natural)
    } else {
        natural.min(c.cross_limit.unwrap_or(natural))
    };
    if !c.wrap && p.lines.len() == 1 {
        line_crosses[0] = line_crosses[0].max(cross);
    } else if c.stretch_lines && cross > natural {
        let extra = (cross - natural) / p.lines.len() as f64;
        for size in &mut line_crosses {
            *size += extra;
        }
    }
    let (cross_start, cross_extra) = spacing(
        &c.content,
        (cross - sum(&line_crosses)? - c.cross_gap * (p.lines.len() - 1) as f64).max(0.0),
        p.lines.len(),
    );
    let mut cross_cursor = cross_start;
    let mut boxes: Vec<Option<Box>> = (0..request.items.len()).map(|_| None).collect();
    for (line_index, line) in p.lines.iter().enumerate() {
        let free = (p.main
            - sum(&line.iter().map(|i| p.sizes[*i]).collect::<Vec<_>>())?
            - c.main_gap * (line.len() - 1) as f64)
            .max(0.0);
        let (mut cursor, extra) = spacing(&c.justify, free, line.len());
        for i in line {
            let align = request.items[*i].align.as_deref().unwrap_or(&c.align);
            let size = if align == "stretch" {
                line_crosses[line_index]
            } else {
                crosses[*i]
            };
            let offset = match align {
                "center" => (line_crosses[line_index] - size) / 2.0,
                "end" => line_crosses[line_index] - size,
                _ => 0.0,
            };
            boxes[*i] = Some(Box {
                main: if c.reverse_main {
                    p.main - cursor - p.sizes[*i]
                } else {
                    cursor
                },
                cross: if c.reverse_cross {
                    cross - cross_cursor - offset - size
                } else {
                    cross_cursor + offset
                },
                main_size: p.sizes[*i],
                cross_size: size,
            });
            cursor += p.sizes[*i] + c.main_gap + extra;
        }
        cross_cursor += line_crosses[line_index] + c.cross_gap + cross_extra;
    }
    Ok(Geometry {
        main_size: p.main,
        cross_size: cross,
        boxes: boxes.into_iter().map(Option::unwrap).collect(),
    })
}
