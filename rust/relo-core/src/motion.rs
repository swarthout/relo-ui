//! Portable motion contract. Compilation is a cold-path operation; sampling is
//! allocation free and independent of display refresh rate and native UI types.
use serde::Serialize;
use std::f64::consts::TAU;
pub mod lifecycle;

pub const STRIDE: usize = 32;
pub const CAPACITY: usize = 1024;
pub const COLORS: u32 = 1;
pub const OPACITY: u32 = 2;
pub const TRANSFORM: u32 = 4;
pub const RADIUS: u32 = 8;
pub const BORDER: u32 = 16;
pub const SHADOW: u32 = 32;
pub const SIZE: u32 = 64;
pub const SPACING: u32 = 128;
pub const VALUE: u32 = 256;

#[derive(Clone, Debug, Serialize)]
pub struct Settings {
    pub engine: u32,
    pub mass: f64,
    pub stiffness: f64,
    pub damping: f64,
    pub duration: f64,
    pub ease: u32,
    pub delay: f64,
}
impl Default for Settings {
    fn default() -> Self {
        let omega = TAU / 0.28;
        Self {
            engine: 0,
            mass: 1.,
            stiffness: omega * omega,
            damping: 2. * omega,
            duration: 0.15,
            ease: 3,
            delay: 0.,
        }
    }
}
#[derive(Clone, Debug, Serialize)]
pub struct Plan {
    pub logical_x: bool,
    pub mask: u32,
    pub settings: Settings,
    pub enter_settings: Settings,
    pub exit_settings: Settings,
    pub layout: bool,
    pub disabled: bool,
    pub looping: u32,
    pub style: String,
    pub enter: Vec<String>,
    pub exit: Vec<String>,
    pub enter_target: Endpoint,
    pub exit_target: Endpoint,
    /// x/y in points (or own-size fractions when full), scale x/y, degrees.
    pub transform: [f64; 5],
    pub full: [bool; 2],
    pub origin: [f64; 2],
    pub recognized: Vec<String>,
}
#[derive(Clone, Debug, Default, Serialize)]
pub struct Endpoint {
    pub logical_x: bool,
    pub transform: [Option<f64>; 5],
    pub full: [bool; 2],
    pub opacity: Option<f64>,
    pub background: Option<String>,
    pub foreground: Option<String>,
    pub border: Option<String>,
    pub radius: Option<String>,
    pub border_width: Option<f64>,
    pub shadow: Option<f64>,
    pub width: Option<f64>,
    pub height: Option<f64>,
}
fn endpoint(tokens: &[String]) -> Result<Endpoint, String> {
    let mut out = Endpoint::default();
    let mut plan = compile("", 0, false)?;
    for t in tokens {
        let prev = plan.transform;
        if transform(t, &mut plan)? {
            for (i, old) in prev.iter().enumerate() {
                if plan.transform[i] != *old
                    || t.contains(
                        [
                            "translate-x-",
                            "translate-y-",
                            "scale-x-",
                            "scale-y-",
                            "rotate-",
                        ][i],
                    )
                    || t.starts_with("scale-") && (i == 2 || i == 3)
                    || t.contains("translate-inline-") && i == 0
                {
                    out.transform[i] = Some(plan.transform[i]);
                }
            }
            out.full = plan.full;
            out.logical_x = plan.logical_x;
        } else if let Some(n) = numeric(t, "opacity-", 0., 100.)? {
            out.opacity = Some(n / 100.);
        } else if let Some(n) = t.strip_prefix("bg-") {
            out.background = Some(n.into());
        } else if let Some(n) = t.strip_prefix("text-") {
            out.foreground = Some(n.into());
        } else if t == "border" {
            out.border_width = Some(1.);
        } else if let Some(n) = numeric(t, "border-", 0., 2.).ok().flatten() {
            out.border_width = Some(n);
        } else if let Some(n) = t.strip_prefix("border-") {
            out.border = Some(n.into());
        } else if let Some(n) = t.strip_prefix("rounded-") {
            out.radius = Some(n.into());
        } else if let Some(n) = numeric(t, "w-", 0., 999.)? {
            out.width = Some(n * 4.);
        } else if let Some(n) = numeric(t, "h-", 0., 999.)? {
            out.height = Some(n * 4.);
        } else if t == "shadow-sm" {
            out.shadow = Some(1.);
        } else if t == "shadow-none" {
            out.shadow = Some(0.);
        } else {
            return Err(format!("Unsupported lifecycle endpoint: {t}"));
        }
    }
    Ok(out)
}

