use crate::{error, invalid, language::Result};
use serde::{Deserialize, Serialize};
use std::f64::consts::PI;
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
pub struct IconCommand {
    pub kind: String,
    pub values: Vec<f64>,
}
pub fn parse(paths: &[String]) -> Result<Vec<IconCommand>> {
    if !(1..=64).contains(&paths.len()) || paths.iter().map(String::len).sum::<usize>() > 16 * 1024
    {
        return Err(error("limitExceeded", "Icon source limit"));
    }
    let mut out = vec![];
    let mut bytes = 0;
    let mut add = |kind: char, values: Vec<f64>| -> Result<()> {
        if values
            .iter()
            .any(|value| !value.is_finite() || value.abs() > 4096.0)
        {
            return Err(invalid("Icon coordinate limit"));
        }
        bytes += 8 + values.len() * 8;
        out.push(IconCommand {
            kind: kind.to_string(),
            values,
        });
        if out.len() > 2048 || bytes > 32 * 1024 {
            return Err(error("limitExceeded", "Icon segment limit"));
        }
        Ok(())
    };
    for source in paths {
        let mut scanner = Scanner { source, index: 0 };
        let (mut command, mut prior) = (' ', ' ');
        let (mut x, mut y, mut sx, mut sy, mut cx, mut cy) = (0.0, 0.0, 0.0, 0.0, 0.0, 0.0);
        let mut first = true;
        loop {
            scanner.space();
            if scanner.index == source.len() {
                break;
            }
            let character = source.as_bytes()[scanner.index] as char;
            if character.is_ascii_alphabetic() {
                command = character;
                scanner.index += 1;
                if !"MmLlHhVvCcSsQqTtAaZz".contains(command) {
                    return Err(invalid("Invalid icon command"));
                }
                scanner.space();
                if source.as_bytes().get(scanner.index) == Some(&b',') {
                    return Err(invalid("Unexpected icon comma"));
                }
            } else if command == ' ' || command.eq_ignore_ascii_case(&'Z') {
                return Err(invalid("Expected icon command"));
            }
            let c = command.to_ascii_uppercase();
            let relative = command.is_ascii_lowercase();
            if first && c != 'M' {
                return Err(invalid("Path must start with move"));
            }
            first = false;
            let px = |value| if relative { x + value } else { value };
            let py = |value| if relative { y + value } else { value };
            match c {
                'M' | 'L' => {
                    let nx = px(scanner.num()?);
                    let ny = py(scanner.num()?);
                    add(c, vec![nx, ny])?;
                    x = nx;
                    y = ny;
                    if c == 'M' {
                        sx = x;
                        sy = y;
                        command = if relative { 'l' } else { 'L' };
                    }
                }
                'H' => {
                    x = px(scanner.num()?);
                    add('L', vec![x, y])?;
                }
                'V' => {
                    y = py(scanner.num()?);
                    add('L', vec![x, y])?;
                }
                'C' | 'S' => {
                    let ax = if c == 'C' {
                        px(scanner.num()?)
                    } else if "CS".contains(prior) {
                        2.0 * x - cx
                    } else {
                        x
                    };
                    let ay = if c == 'C' {
                        py(scanner.num()?)
                    } else if "CS".contains(prior) {
                        2.0 * y - cy
                    } else {
                        y
                    };
                    let bx = px(scanner.num()?);
                    let by = py(scanner.num()?);
                    let nx = px(scanner.num()?);
                    let ny = py(scanner.num()?);
                    add('C', vec![ax, ay, bx, by, nx, ny])?;
                    cx = bx;
                    cy = by;
                    x = nx;
                    y = ny;
                }
                'Q' | 'T' => {
                    let ax = if c == 'Q' {
                        px(scanner.num()?)
                    } else if "QT".contains(prior) {
                        2.0 * x - cx
                    } else {
                        x
                    };
                    let ay = if c == 'Q' {
                        py(scanner.num()?)
                    } else if "QT".contains(prior) {
                        2.0 * y - cy
                    } else {
                        y
                    };
                    let nx = px(scanner.num()?);
                    let ny = py(scanner.num()?);
                    add('Q', vec![ax, ay, nx, ny])?;
                    cx = ax;
                    cy = ay;
                    x = nx;
                    y = ny;
                }
                'A' => {
                    let mut rx = scanner.num()?;
                    let mut ry = scanner.num()?;
                    if rx < 0.0 || ry < 0.0 {
                        return Err(invalid("Invalid arc radius"));
                    }
                    let rotation = scanner.num()?;
                    let large = scanner.flag()?;
                    let sweep = scanner.flag()?;
                    let nx = px(scanner.num()?);
                    let ny = py(scanner.num()?);
                    if rx == 0.0 || ry == 0.0 {
                        add('L', vec![nx, ny])?;
                    } else if x != nx || y != ny {
                        let phi = rotation % 360.0 * PI / 180.0;
                        let (cp, sp) = (phi.cos(), phi.sin());
                        let (dx, dy) = ((x - nx) / 2.0, (y - ny) / 2.0);
                        let (xp, yp) = (cp * dx + sp * dy, -sp * dx + cp * dy);
                        let scale = xp * xp / (rx * rx) + yp * yp / (ry * ry);
                        if scale > 1.0 {
                            rx *= scale.sqrt();
                            ry *= scale.sqrt();
                        }
                        if !rx.is_finite() || !ry.is_finite() || rx > 4096.0 || ry > 4096.0 {
                            return Err(invalid("Arc radius limit"));
                        }
                        let factor = if large == sweep { -1.0 } else { 1.0 }
                            * ((rx * rx * ry * ry - rx * rx * yp * yp - ry * ry * xp * xp)
                                / (rx * rx * yp * yp + ry * ry * xp * xp))
                                .max(0.0)
                                .sqrt();
                        let (acx, acy) = (factor * rx * yp / ry, -factor * ry * xp / rx);
                        let (ox, oy) = (
                            cp * acx - sp * acy + (x + nx) / 2.0,
                            sp * acx + cp * acy + (y + ny) / 2.0,
                        );
                        let start = ((yp - acy) / ry).atan2((xp - acx) / rx);
                        let mut delta = ((-yp - acy) / ry).atan2((-xp - acx) / rx) - start;
                        if sweep == 0.0 && delta > 0.0 {
                            delta -= 2.0 * PI;
                        }
                        if sweep == 1.0 && delta < 0.0 {
                            delta += 2.0 * PI;
                        }
                        let count = (delta.abs() / (PI / 2.0)).ceil().clamp(1.0, 4.0) as usize;
                        let point = |t: f64| {
                            (
                                ox + cp * rx * t.cos() - sp * ry * t.sin(),
                                oy + sp * rx * t.cos() + cp * ry * t.sin(),
                            )
                        };
                        let tangent = |t: f64| {
                            (
                                -cp * rx * t.sin() - sp * ry * t.cos(),
                                -sp * rx * t.sin() + cp * ry * t.cos(),
                            )
                        };
                        for j in 0..count {
                            let a = start + j as f64 * delta / count as f64;
                            let b = a + delta / count as f64;
                            let k = 4.0 / 3.0 * ((b - a) / 4.0).tan();
                            let (p, q, u, v) = (point(a), point(b), tangent(a), tangent(b));
                            add(
                                'C',
                                vec![
                                    p.0 + k * u.0,
                                    p.1 + k * u.1,
                                    q.0 - k * v.0,
                                    q.1 - k * v.1,
                                    if j == count - 1 { nx } else { q.0 },
                                    if j == count - 1 { ny } else { q.1 },
                                ],
                            )?;
                        }
                    }
                    x = nx;
                    y = ny;
                }
                'Z' => {
                    add('Z', vec![])?;
                    x = sx;
                    y = sy;
                }
                _ => return Err(invalid("Invalid icon command")),
            }
            prior = c;
        }
        if first {
            return Err(invalid("Empty icon path"));
        }
    }
    Ok(out)
}
struct Scanner<'a> {
    source: &'a str,
    index: usize,
}
impl Scanner<'_> {
    fn space(&mut self) {
        while self
            .source
            .as_bytes()
            .get(self.index)
            .is_some_and(|byte| b" \n\t\r".contains(byte))
        {
            self.index += 1;
        }
    }
    fn separator(&mut self) {
        self.space();
        if self.source.as_bytes().get(self.index) == Some(&b',') {
            self.index += 1;
            self.space();
        }
    }
    fn flag(&mut self) -> Result<f64> {
        self.separator();
        let byte = *self
            .source
            .as_bytes()
            .get(self.index)
            .ok_or_else(|| invalid("Invalid arc flag"))?;
        if byte != b'0' && byte != b'1' {
            return Err(invalid("Invalid arc flag"));
        }
        self.index += 1;
        Ok((byte - b'0') as f64)
    }
    fn num(&mut self) -> Result<f64> {
        self.separator();
        let start = self.index;
        let bytes = self.source.as_bytes();
        if matches!(bytes.get(self.index), Some(b'+' | b'-')) {
            self.index += 1;
        }
        let integer = self.index;
        while bytes.get(self.index).is_some_and(u8::is_ascii_digit) {
            self.index += 1;
        }
        let mut digits = self.index - integer;
        if bytes.get(self.index) == Some(&b'.') {
            self.index += 1;
            let fraction = self.index;
            while bytes.get(self.index).is_some_and(u8::is_ascii_digit) {
                self.index += 1;
            }
            digits += self.index - fraction;
        }
        if digits == 0 {
            return Err(invalid("Invalid icon number"));
        }
        if matches!(bytes.get(self.index), Some(b'e' | b'E')) {
            let exponent = self.index;
            self.index += 1;
            if matches!(bytes.get(self.index), Some(b'+' | b'-')) {
                self.index += 1;
            }
            let digits = self.index;
            while bytes.get(self.index).is_some_and(u8::is_ascii_digit) {
                self.index += 1;
            }
            if self.index == digits {
                self.index = exponent;
            }
        }
        let value = self.source[start..self.index]
            .parse::<f64>()
            .map_err(|_| invalid("Invalid icon number"))?;
        if !value.is_finite() || value.abs() > 4096.0 {
            return Err(invalid("Icon coordinate limit"));
        }
        Ok(value)
    }
}
