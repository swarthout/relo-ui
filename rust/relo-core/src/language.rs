use crate::clock::Instant;
use crate::{Diagnostic, error, identifier, invalid};
use serde::{Deserialize, Serialize};
use serde_json::{Map, Number, Value};
use std::sync::Arc;

pub type Result<T> = std::result::Result<T, Diagnostic>;
struct ReadPath {
    name: String,
    keys: Vec<Value>,
}
type ReadObserver<'a> = Option<&'a dyn Fn(&str, &[Value], &Value)>;
type BorrowedProjection<'a> = (std::borrow::Cow<'a, Value>, Option<ReadPath>);
pub const RESERVED: &[&str] = &["data", "props", "host", "event", "refs"];

pub fn local_name(name: &str) -> Result<()> {
    if !identifier(name) || RESERVED.contains(&name) {
        return Err(invalid("Invalid local name"));
    }
    Ok(())
}

pub fn number(value: f64) -> Result<Value> {
    if value.is_finite() && value.fract() == 0.0 && value.abs() <= 9_007_199_254_740_991.0 {
        return Ok(Value::Number(Number::from(value as i64)));
    }
    Number::from_f64(value)
        .map(Value::Number)
        .ok_or_else(|| error("expressionError", "Nonfinite number"))
}
pub fn numeric(value: &Value) -> Result<f64> {
    value
        .as_f64()
        .ok_or_else(|| invalid("Expected finite number"))
}
pub fn boolean(value: &Value) -> Result<bool> {
    value.as_bool().ok_or_else(|| invalid("Expected boolean"))
}
pub fn string(value: &Value) -> Result<&str> {
    value.as_str().ok_or_else(|| invalid("Expected string"))
}
pub fn record(value: &Value) -> Result<&Map<String, Value>> {
    value.as_object().ok_or_else(|| invalid("Expected record"))
}
pub fn equal(a: &Value, b: &Value) -> bool {
    match (a, b) {
        (Value::Number(a), Value::Number(b)) => a.as_f64() == b.as_f64(),
        (Value::Array(a), Value::Array(b)) => {
            a.len() == b.len() && a.iter().zip(b).all(|(a, b)| equal(a, b))
        }
        (Value::Object(a), Value::Object(b)) => {
            a.len() == b.len()
                && a.iter()
                    .all(|(key, a)| b.get(key).is_some_and(|b| equal(a, b)))
        }
        _ => a == b,
    }
}

pub struct Budget {
    work: usize,
    start: Option<Instant>,
    active: std::time::Duration,
}
impl Default for Budget {
    fn default() -> Self {
        Self {
            work: 0,
            start: Some(Instant::now()),
            active: std::time::Duration::ZERO,
        }
    }
}
impl Budget {
    pub(crate) fn spent_work(&self) -> usize {
        self.work
    }
    pub fn pause(&mut self) {
        if let Some(start) = self.start.take() {
            self.active += start.elapsed();
        }
    }
    pub fn resume(&mut self) {
        if self.start.is_none() {
            self.start = Some(Instant::now());
        }
    }

    pub fn tick(&mut self, amount: usize) -> Result<()> {
        self.work = self.work.saturating_add(amount);
        if self.work > 100_000 || self.time_exhausted() {
            return Err(error("limitExceeded", "Evaluation budget exceeded"));
        }
        Ok(())
    }

    fn time_exhausted(&self) -> bool {
        #[cfg(test)]
        if WORK_ONLY_BUDGET.get() {
            return false;
        }
        (self.active
            + self
                .start
                .map_or(std::time::Duration::ZERO, |start| start.elapsed()))
        .as_millis()
            >= 100
    }
}

#[cfg(test)]
std::thread_local! {
    static WORK_ONLY_BUDGET: std::cell::Cell<bool> = const { std::cell::Cell::new(false) };
}