fn numeric(token: &str, prefix: &str, min: f64, max: f64) -> Result<Option<f64>, String> {
    let Some(raw) = token.strip_prefix(prefix) else {
        return Ok(None);
    };
    // No exponent, sign, arbitrary values or nonfinite settings in the contract.
    if raw.is_empty() || !raw.bytes().all(|b| b.is_ascii_digit() || b == b'.') {
        return Err(format!("Invalid motion setting: {token}"));
    }
    let n = raw
        .parse::<f64>()
        .map_err(|_| format!("Invalid motion setting: {token}"))?;
    if !n.is_finite() || n < min || n > max {
        return Err(format!("Motion setting out of range: {token}"));
    }
    Ok(Some(n))
}

fn settings(tokens: &[&str], base: &Settings) -> Result<Settings, String> {
    let mut out = base.clone();
    let mut response = TAU * (base.mass / base.stiffness).sqrt();
    let mut ratio = base.damping / (2. * (base.mass * base.stiffness).sqrt());
    for t in tokens {
        match *t {
            "spring" => {
                out.engine = 0;
                response = 0.28;
                ratio = 1.;
                out.mass = 1.;
            }
            "spring-fast" => {
                out.engine = 0;
                response = 0.2;
                ratio = 1.;
                out.mass = 1.;
            }
            "spring-soft" => {
                out.engine = 0;
                response = 0.4;
                ratio = 1.;
                out.mass = 1.;
            }
            "spring-bouncy" => {
                out.engine = 0;
                response = 0.32;
                ratio = 0.75;
                out.mass = 1.;
            }
            "tween" => {
                out.engine = 1;
            }
            _ => {}
        }
    }
    let mut frequency = None;
    let mut damping = None;
    for t in tokens {
        if let Some(n) = numeric(t, "spring-mass-", 0.1, 10.)? {
            out.mass = n;
        }
        if let Some(n) = numeric(t, "spring-response-", 100., 2000.)? {
            if n.fract() != 0. {
                return Err(format!("Response requires integer milliseconds: {t}"));
            }
            frequency = Some((false, n / 1000.));
        }
        if let Some(n) = numeric(t, "spring-stiffness-", 1., 50000.)? {
            frequency = Some((true, n));
        }
        if let Some(n) = numeric(t, "spring-damping-ratio-", 0.1, 2.)? {
            damping = Some((false, n));
        } else if let Some(n) = numeric(t, "spring-damping-", 0.1, 2000.)? {
            damping = Some((true, n));
        }
        if let Some(n) = numeric(t, "duration-", 0., 10000.)? {
            if out.engine != 1 || n.fract() != 0. {
                return Err(format!(
                    "duration requires tween and integer milliseconds: {t}"
                ));
            }
            out.duration = n / 1000.;
        }
        if let Some(n) = numeric(t, "delay-", 0., 1000.)? {
            if n.fract() != 0. {
                return Err(format!("Delay requires integer milliseconds: {t}"));
            }
            out.delay = n / 1000.;
        }
        let ease = match *t {
            "ease-linear" => Some(0),
            "ease-in" => Some(1),
            "ease-out" => Some(2),
            "ease-in-out" => Some(3),
            _ => None,
        };
        if let Some(ease) = ease {
            if out.engine != 1 {
                return Err(format!("ease requires tween: {t}"));
            }
            out.ease = ease;
        }
        if out.engine == 1
            && t.starts_with("spring-")
            && !["spring-fast", "spring-soft", "spring-bouncy"].contains(t)
        {
            return Err(format!("Spring settings require spring: {t}"));
        }
    }
    out.stiffness = match frequency {
        Some((true, k)) => k,
        Some((false, r)) => out.mass * (TAU / r).powi(2),
        None => out.mass * (TAU / response).powi(2),
    };
    out.damping = match damping {
        Some((true, c)) => c,
        Some((false, z)) => 2. * z * (out.mass * out.stiffness).sqrt(),
        None => 2. * ratio * (out.mass * out.stiffness).sqrt(),
    };
    Ok(out)
}