/// Work-accounting tests use the normal operation limit without depending on scheduling.
#[cfg(test)]
pub(crate) fn with_work_only_budget(test: impl FnOnce()) {
    struct Reset(bool);
    impl Drop for Reset {
        fn drop(&mut self) {
            WORK_ONLY_BUDGET.set(self.0);
        }
    }

    let _reset = Reset(WORK_ONLY_BUDGET.replace(true));
    test();
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
pub enum Expr {
    Value(Value),
    /// A prepared literal container, retaining its original budget/depth cost.
    Constant {
        value: Arc<Value>,
        work: usize,
        height: usize,
    },
    Name(String),
    Access(Box<Expr>, Box<Expr>),
    Array(Vec<Expr>),
    Record(Vec<(String, Expr)>),
    Unary(String, Box<Expr>),
    Binary(String, Box<Expr>, Box<Expr>),
    Conditional(Box<Expr>, Box<Expr>, Box<Expr>),
}
/// An immutable compiled AST and its exact serialized charge. Repetition and
/// retained evaluations share the AST instead of cloning/charging it by walking
/// it on every preparation. The wire representation remains the original Expr.
#[derive(Debug, Clone, Serialize)]
#[serde(transparent)]
pub struct CompiledExpression {
    ast: Arc<Expr>,
    #[serde(skip)]
    pub(crate) bytes: usize,
}
impl CompiledExpression {
    pub fn new(ast: Expr) -> Self {
        let bytes = crate::preparation::serialized_bytes(&ast);
        Self {
            ast: Arc::new(ast),
            bytes,
        }
    }
    pub(crate) fn same_ast(&self, other: &Self) -> bool {
        Arc::ptr_eq(&self.ast, &other.ast) || self.ast == other.ast
    }
}
impl std::ops::Deref for CompiledExpression {
    type Target = Expr;
    fn deref(&self) -> &Expr {
        &self.ast
    }
}
impl<'de> Deserialize<'de> for CompiledExpression {
    fn deserialize<D: serde::Deserializer<'de>>(decoder: D) -> std::result::Result<Self, D::Error> {
        Expr::deserialize(decoder).map(Self::new)
    }
}
impl Expr {
    /// Static traversal includes inactive branches but never treats literal
    /// strings as source code. Shared by registration preflight.
    pub fn walk(&self, visit: &mut dyn FnMut(&Expr)) {
        visit(self);
        match self {
            Self::Access(a, b) | Self::Binary(_, a, b) => {
                a.walk(visit);
                b.walk(visit);
            }
            Self::Unary(_, a) => a.walk(visit),
            Self::Conditional(a, b, c) => {
                a.walk(visit);
                b.walk(visit);
                c.walk(visit);
            }
            Self::Array(items) => items.iter().for_each(|value| value.walk(visit)),
            Self::Record(items) => items.iter().for_each(|(_, value)| value.walk(visit)),
            _ => {}
        }
    }
    fn height(&self) -> usize {
        1 + match self {
            Self::Constant { height, .. } => height.saturating_sub(1),
            Self::Access(a, b) | Self::Binary(_, a, b) => a.height().max(b.height()),
            Self::Unary(_, a) => a.height(),
            Self::Conditional(a, b, c) => a.height().max(b.height()).max(c.height()),
            Self::Array(a) => a.iter().map(Self::height).max().unwrap_or(0),
            Self::Record(a) => a.iter().map(|(_, a)| a.height()).max().unwrap_or(0),
            _ => 0,
        }
    }
    pub fn names(&self, out: &mut Vec<String>) {
        match self {
            Self::Name(name) => out.push(name.clone()),
            Self::Access(a, b) | Self::Binary(_, a, b) => {
                a.names(out);
                b.names(out);
            }
            Self::Unary(_, a) => a.names(out),
            Self::Conditional(a, b, c) => {
                a.names(out);
                b.names(out);
                c.names(out);
            }
            Self::Array(items) => {
                for item in items {
                    item.names(out);
                }
            }
            Self::Record(items) => {
                for (_, item) in items {
                    item.names(out);
                }
            }
            _ => (),
        }
    }
    pub fn eval(&self, read: &dyn Fn(&str) -> Result<Value>, budget: &mut Budget) -> Result<Value> {
        self.eval_shared(&|name| read(name).map(std::borrow::Cow::Owned), budget)
    }
    /// Borrow scope values while selecting fields; the final result still has
    /// value semantics. Accessing props.label need not copy the entire props record.
    pub fn eval_shared<'a>(
        &'a self,
        read: &dyn Fn(&str) -> Result<std::borrow::Cow<'a, Value>>,
        budget: &mut Budget,
    ) -> Result<Value> {
        self.eval_inner(read, budget, None)
    }
    /// Observe only values actually consumed by the executed branch. Access
    /// chains retain provenance until the final projection, so reading data.name
    /// does not subscribe to unrelated fields in data.
    pub(crate) fn eval_observed<'a>(
        &'a self,
        read: &dyn Fn(&str) -> Result<std::borrow::Cow<'a, Value>>,
        budget: &mut Budget,
        observe: &dyn Fn(&str, &[Value], &Value),
    ) -> Result<Value> {
        self.eval_inner(read, budget, Some(observe))
    }
    fn eval_inner<'a>(
        &'a self,
        read: &dyn Fn(&str) -> Result<std::borrow::Cow<'a, Value>>,
        budget: &mut Budget,
        observe: ReadObserver<'_>,
    ) -> Result<Value> {
        budget.tick(if let Self::Constant { work, .. } = self {
            *work
        } else {
            1
        })?;
        match self {
            Self::Conditional(condition, yes, no) => {
                (if boolean(&condition.eval_inner(read, budget, observe)?)? {
                    yes
                } else {
                    no
                })
                .eval_inner(read, budget, observe)
            }
            Self::Value(value) => Ok(value.clone()),
            Self::Constant { value, .. } => Ok(value.as_ref().clone()),
            Self::Name(name) => {
                let value = read(name)?;
                if let Some(observe) = observe {
                    observe(name, &[], &value);
                }
                Ok(value.into_owned())
            }
            Self::Array(items) => items
                .iter()
                .map(|item| item.eval_inner(read, budget, observe))
                .collect::<Result<Vec<_>>>()
                .map(Value::Array),
            Self::Record(items) => items
                .iter()
                .map(|(key, item)| Ok((key.clone(), item.eval_inner(read, budget, observe)?)))
                .collect::<Result<Map<_, _>>>()
                .map(Value::Object),
            Self::Access(base, key) => {
                let (base, path) = base.borrowed(read, budget, observe)?;
                let key = key.eval_inner(read, budget, observe)?;
                let value = access(&base, &key)?;
                if let Some(mut path) = path {
                    path.keys.push(key);
                    if let Some(observe) = observe {
                        observe(&path.name, &path.keys, value);
                    }
                }
                Ok(value.clone())
            }
            Self::Unary(op, expr) => {
                let value = expr.eval_inner(read, budget, observe)?;
                if op == "not" {
                    Ok(Value::Bool(!boolean(&value)?))
                } else {
                    number(-numeric(&value)?)
                }
            }
            Self::Binary(op, left, right) => {
                let a = left.eval_inner(read, budget, observe)?;
                if op == "??" {
                    return if a.is_null() {
                        right.eval_inner(read, budget, observe)
                    } else {
                        Ok(a)
                    };
                }
                if op == "and" && !boolean(&a)? {
                    return Ok(Value::Bool(false));
                }
                if op == "or" && boolean(&a)? {
                    return Ok(Value::Bool(true));
                }
                let b = right.eval_inner(read, budget, observe)?;
                match op.as_str() {
                    "and" | "or" => Ok(Value::Bool(boolean(&b)?)),
                    "==" | "!=" => {
                        budget.tick(a.to_string().len() + b.to_string().len())?;
                        Ok(Value::Bool(equal(&a, &b) == (op == "==")))
                    }
                    "in" => match b {
                        Value::Array(items) => {
                            for item in items {
                                budget.tick(item.to_string().len())?;
                                if equal(&a, &item) {
                                    return Ok(Value::Bool(true));
                                }
                            }
                            Ok(Value::Bool(false))
                        }
                        Value::Object(items) => Ok(Value::Bool(items.contains_key(string(&a)?))),
                        _ => Err(error(
                            "expressionError",
                            "Membership requires list or record",
                        )),
                    },
                    "+" => match (a, b) {
                        (Value::Array(mut a), Value::Array(b)) => {
                            if a.len() + b.len() > 1024 {
                                return Err(error("limitExceeded", "List concatenation limit"));
                            }
                            budget.tick(a.len() + b.len())?;
                            a.extend(b);
                            Ok(Value::Array(a))
                        }
                        (Value::String(a), b) => {
                            let b = string(&b)?;
                            if a.len() + b.len() > 1_048_576 {
                                return Err(error("limitExceeded", "String size limit"));
                            }
                            budget.tick(a.len() + b.len())?;
                            Ok(Value::String(a + b))
                        }
                        (a, b) => number(numeric(&a)? + numeric(&b)?),
                    },
                    "-" => number(numeric(&a)? - numeric(&b)?),
                    "*" => number(numeric(&a)? * numeric(&b)?),
                    "/" => {
                        let b = numeric(&b)?;
                        if b == 0.0 {
                            return Err(error("expressionError", "Division by zero"));
                        }
                        number(numeric(&a)? / b)
                    }
                    _ => {
                        let order = if let Value::String(a) = a {
                            a.as_str().cmp(string(&b)?)
                        } else {
                            numeric(&a)?
                                .partial_cmp(&numeric(&b)?)
                                .ok_or_else(|| invalid("Invalid comparison"))?
                        };
                        Ok(Value::Bool(match op.as_str() {
                            "<" => order.is_lt(),
                            ">" => order.is_gt(),
                            "<=" => !order.is_gt(),
                            ">=" => !order.is_lt(),
                            _ => return Err(invalid("Unknown operator")),
                        }))
                    }
                }
            }
        }
    }
    fn borrowed<'a>(
        &'a self,
        read: &dyn Fn(&str) -> Result<std::borrow::Cow<'a, Value>>,
        budget: &mut Budget,
        observe: ReadObserver<'_>,
    ) -> Result<BorrowedProjection<'a>> {
        use std::borrow::Cow;
        match self {
            Self::Name(name) => {
                budget.tick(1)?;
                Ok((
                    read(name)?,
                    observe.map(|_| ReadPath {
                        name: name.clone(),
                        keys: vec![],
                    }),
                ))
            }
            Self::Value(value) => {
                budget.tick(1)?;
                Ok((Cow::Borrowed(value), None))
            }
            Self::Constant { value, work, .. } => {
                budget.tick(*work)?;
                Ok((Cow::Borrowed(value.as_ref()), None))
            }
            Self::Access(base, key) => {
                budget.tick(1)?;
                let (base, path) = base.borrowed(read, budget, observe)?;
                let key = key.eval_inner(read, budget, observe)?;
                let value = match base {
                    Cow::Borrowed(base) => access(base, &key).map(Cow::Borrowed),
                    Cow::Owned(base) => access(&base, &key).cloned().map(Cow::Owned),
                }?;
                let path = path.map(|mut path| {
                    path.keys.push(key);
                    path
                });
                Ok((value, path))
            }
            _ => self
                .eval_inner(read, budget, observe)
                .map(|value| (Cow::Owned(value), None)),
        }
    }
}

pub(crate) fn access<'a>(base: &'a Value, key: &Value) -> Result<&'a Value> {
    static NULL: Value = Value::Null;
    match base {
        Value::Object(values) => Ok(values.get(string(key)?).unwrap_or(&NULL)),
        Value::Array(values) => {
            let index = numeric(key)?;
            if index < 0.0 || index.fract() != 0.0 || index >= values.len() as f64 {
                return Err(error("expressionError", "Index out of range"));
            }
            Ok(&values[index as usize])
        }
        _ => Err(error("expressionError", "Cannot access this value")),
    }
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
pub struct Statement {
    pub kind: String,
    pub name: String,
    pub value: Option<Expr>,
    pub into: Option<String>,
    pub body: Vec<Statement>,
    pub alternative: Vec<Statement>,
    pub cleanup: Vec<Statement>,
}
impl Statement {
    fn new(kind: &str) -> Self {
        Self {
            kind: kind.into(),
            name: String::new(),
            value: None,
            into: None,
            body: vec![],
            alternative: vec![],
            cleanup: vec![],
        }
    }
    pub fn walk(&self, visitor: &mut dyn FnMut(&Statement) -> Result<()>) -> Result<()> {
        visitor(self)?;
        for child in self
            .body
            .iter()
            .chain(&self.alternative)
            .chain(&self.cleanup)
        {
            child.walk(visitor)?;
        }
        Ok(())
    }
}