fn motion_token(t: &str) -> bool {
    t == "transition"
        || t.starts_with("transition-")
        || t == "spring"
        || t.starts_with("spring-")
        || t == "tween"
        || t.starts_with("duration-")
        || t.starts_with("ease-")
        || t.starts_with("delay-")
        || t.starts_with("layout-")
        || t == "motion-none"
        || t.starts_with("animate-")
        || t.starts_with("translate-")
        || t.starts_with("-translate-")
        || t.starts_with("rotate-")
        || t.starts_with("-rotate-")
        || t.starts_with("scale-")
        || t.starts_with("origin-")
}

fn transform(t: &str, plan: &mut Plan) -> Result<bool, String> {
    let (sign, t) = if let Some(t) = t.strip_prefix('-') {
        (-1., t)
    } else {
        (1., t)
    };
    if let Some(raw) = t.strip_prefix("translate-inline-") {
        plan.logical_x = true;
        plan.full[0] = raw == "full";
        plan.transform[0] = if raw == "full" {
            sign
        } else {
            sign * numeric(t, "translate-inline-", 0., 999.5)?.unwrap() * 4.
        };
        return Ok(true);
    }
    for (prefix, index) in [("translate-x-", 0), ("translate-y-", 1)] {
        if let Some(n) = t.strip_prefix(prefix) {
            if index == 0 {
                plan.logical_x = false;
            }
            plan.full[index] = n == "full";
            plan.transform[index] = if n == "full" {
                sign
            } else {
                sign * numeric(t, prefix, 0., 999.5)?.unwrap() * 4.
            };
            return Ok(true);
        }
    }
    if let Some(n) = numeric(t, "rotate-", 0., 360.)? {
        plan.transform[4] = sign * n;
        return Ok(true);
    }
    for (prefix, indices) in [
        ("scale-x-", &[2][..]),
        ("scale-y-", &[3][..]),
        ("scale-", &[2, 3][..]),
    ] {
        if let Some(n) = numeric(t, prefix, 0., 200.)? {
            if sign < 0. {
                return Err("Negative scale is unsupported".into());
            }
            for i in indices {
                plan.transform[*i] = n / 100.;
            }
            return Ok(true);
        }
    }
    if let Some(origin) = t.strip_prefix("origin-") {
        plan.origin = match origin {
            "center" => [0.5, 0.5],
            "top" => [0.5, 0.],
            "bottom" => [0.5, 1.],
            "left" => [0., 0.5],
            "right" => [1., 0.5],
            _ => return Err(format!("Unknown transform origin: {t}")),
        };
        return Ok(true);
    }
    Ok(false)
}