#[derive(Clone)]
struct Token {
    text: String,
    offset: usize,
    value: Option<Value>,
}
fn lex(source: &str) -> Result<Vec<Token>> {
    if source.len() > 1_048_576 {
        return Err(error("limitExceeded", "Language size limit"));
    }
    let bytes = source.as_bytes();
    let mut index = 0;
    let mut tokens = vec![];
    while index < bytes.len() {
        let start = index;
        let character = source[index..].chars().next().unwrap();
        if character.is_whitespace() {
            index += character.len_utf8();
            continue;
        }
        let (text, value);
        if bytes[index] == b'\'' || bytes[index] == b'"' {
            let quote = bytes[index];
            index += 1;
            let mut out = String::new();
            let mut closed = false;
            while index < bytes.len() {
                let character = source[index..].chars().next().unwrap();
                index += character.len_utf8();
                if character as u32 == quote as u32 {
                    closed = true;
                    break;
                }
                if character < ' ' {
                    return Err(invalid("Control character in string"));
                }
                if character != '\\' {
                    out.push(character);
                    continue;
                }
                let escape = *bytes
                    .get(index)
                    .ok_or_else(|| invalid("Unfinished escape"))?;
                index += 1;
                match escape {
                    b'"' | b'\'' | b'\\' | b'/' => out.push(escape as char),
                    b'b' => out.push('\u{8}'),
                    b'f' => out.push('\u{c}'),
                    b'n' => out.push('\n'),
                    b'r' => out.push('\r'),
                    b't' => out.push('\t'),
                    b'u' => {
                        let raw = source
                            .get(index..index + 4)
                            .ok_or_else(|| invalid("Unfinished Unicode escape"))?;
                        let mut code = u32::from_str_radix(raw, 16)
                            .map_err(|_| invalid("Invalid Unicode escape"))?;
                        index += 4;
                        if (0xD800..=0xDBFF).contains(&code) {
                            if bytes.get(index..index + 2) != Some(b"\\u") {
                                return Err(invalid("Unpaired surrogate"));
                            }
                            index += 2;
                            let low = u32::from_str_radix(
                                source
                                    .get(index..index + 4)
                                    .ok_or_else(|| invalid("Unpaired surrogate"))?,
                                16,
                            )
                            .map_err(|_| invalid("Unpaired surrogate"))?;
                            index += 4;
                            if !(0xDC00..=0xDFFF).contains(&low) {
                                return Err(invalid("Unpaired surrogate"));
                            }
                            code = 0x10000 + ((code - 0xD800) << 10) + (low - 0xDC00);
                        }
                        out.push(
                            char::from_u32(code).ok_or_else(|| invalid("Unpaired surrogate"))?,
                        );
                    }
                    _ => return Err(invalid("Invalid escape")),
                }
            }
            if !closed {
                return Err(invalid("Unterminated string"));
            }
            text = "string".to_owned();
            value = Some(Value::String(out));
        } else if bytes[index].is_ascii_digit() {
            if bytes[index] == b'0' {
                index += 1;
            } else {
                while index < bytes.len() && bytes[index].is_ascii_digit() {
                    index += 1;
                }
            }
            if bytes.get(index) == Some(&b'.') {
                index += 1;
                let begin = index;
                while index < bytes.len() && bytes[index].is_ascii_digit() {
                    index += 1;
                }
                if begin == index {
                    return Err(invalid("Invalid number"));
                }
            }
            if bytes
                .get(index)
                .is_some_and(|byte| *byte == b'e' || *byte == b'E')
            {
                index += 1;
                if bytes
                    .get(index)
                    .is_some_and(|byte| *byte == b'+' || *byte == b'-')
                {
                    index += 1;
                }
                let begin = index;
                while index < bytes.len() && bytes[index].is_ascii_digit() {
                    index += 1;
                }
                if begin == index {
                    return Err(invalid("Invalid number"));
                }
            }
            text = "number".into();
            value = Some(number(
                source[start..index]
                    .parse::<f64>()
                    .map_err(|_| invalid("Invalid number"))?,
            )?);
        } else if bytes[index].is_ascii_alphabetic() || bytes[index] == b'_' {
            index += 1;
            while index < bytes.len()
                && (bytes[index].is_ascii_alphanumeric() || bytes[index] == b'_')
            {
                index += 1;
            }
            text = source[start..index].into();
            value = None;
        } else {
            let two = source.get(index..index + 2).unwrap_or("");
            text = if ["??", "==", "!=", "<=", ">="].contains(&two) {
                two.into()
            } else {
                character.to_string()
            };
            if ![
                "?", "??", "==", "!=", "<=", ">=", "<", ">", "+", "-", "*", "/", "(", ")", "[",
                "]", "{", "}", ".", ",", ":", ";", "=",
            ]
            .contains(&text.as_str())
            {
                return Err(Diagnostic {
                    location: Some(format!("offset {index}")),
                    ..invalid("Unknown language token")
                });
            }
            index += text.len();
            value = None;
        }
        tokens.push(Token {
            text,
            offset: start,
            value,
        });
        if tokens.len() > 100_000 {
            return Err(error("limitExceeded", "Too many tokens"));
        }
    }
    tokens.push(Token {
        text: "EOF".into(),
        offset: source.len(),
        value: None,
    });
    Ok(tokens)
}