/// State bits: selected, expanded, pressed, focused, invalid, disabled. Environment
/// prefixes are resolved here before native style processing; phase tokens remain
/// separate from ordinary targets. Both active and inactive branches are checked.
pub fn compile(classes: &str, states: u32, reduced: bool) -> Result<Plan, String> {
    // Preflight checks every reachable control/environment setting combination;
    // native state changes can never introduce a new compilation failure.
    if states & (1 << 31) != 0 {
        let mut present = 0;
        for t in classes.split_whitespace().flat_map(|t| t.split(':')) {
            if let Some(bit) = [
                "selected", "expanded", "pressed", "focused", "invalid", "disabled",
            ]
            .iter()
            .position(|s| *s == t)
            {
                present |= 1 << bit;
            }
        }
        for state in 0..64 {
            if state & !present == 0 {
                for reduced in [false, true] {
                    compile_inner(classes, state, reduced)?;
                }
            }
        }
    }
    compile_inner(classes, states & 63, reduced)
}
fn compile_inner(classes: &str, states: u32, reduced: bool) -> Result<Plan, String> {
    if classes.len() > 65536 {
        return Err("Motion classes exceed limit".into());
    }
    let mut out = Plan {
        logical_x: false,
        mask: 0,
        settings: Settings::default(),
        enter_settings: Settings::default(),
        exit_settings: Settings::default(),
        layout: false,
        disabled: false,
        looping: 0,
        style: String::new(),
        enter: vec![],
        exit: vec![],
        enter_target: Endpoint::default(),
        exit_target: Endpoint::default(),
        transform: [0., 0., 1., 1., 0.],
        full: [false; 2],
        origin: [0.5; 2],
        recognized: vec![],
    };
    let mut ordered: Vec<(u32, &str, &str, bool)> = vec![];
    let mut dummy = out.clone();
    for full in classes.split_whitespace() {
        let pieces: Vec<_> = full.split(':').collect();
        let t = *pieces.last().unwrap();
        let mut env = None;
        let mut state = None;
        let mut phase = "";
        let mut active = true;
        for (i, prefix) in pieces[..pieces.len() - 1].iter().enumerate() {
            match *prefix {
                "motion-safe" | "motion-reduce" if i == 0 && env.is_none() => {
                    env = Some(*prefix);
                    active &= reduced == (*prefix == "motion-reduce");
                }
                "enter" | "exit" if state.is_none() && phase.is_empty() => {
                    phase = prefix;
                }
                "selected" | "expanded" | "pressed" | "focused" | "invalid" | "disabled"
                    if state.is_none() && phase.is_empty() =>
                {
                    let bit = [
                        "selected", "expanded", "pressed", "focused", "invalid", "disabled",
                    ]
                    .iter()
                    .position(|v| v == prefix)
                    .unwrap();
                    state = Some(bit as u32);
                    active &= states & (1 << bit) != 0;
                }
                _ => return Err(format!("Unsupported motion prefix: {full}")),
            }
        }
        if motion_token(t) || !phase.is_empty() || env.is_some() {
            out.recognized.push(full.to_string());
        }
        ordered.push((state.map_or(0, |s| s + 1), t, phase, active));
        // Keep control prefixes for ordinary native styling. Environment removed.
        if !motion_token(t)
            && phase.is_empty()
            && (env.is_none() || reduced == (env == Some("motion-reduce")))
        {
            if !out.style.is_empty() {
                out.style.push(' ');
            }
            if let Some(s) = state {
                out.style.push_str(
                    [
                        "selected", "expanded", "pressed", "focused", "invalid", "disabled",
                    ][s as usize],
                );
                out.style.push(':');
            }
            out.style.push_str(t);
        }
    }
    ordered.sort_by_key(|v| v.0); // stable source order inside each priority.
    let base: Vec<_> = ordered
        .iter()
        .filter(|v| v.2.is_empty() && v.3)
        .map(|v| v.1)
        .collect();
    out.settings = settings(&base, &Settings::default())?;
    for phase in ["enter", "exit"] {
        let tokens: Vec<_> = ordered
            .iter()
            .filter(|v| v.2 == phase && v.3)
            .map(|v| v.1)
            .collect();
        let s = settings(&tokens, &out.settings)?;
        if phase == "enter" {
            out.enter_settings = s;
            out.enter = tokens
                .iter()
                .filter(|t| !is_setting(t))
                .map(|t| t.to_string())
                .collect();
        } else {
            out.exit_settings = s;
            out.exit = tokens
                .iter()
                .filter(|t| !is_setting(t))
                .map(|t| t.to_string())
                .collect();
        }
    }
    for (_, t, phase, active) in ordered {
        // Validate inactive syntax too, without applying its targets.
        let transformed = transform(
            t,
            if active && phase.is_empty() {
                &mut out
            } else {
                &mut dummy
            },
        )?;
        let mask = match t {
            "transition" => Some(COLORS | OPACITY | TRANSFORM | RADIUS | BORDER),
            "transition-none" => Some(0),
            "transition-colors" => Some(COLORS),
            "transition-opacity" => Some(OPACITY),
            "transition-transform" => Some(TRANSFORM),
            "transition-radius" => Some(RADIUS),
            "transition-border" => Some(BORDER),
            "transition-shadow" => Some(SHADOW),
            "transition-size" => Some(SIZE),
            "transition-spacing" => Some(SPACING),
            "transition-value" => Some(VALUE),
            _ => None,
        };
        if !phase.is_empty()
            && (mask.is_some()
                || t.starts_with("layout-")
                || t.starts_with("animate-")
                || t.starts_with('p') && !t.starts_with("spring-")
                || t.starts_with("gap-"))
        {
            return Err(format!("Unsupported lifecycle property: {t}"));
        }
        if motion_token(t)
            && !transformed
            && mask.is_none()
            && !is_setting(t)
            && ![
                "layout-position",
                "layout-none",
                "motion-none",
                "animate-none",
                "animate-spin",
                "animate-pulse",
            ]
            .contains(&t)
        {
            return Err(format!("Unknown motion utility: {t}"));
        }
        // Settings numeric validation even for inactive state/environment branches.
        if is_setting(t) {
            let context = if t.starts_with("duration-") || t.starts_with("ease-") {
                "tween"
            } else {
                "spring"
            };
            settings(&[context, t], &Settings::default())?;
        }
        if !active || !phase.is_empty() {
            continue;
        }
        if let Some(mask) = mask {
            out.mask = mask;
        }
        match t {
            "layout-position" => out.layout = true,
            "layout-none" => out.layout = false,
            "motion-none" => out.disabled = true,
            "animate-none" => out.looping = 0,
            "animate-spin" => out.looping = 1,
            "animate-pulse" => out.looping = 2,
            _ => {}
        }
    }
    // Empty endpoint construction must not recurse through compile.
    if !out.enter.is_empty() {
        out.enter_target = endpoint(&out.enter)?;
    }
    if !out.exit.is_empty() {
        out.exit_target = endpoint(&out.exit)?;
    }
    Ok(out)
}
fn is_setting(t: &str) -> bool {
    t == "spring"
        || t.starts_with("spring-")
        || t == "tween"
        || t.starts_with("duration-")
        || t.starts_with("delay-")
        || t.starts_with("ease-")
}

pub fn spring(x: f64, v: f64, target: f64, mass: f64, k: f64, c: f64, time: f64) -> (f64, f64) {
    let e = x - target;
    let w = (k / mass).sqrt();
    let z = c / (2. * (k * mass).sqrt());
    let (error, velocity) = if (z - 1.).abs() < 1e-7 {
        let b = v + w * e;
        let decay = (-w * time).exp();
        ((e + b * time) * decay, (v - w * b * time) * decay)
    } else if z < 1. {
        let a = z * w;
        let wd = w * (1. - z * z).sqrt();
        let b = (v + a * e) / wd;
        let (sin, cos) = (wd * time).sin_cos();
        let decay = (-a * time).exp();
        let error = e * cos + b * sin;
        (
            decay * error,
            decay * (-a * error + wd * (-e * sin + b * cos)),
        )
    } else {
        let root = (z * z - 1.).sqrt();
        // Stable slow root for highly overdamped settings.
        let r1 = -w / (z + root);
        let r2 = -w * (z + root);
        let a = (v - r2 * e) / (r1 - r2);
        let b = e - a;
        let a = a * (r1 * time).exp();
        let b = b * (r2 * time).exp();
        (a + b, r1 * a + r2 * b)
    };
    (target + error, velocity)
}
fn ease(t: f64, mode: u32) -> (f64, f64) {
    if mode == 0 {
        return (t, 1.);
    }
    let (x1, y1, x2, y2) = match mode {
        1 => (0.4, 0., 1., 1.),
        2 => (0., 0., 0.2, 1.),
        _ => (0.4, 0., 0.2, 1.),
    };
    let cubic = |s: f64, a: f64, b: f64| {
        3. * (1. - s).powi(2) * s * a + 3. * (1. - s) * s * s * b + s * s * s
    };
    let (mut lo, mut hi) = (0., 1.);
    for _ in 0..24 {
        let mid = (lo + hi) * 0.5;
        if cubic(mid, x1, x2) < t {
            lo = mid;
        } else {
            hi = mid;
        }
    }
    let s = (lo + hi) * 0.5;
    let derivative = |a: f64, b: f64| {
        3. * (1. - s).powi(2) * a + 6. * (1. - s) * s * (b - a) + 3. * s * s * (1. - b)
    };
    let dx = derivative(x1, x2);
    (
        cubic(s, y1, y2),
        if dx > 1e-12 {
            derivative(y1, y2) / dx
        } else {
            0.
        },
    )
}
/// Row layout: value, velocity, target, seed value/velocity, start, mass/k/c,
/// engine, duration, ease, delay deadline, position/velocity tolerance, lower/
/// upper bound, active, color-group-first, target deadline, display color, delay,
/// previous engine settings x6, reserved x4. Native-owned buffers.
pub fn sample(rows: &mut [f64], now: f64) -> usize {
    if !now.is_finite() {
        return 0;
    }
    let count = (rows.len() / STRIDE).min(CAPACITY);
    let mut active = 0;
    for r in rows[..count * STRIDE].as_chunks_mut::<STRIDE>().0 {
        if r[17] == 0. {
            continue;
        }
        if r[9] == 2. || r[9] == 3. {
            let elapsed = (now - r[5]).max(0.);
            r[0] = if r[9] == 2. {
                elapsed.rem_euclid(1.) * 360.
            } else {
                0.75 + 0.25 * (elapsed.rem_euclid(2.) * std::f64::consts::PI).cos()
            };
            r[1] = 0.;
            active += 1;
            continue;
        }
        let time = (now - r[5].max(r[12])).max(0.);
        if now < r[12] {
            active += 1;
            continue;
        }
        let (x, v) = if r[9] == 1. {
            let progress = if r[10] <= 0. {
                1.
            } else {
                (time / r[10]).clamp(0., 1.)
            };
            let (e, derivative) = ease(progress, r[11] as u32);
            (
                r[3] + (r[2] - r[3]) * e,
                if progress >= 1. {
                    0.
                } else {
                    (r[2] - r[3]) / r[10] * derivative
                },
            )
        } else {
            spring(r[3], r[4], r[2], r[6], r[7], r[8], time)
        };
        r[0] = x.clamp(r[15], r[16]);
        r[1] = v;
        if x < r[15] && v < 0. || x > r[16] && v > 0. {
            r[1] = 0.;
        }
        if x != r[0] {
            r[3] = r[0];
            r[4] = r[1];
            r[5] = now;
        }
        let settled = (r[0] - r[2]).abs() <= r[13] && r[1].abs() <= r[14];
        // Deadline is independent of bound projection / seed time.
        if settled || r[9] == 0. && now - r[19] >= 5. || !r[0].is_finite() || !r[1].is_finite() {
            r[0] = r[2];
            r[1] = 0.;
            r[17] = 0.;
        } else {
            active += 1;
        }
    }
    for i in 0..count.saturating_sub(3) {
        if rows[i * STRIDE + 18] == 0. {
            continue;
        }
        let alpha = rows[(i + 3) * STRIDE];
        let av = rows[(i + 3) * STRIDE + 1];
        for j in i..i + 3 {
            let r = &mut rows[j * STRIDE..(j + 1) * STRIDE];
            if r[0] > alpha {
                r[0] = alpha;
                r[1] = r[1].min(av);
                r[3] = r[0];
                r[4] = r[1];
                r[5] = now;
            }
        }
        let rgba = display_color([
            rows[i * STRIDE],
            rows[(i + 1) * STRIDE],
            rows[(i + 2) * STRIDE],
            alpha,
        ]);
        for j in 0..4 {
            rows[(i + j) * STRIDE + 20] = rgba[j];
        }
    }
    active
}