pub struct Parser {
    tokens: Vec<Token>,
    index: usize,
    depth: usize,
}
impl Parser {
    pub fn new(source: &str) -> Result<Self> {
        Ok(Self {
            tokens: lex(source)?,
            index: 0,
            depth: 0,
        })
    }
    pub fn text(&self) -> &str {
        &self.tokens[self.index].text
    }
    fn take(&mut self) -> Result<Token> {
        let token = self
            .tokens
            .get(self.index)
            .cloned()
            .ok_or_else(|| invalid("Unexpected end of source"))?;
        if token.text == "EOF" {
            return Err(invalid("Unexpected end of source"));
        }
        self.index += 1;
        Ok(token)
    }
    pub fn accept(&mut self, token: &str) -> bool {
        if self.text() == token {
            if token != "EOF" {
                self.index += 1;
            }
            true
        } else {
            false
        }
    }
    pub fn expect(&mut self, token: &str) -> Result<()> {
        if self.accept(token) {
            Ok(())
        } else {
            Err(Diagnostic {
                location: Some(format!("offset {}", self.tokens[self.index].offset)),
                ..invalid("Unexpected language token")
            })
        }
    }
    pub fn end(&mut self) -> Result<()> {
        self.expect("EOF")
    }
    pub fn name(&mut self) -> Result<String> {
        let token = self.take()?;
        if !identifier(&token.text) {
            return Err(invalid("Expected identifier"));
        }
        Ok(token.text)
    }
    pub fn path(&mut self) -> Result<String> {
        let mut result = self.name()?;
        while self.accept(".") {
            result.push('.');
            result.push_str(&self.name()?);
        }
        Ok(result)
    }
    pub fn expression(&mut self) -> Result<Expr> {
        self.parse(1)
    }
    fn parse(&mut self, min: usize) -> Result<Expr> {
        self.depth += 1;
        if self.depth > 64 {
            return Err(error("limitExceeded", "Expression nesting limit"));
        }
        let mut expr = if self.text() == "not" || self.text() == "-" {
            let op = self.take()?.text;
            Expr::Unary(op, Box::new(self.parse(8)?))
        } else if self.accept("(") {
            let expr = self.expression()?;
            self.expect(")")?;
            expr
        } else if self.accept("[") {
            let mut items = vec![];
            if !self.accept("]") {
                loop {
                    items.push(self.expression()?);
                    if !self.accept(",") {
                        break;
                    }
                }
                self.expect("]")?;
            }
            Expr::Array(items)
        } else if self.accept("{") {
            let mut items = vec![];
            if !self.accept("}") {
                loop {
                    let key = if self.text() == "string" && self.tokens[self.index].value.is_some()
                    {
                        string(&self.take()?.value.unwrap())?.to_owned()
                    } else {
                        self.name()?
                    };
                    self.expect(":")?;
                    if items.iter().any(|(name, _)| name == &key) {
                        return Err(invalid("Duplicate record key"));
                    }
                    items.push((key, self.expression()?));
                    if !self.accept(",") {
                        break;
                    }
                }
                self.expect("}")?;
            }
            Expr::Record(items)
        } else if self.tokens[self.index].value.is_some() {
            Expr::Value(self.take()?.value.unwrap())
        } else if self.accept("true") {
            Expr::Value(Value::Bool(true))
        } else if self.accept("false") {
            Expr::Value(Value::Bool(false))
        } else if self.accept("null") {
            Expr::Value(Value::Null)
        } else {
            Expr::Name(self.name()?)
        };
        loop {
            if self.accept(".") {
                expr = Expr::Access(
                    Box::new(expr),
                    Box::new(Expr::Value(Value::String(self.name()?))),
                );
            } else if self.accept("[") {
                let key = self.expression()?;
                self.expect("]")?;
                expr = Expr::Access(Box::new(expr), Box::new(key));
            } else {
                break;
            }
            if expr.height() > 64 {
                return Err(error("limitExceeded", "Expression nesting limit"));
            }
        }
        loop {
            let precedence = match self.text() {
                "??" => 1,
                "or" => 2,
                "and" => 3,
                "==" | "!=" => 4,
                "in" | "<" | ">" | "<=" | ">=" => 5,
                "+" | "-" => 6,
                "*" | "/" => 7,
                _ => 0,
            };
            if precedence < min {
                break;
            }
            let op = self.take()?.text;
            expr = Expr::Binary(op, Box::new(expr), Box::new(self.parse(precedence + 1)?));
            if expr.height() > 64 {
                return Err(error("limitExceeded", "Expression nesting limit"));
            }
        }
        if min == 1 && self.accept("?") {
            let yes = self.expression()?;
            self.expect(":")?;
            expr = Expr::Conditional(Box::new(expr), Box::new(yes), Box::new(self.expression()?));
            if expr.height() > 64 {
                return Err(error("limitExceeded", "Expression nesting limit"));
            }
        }
        self.depth -= 1;
        Ok(expr)
    }
    pub fn block(&mut self, stops: &[&str]) -> Result<Vec<Statement>> {
        self.depth += 1;
        if self.depth > 64 {
            return Err(error("limitExceeded", "Script nesting limit"));
        }
        let mut statements = vec![];
        while !stops.contains(&self.text()) {
            if self.accept(";") {
                continue;
            }
            let kind = self.take()?.text;
            let mut stmt = Statement::new(&kind);
            match kind.as_str() {
                "let" => {
                    stmt.name = self.name()?;
                    self.expect("be")?;
                    stmt.value = Some(self.expression()?);
                }
                "set" => {
                    stmt.name = self.path()?;
                    self.expect("to")?;
                    stmt.value = Some(self.expression()?);
                }
                "toggle" => stmt.name = self.path()?,
                "call" => {
                    stmt.name = self.path()?;
                    stmt.value = Some(if self.accept("with") {
                        self.expression()?
                    } else {
                        Expr::Value(Value::Object(Map::new()))
                    });
                    if self.accept("into") {
                        stmt.into = Some(self.name()?);
                    }
                }
                "emit" => {
                    stmt.name = self.name()?;
                    stmt.value = Some(if self.accept("with") {
                        self.expression()?
                    } else {
                        Expr::Value(Value::Null)
                    });
                }
                "navigate" | "present" => {
                    if self.text() != "string" || self.tokens[self.index].value.is_none() {
                        return Err(invalid("Route must be a static string"));
                    }
                    stmt.name = string(&self.take()?.value.unwrap())?.to_owned();
                    if stmt.name.is_empty() {
                        return Err(invalid("Empty route"));
                    }
                    stmt.value = Some(if self.accept("with") {
                        self.expression()?
                    } else {
                        Expr::Value(Value::Object(Map::new()))
                    });
                }
                "dismiss" | "return" => (),
                "if" => {
                    stmt.value = Some(self.expression()?);
                    self.expect("then")?;
                    stmt.body = self.block(&["else", "end"])?;
                    if self.accept("else") {
                        stmt.alternative = self.block(&["end"])?;
                    }
                    self.expect("end")?;
                }
                "try" => {
                    stmt.body = self.block(&["catch", "finally", "end"])?;
                    if self.accept("catch") {
                        stmt.name = self.name()?;
                        stmt.alternative = self.block(&["finally", "end"])?;
                    }
                    let cleanup = self.accept("finally");
                    if cleanup {
                        stmt.cleanup = self.block(&["end"])?;
                    }
                    if stmt.name.is_empty() && !cleanup {
                        return Err(invalid("try requires catch or finally"));
                    }
                    self.expect("end")?;
                }
                _ => return Err(invalid("Unknown script command")),
            }
            if !["if", "try"].contains(&kind.as_str())
                && !stops.contains(&self.text())
                && self.text() != ";"
            {
                return Err(Diagnostic {
                    location: Some(format!("offset {}", self.tokens[self.index].offset)),
                    ..invalid("Missing command separator")
                });
            }
            statements.push(stmt);
        }
        self.depth -= 1;
        Ok(statements)
    }
}
pub fn expression(source: &str) -> Result<Expr> {
    let mut parser = Parser::new(source)?;
    let expr = parser.expression()?;
    parser.end()?;
    // Large literal projections (notably initial calendar pages) otherwise
    // rebuild records and check the clock for every field on every UI edit.
    // Prepare only successful constants. An invalid literal in an unreachable
    // branch must keep its original lazy failure behavior.
    if matches!(expr, Expr::Array(_) | Expr::Record(_)) {
        let mut names = vec![];
        expr.names(&mut names);
        if names.is_empty() {
            let mut budget = Budget::default();
            if let Ok(value) = expr.eval(&|_| Err(invalid("Nonconstant expression")), &mut budget)
                && budget.spent_work() >= 64
            {
                return Ok(Expr::Constant {
                    value: Arc::new(value),
                    work: budget.spent_work(),
                    height: expr.height(),
                });
            }
        }
    }
    Ok(expr)
}
pub fn script(source: &str) -> Result<Vec<Statement>> {
    let mut parser = Parser::new(source)?;
    let block = parser.block(&["EOF"])?;
    parser.end()?;
    Ok(block)
}