/// Canonical retarget semantics; native facades only supply settings and bounds.
pub fn retarget(r: &mut [f64], target: f64, now: f64, animated: bool) {
    if r.len() != STRIDE || !target.is_finite() || !now.is_finite() {
        return;
    }
    if r[15].is_nan() || r[16].is_nan() || r[15] > r[16] {
        return;
    }
    let target = target.clamp(r[15], r[16]);
    let settings_changed = (0..6).any(|i| r[6 + i] != r[22 + i]);
    for i in 0..6 {
        r[22 + i] = r[6 + i];
    }
    if !animated {
        r[0] = target;
        r[1] = 0.;
        r[2] = target;
        r[17] = 0.;
        return;
    }
    let changed_target = target != r[2];
    if !changed_target
        && (r[17] != 0. && !settings_changed || r[17] == 0. && (r[9] != 0. || r[1].abs() <= r[14]))
    {
        return;
    }
    let running = r[17] != 0.;
    r[3] = r[0];
    r[4] = if r[9] == 0. { r[1] } else { 0. };
    r[2] = target;
    r[5] = now;
    if !running {
        r[12] = now + r[21];
    }
    r[17] = 1.;
    if changed_target || !running {
        r[19] = now.max(r[12]);
    }
}
/// Move the presentation into a new layout coordinate frame without discarding
/// velocity or adding another delay to an already running animation.
pub fn rebase(r: &mut [f64], delta: f64, now: f64, animated: bool) {
    if r.len() != STRIDE
        || !delta.is_finite()
        || !now.is_finite()
        || !(r[0] + delta).is_finite()
        || delta == 0.
    {
        return;
    }
    let target = r[2];
    let running = r[17] != 0.;
    let deadline = r[12];
    r[0] += delta;
    r[2] = r[0];
    r[17] = 0.;
    retarget(r, target, now, animated);
    if running {
        r[12] = deadline;
        r[19] = now.max(deadline)
    }
}
pub fn linear_color(rgba: [f64; 4]) -> [f64; 4] {
    let a = rgba[3].clamp(0., 1.);
    let linear = |c: f64| {
        let c = c.clamp(0., 1.);
        if c <= 0.04045 {
            c / 12.92
        } else {
            ((c + 0.055) / 1.055).powf(2.4)
        }
    };
    [
        linear(rgba[0]) * a,
        linear(rgba[1]) * a,
        linear(rgba[2]) * a,
        a,
    ]
}
pub fn display_color(rgba: [f64; 4]) -> [f64; 4] {
    let a = rgba[3].clamp(0., 1.);
    let srgb = |c: f64| {
        let c = if a > 0. { (c / a).clamp(0., 1.) } else { 0. };
        if c == 1. {
            1.
        } else if c <= 0.0031308 {
            c * 12.92
        } else {
            1.055 * c.powf(1. / 2.4) - 0.055
        }
    };
    [srgb(rgba[0]), srgb(rgba[1]), srgb(rgba[2]), a]
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn defaults_and_overrides() {
        for cls in [
            "transition",
            "transition spring-soft spring-mass-10",
            "spring-stiffness-900 transition spring-fast",
        ] {
            let p = compile(cls, 0, false).unwrap();
            assert!(
                (p.settings.damping / (2. * (p.settings.mass * p.settings.stiffness).sqrt()) - 1.)
                    .abs()
                    < 1e-12
            );
        }
        assert!(compile("duration-150", 0, false).is_err());
        assert!(compile("spring-response-99", 0, false).is_err());
        assert!(compile("tween spring-mass-2", 0, false).is_err());
        assert!(compile("transition-all", 0, false).is_err());
        assert_eq!(
            compile("transition-opacity transition-transform", 0, false)
                .unwrap()
                .mask,
            TRANSFORM
        );
        assert_eq!(
            compile("translate-x-0 selected:translate-x-3", 1, false)
                .unwrap()
                .transform[0],
            12.
        );
    }
    #[test]
    fn critically_damped_and_retargetable() {
        let s = Settings::default();
        let (x, v) = spring(0., 0., 100., s.mass, s.stiffness, s.damping, 0.08);
        assert!(x > 0. && x < 100. && v > 0.);
        let (next, _) = spring(x, v, 20., s.mass, s.stiffness, s.damping, 0.00001);
        assert!((next - x - v * 0.00001).abs() < 0.0001);
        for z in [0.75, 1., 1.5] {
            let (x, v) = spring(0., 0., 100., 1., s.stiffness, s.damping * z, 3.);
            assert!((x - 100.).abs() < 0.001 && v.abs() < 0.001);
        }
    }
    #[test]
    fn analytical_samples_are_refresh_independent() {
        let s = Settings::default();
        let total = spring(10., 200., 80., s.mass, s.stiffness, s.damping, 0.2);
        let mut xy = (10., 200.);
        for _ in 0..24 {
            xy = spring(xy.0, xy.1, 80., s.mass, s.stiffness, s.damping, 1. / 120.);
        }
        assert!((total.0 - xy.0).abs() < 1e-10 && (total.1 - xy.1).abs() < 1e-10);
    }
    #[test]
    fn lifecycle_and_environment() {
        let p = compile(
            "motion-safe:transition enter:opacity-0 exit:scale-95 enter:spring-fast",
            0,
            false,
        )
        .unwrap();
        assert_eq!(p.enter, ["opacity-0"]);
        assert_eq!(p.exit, ["scale-95"]);
        assert!(compile("enter:gap-2", 0, false).is_err());
        assert!(compile("motion-safe:motion-reduce:transition", 0, false).is_err());
        assert_eq!(compile("motion-safe:transition", 0, true).unwrap().mask, 0);
    }
}

#[derive(Debug, Clone, Copy, Default, PartialEq, Eq, Serialize, serde::Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum Policy {
    #[default]
    System,
    Reduced,
    Off,
}
impl Policy {
    pub fn restricting(self, next: Self) -> Self {
        match (self, next) {
            (Self::Off, _) | (_, Self::Off) => Self::Off,
            (Self::Reduced, _) | (_, Self::Reduced) => Self::Reduced,
            _ => Self::System,
        }
    }
}
