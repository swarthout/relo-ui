//! Resumable logical scripts. Hosts execute effects outside this engine and its locks.
use crate::{
    Diagnostic,
    clock::Instant,
    contracts::builtins,
    document::{CompiledDocument, Registrations},
    error, invalid,
    language::{self, Budget, Expr, Result, Statement, boolean, record},
    preparation::{Environment, PreparedSession, read_shared, serialized_bytes},
};
use serde::{Deserialize, Serialize};
use serde_json::{Map, Value, json};
use std::{
    collections::{BTreeMap, VecDeque},
    time::Duration,
};

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct Effect {
    pub id: u64,
    pub owner: String,
    pub generation: u64,
    pub kind: String,
    pub name: String,
    pub target: Option<String>,
    pub payload: Value,
    pub timeout_ms: u64,
}
#[derive(Default, Serialize)]
pub struct Turn {
    pub candidate: Option<Value>,
    pub effects: Vec<Effect>,
    pub outputs: Vec<Value>,
    pub errors: Vec<Diagnostic>,
    pub cancelled: Vec<u64>,
}
#[derive(Clone)]
enum Control {
    Error(Diagnostic),
    Return,
    Cancel,
}
#[derive(Clone)]
enum FrameKind {
    Block,
    Try {
        name: String,
        catch: Vec<Statement>,
        finally: Vec<Statement>,
        outer: Map<String, Value>,
    },
    Catch {
        finally: Vec<Statement>,
        outer: Map<String, Value>,
    },
    Finally {
        pending: Option<Control>,
    },
}
#[derive(Clone)]
struct Frame {
    block: Vec<Statement>,
    index: usize,
    locals: Map<String, Value>,
    kind: FrameKind,
    cleanup: bool,
}
impl Frame {
    fn block(block: Vec<Statement>, locals: Map<String, Value>, cleanup: bool) -> Self {
        Self {
            block,
            index: 0,
            locals,
            kind: FrameKind::Block,
            cleanup,
        }
    }
}
struct Waiting {
    effect: Effect,
    into: Option<String>,
    host_write: Option<(String, Value)>,
    started: Instant,
}
struct PendingEffect {
    kind: String,
    name: String,
    target: Option<String>,
    payload: Value,
    into: Option<String>,
    write: Option<Value>,
}
enum Checkpoint {
    Resume,
    Effect(PendingEffect),
}
struct Job {
    id: String,
    key: String,
    generation: u64,
    payload: Value,
    busy: Option<String>,
    frames: Vec<Frame>,
    waiting: Option<Waiting>,
    checkpoint: Option<Checkpoint>,
    budget: Budget,
}

pub struct Runtime {
    pub core: PreparedSession,
    jobs: BTreeMap<String, Job>,
    generation: u64,
    next_effect: u64,
    queue: VecDeque<(String, String, Value)>,
    outputs: VecDeque<(String, String, Value)>,
    attachment: Option<String>,
    enabled: bool,
    closed: bool,
    replacement: bool,
    chain_count: usize,
    // Logical state/host writes need preparation; locals and effect completion do not.
    // Keep this set until commit, so a rejected native-prop batch is retried later.
    presentation_dirty: bool,
}
impl Runtime {
    pub fn new(
        document: CompiledDocument,
        registrations: Registrations,
        host: Map<String, Value>,
    ) -> Result<Self> {
        Ok(Self {
            core: PreparedSession::new(document, registrations, host)?,
            jobs: BTreeMap::new(),
            generation: 0,
            next_effect: 0,
            queue: VecDeque::new(),
            outputs: VecDeque::new(),
            attachment: None,
            enabled: true,
            closed: false,
            replacement: false,
            chain_count: 0,
            presentation_dirty: false,
        })
    }
    fn open(&self) -> Result<()> {
        if self.closed {
            Err(error("closedSession", "Session is closed"))
        } else {
            Ok(())
        }
    }
    pub fn attach(&mut self, owner: String, enabled: bool) -> Result<()> {
        self.open()?;
        if self.attachment.as_ref().is_some_and(|old| old != &owner) {
            return Err(error("attachmentConflict", "Session already attached"));
        }
        self.attachment = Some(owner);
        self.enabled = enabled;
        Ok(())
    }
    pub fn detach(&mut self, owner: &str) {
        if self.attachment.as_deref() == Some(owner) {
            self.attachment = None;
            self.enabled = true;
        }
    }
    pub fn set_enabled(&mut self, enabled: bool) {
        self.enabled = enabled;
    }
    pub fn update_host(&mut self, host: Map<String, Value>) -> Result<Turn> {
        self.open()?;
        if self.core.host != host {
            self.core.host = host;
            self.presentation_dirty = true;
        }
        let mut turn = Turn::default();
        self.flush(&mut turn);
        Ok(turn)
    }
    pub fn prepare_update(&mut self, data: Map<String, Value>, reset: bool) -> Result<Value> {
        self.open()?;
        self.replacement = reset;
        let result = self.core.prepare_update(data, reset);
        if result.is_err() {
            self.replacement = false;
        }
        result
    }
    pub fn prepare_replace(&mut self, document: CompiledDocument) -> Result<Value> {
        self.open()?;
        self.replacement = true;
        let result = self.core.prepare_replace(document);
        if result.is_err() {
            self.replacement = false;
        }
        result
    }
    pub fn abort(&mut self) -> Turn {
        self.core.abort();
        self.replacement = false;
        let mut turn = Turn::default();
        self.resume_checkpoints(&mut turn);
        self.drain(&mut turn);
        turn
    }
    pub fn commit(&mut self, token: u64) -> Result<Turn> {
        self.open()?;
        self.core.commit(token)?;
        self.presentation_dirty = false;
        let mut turn = Turn::default();
        let removed: Vec<_> = self
            .jobs
            .iter()
            .filter(|(_, job)| self.replacement || !self.core.stage.targets.contains_key(&job.id))
            .map(|(key, _)| key.clone())
            .collect();
        for key in removed {
            self.cancel(&key, false, &mut turn);
        }
        if self.replacement {
            self.outputs.clear();
            self.queue.clear();
        }
        self.replacement = false;
        self.resume_checkpoints(&mut turn);
        self.drain(&mut turn);
        Ok(turn)
    }
    pub fn close(&mut self) -> Turn {
        if self.closed {
            return Turn::default();
        }
        self.closed = true;
        let mut turn = Turn::default();
        for key in self.jobs.keys().cloned().collect::<Vec<_>>() {
            self.cancel(&key, false, &mut turn);
        }
        self.core.abort();
        self.core.stage.states.clear();
        self.core.stage.targets.clear();
        self.core.stage.refs.clear();
        self.core.clear_caches();
        self.queue.clear();
        self.outputs.clear();
        self.attachment = None;
        turn
    }
    pub fn dispatch(&mut self, id: String, event: String, payload: Value) -> Result<Turn> {
        self.open()?;
        let mut turn = Turn::default();
        if !self.enabled {
            return Ok(turn);
        }
        self.chain_count = 0;
        self.enqueue(id, event, payload)?;
        self.drain(&mut turn);
        Ok(turn)
    }
    fn enqueue(&mut self, id: String, event: String, payload: Value) -> Result<()> {
        if self.queue.len() >= 64 {
            return Err(error("limitExceeded", "Event queue limit"));
        }
        self.queue.push_back((id, event, payload));
        Ok(())
    }
    fn drain(&mut self, turn: &mut Turn) {
        loop {
            if turn.candidate.is_some() {
                break;
            }
            if self.queue.is_empty() && self.outputs.is_empty() {
                break;
            }
            self.chain_count += 1;
            if self.chain_count > 64 {
                self.queue.clear();
                self.outputs.clear();
                turn.errors
                    .push(error("limitExceeded", "Event cycle limit"));
                break;
            }
            if let Some((boundary, name, payload)) = self.outputs.pop_front() {
                if let Some(boundary) = self.core.stage.boundaries.get(&boundary) {
                    if boundary.root {
                        turn.outputs.push(json!({"name":name,"payload":payload}));
                    } else if let Some(caller) = &boundary.caller
                        && let Err(e) = self.enqueue(caller.clone(), name, payload)
                    {
                        turn.errors.push(e);
                    }
                }
            } else if let Some((id, event, payload)) = self.queue.pop_front()
                && let Err(e) = self.start(id, event, payload, turn)
            {
                turn.errors.push(e);
            }
        }
    }
    fn resume_checkpoints(&mut self, turn: &mut Turn) {
        let keys: Vec<_> = self
            .jobs
            .iter()
            .filter(|(_, job)| job.checkpoint.is_some())
            .map(|(k, _)| k.clone())
            .collect();
        for key in keys {
            if turn.candidate.is_some() {
                break;
            }
            let mut job = self.jobs.remove(&key).unwrap();
            job.budget.resume();
            match job.checkpoint.take().unwrap() {
                Checkpoint::Resume => self.run(job, turn),
                Checkpoint::Effect(PendingEffect {
                    kind,
                    name,
                    target,
                    payload,
                    into,
                    write,
                }) => {
                    let resolved = if kind == "command" {
                        self.env(&job)
                            .and_then(|env| {
                                if self.attachment.is_none() {
                                    return Err(error("missingRef", "Surface detached"));
                                }
                                self.core
                                    .stage
                                    .refs
                                    .get(&format!("{}/{}", env.ref_scope, target.as_ref().unwrap()))
                                    .cloned()
                                    .ok_or_else(|| error("missingRef", "Ref unavailable"))
                            })
                            .map(Some)
                    } else {
                        Ok(target)
                    };
                    match resolved {
                        Ok(target) => {
                            self.yield_effect(
                                &mut job,
                                PendingEffect {
                                    kind,
                                    name,
                                    target,
                                    payload,
                                    into,
                                    write,
                                },
                                turn,
                            );
                            self.jobs.insert(key, job);
                        }
                        Err(e) => {
                            if let Some(control) = Self::unwind(&mut job, Some(Control::Error(e))) {
                                self.finish(job, Some(control), turn);
                            } else {
                                self.run(job, turn);
                            }
                        }
                    }
                }
            }
        }
    }
    fn flush(&mut self, turn: &mut Turn) {
        if !self.presentation_dirty || turn.candidate.is_some() {
            return;
        }
        match self.core.prepare_update(self.core.data.clone(), false) {
            Ok(candidate) => turn.candidate = Some(candidate),
            Err(e) => {
                turn.candidate = None;
                turn.errors.push(e);
            }
        }
    }
    fn env(&self, job: &Job) -> Result<Environment> {
        self.core
            .stage
            .targets
            .get(&job.id)
            .map(|t| t.env.clone())
            .ok_or_else(|| error("cancelled", "Instance destroyed"))
    }
    fn eval(&self, job: &mut Job, expr: &Expr, locals: &Map<String, Value>) -> Result<Value> {
        let env = self.env(job)?;
        expr.eval_shared(
            &|name| {
                if name == "event" {
                    Ok(std::borrow::Cow::Borrowed(&job.payload))
                } else if let Some(value) = locals.get(name) {
                    Ok(std::borrow::Cow::Borrowed(value))
                } else {
                    read_shared(&env, name, &self.core.stage.states, &self.core.host)
                }
            },
            &mut job.budget,
        )
    }
    fn bind(
        &self,
        job: &Job,
        locals: &mut Map<String, Value>,
        name: &str,
        value: Value,
    ) -> Result<()> {
        language::local_name(name)?;
        let env = self.env(job)?;
        if locals.contains_key(name)
            || env.value(name).is_some()
            || env.scopes.iter().any(|id| {
                self.core
                    .stage
                    .states
                    .get(id)
                    .is_some_and(|s| s.contains_key(name))
            })
        {
            return Err(invalid("Local shadows scope"));
        }
        if self
            .retained_values(Some(job))
            .saturating_add(serialized_bytes(&value))
            > 8 * 1024 * 1024
        {
            return Err(error("limitExceeded", "Invocation retained value limit"));
        }
        locals.insert(name.into(), value);
        Ok(())
    }
    fn retained_values(&self, current: Option<&Job>) -> usize {
        fn size(job: &Job) -> usize {
            serialized_bytes(&job.payload)
                + job
                    .frames
                    .iter()
                    .map(|frame| serialized_bytes(&frame.locals))
                    .sum::<usize>()
                + job
                    .waiting
                    .as_ref()
                    .map_or(0, |w| serialized_bytes(&w.effect.payload))
        }
        self.core.stage.retained_bytes()
            + serialized_bytes(&self.core.data)
            + serialized_bytes(&self.core.host)
            + self.jobs.values().map(size).sum::<usize>()
            + current.map_or(0, size)
    }
    fn assign(
        &mut self,
        env: &Environment,
        path: &str,
        value: Value,
        cleanup: bool,
        allow_busy: bool,
    ) -> Result<Option<(String, Value)>> {
        let parts: Vec<_> = path.split('.').collect();
        if parts[0] == "host" {
            if cleanup {
                return Err(invalid("Host writes forbidden during cancellation"));
            }
            if parts.len() != 2 || !self.core.registrations.bindings.contains(parts[1]) {
                return Err(invalid("Unknown host binding"));
            }
            return Ok(Some((parts[1].into(), value)));
        }
        let owner = env
            .scopes
            .iter()
            .rev()
            .find(|id| {
                self.core
                    .stage
                    .states
                    .get(*id)
                    .is_some_and(|s| s.contains_key(parts[0]))
            })
            .ok_or_else(|| invalid("Not writable"))?;
        if !allow_busy
            && self
                .core
                .stage
                .busy
                .contains_key(&(owner.clone(), parts[0].into()))
        {
            return Err(invalid("Busy field is runtime-owned"));
        }
        fn patch(
            record: &Map<String, Value>,
            parts: &[&str],
            value: Value,
        ) -> Result<Map<String, Value>> {
            let old = record
                .get(parts[0])
                .ok_or_else(|| invalid("Cannot create state field"))?;
            let mut result = record.clone();
            result.insert(
                parts[0].into(),
                if parts.len() == 1 {
                    value
                } else {
                    Value::Object(patch(crate::language::record(old)?, &parts[1..], value)?)
                },
            );
            Ok(result)
        }
        let state = patch(&self.core.stage.states[owner], &parts, value)?;
        if self.core.stage.states[owner] == state {
            return Ok(None);
        }
        let old = self.core.stage.states.insert(owner.clone(), state).unwrap();
        if self.core.stage.retained_bytes() > 8 * 1024 * 1024 {
            self.core.stage.states.insert(owner.clone(), old);
            return Err(error("limitExceeded", "Retained value limit"));
        }
        self.presentation_dirty = true;
        Ok(None)
    }
    fn start(&mut self, id: String, event: String, payload: Value, turn: &mut Turn) -> Result<()> {
        let Some(target) = self.core.stage.targets.get(&id).cloned() else {
            return Ok(());
        };
        let (tag, model, handler) = {
            let element = self.core.find_element(target.site).unwrap();
            (
                element.tag.clone(),
                element.attributes.get("model").cloned(),
                element
                    .handlers
                    .get(&event)
                    .cloned()
                    .unwrap_or(crate::document::Handler {
                        statements: vec![],
                        latest: false,
                        busy: None,
                    }),
            )
        };
        // An event needs only its handler, not a clone of the element's entire
        // XML subtree (which may be the whole screen for a Scroll).
        let events = if let Some(contract) = builtins().get(&tag) {
            contract.events.iter().cloned().collect()
        } else if let Some(definition) = self.core.document.definitions.get(&tag) {
            definition.events.clone()
        } else {
            self.core.registrations.components[&tag].events.clone()
        };
        if !events.contains(&event) {
            return Err(invalid("Unsupported event"));
        }
        let mut model_write = None;
        if event == "change"
            && let Some(path) = model.as_ref()
        {
            let value = record(&payload)?
                .get("value")
                .ok_or_else(|| invalid("change requires value"))?
                .clone();
            match tag.as_str() {
                "TextField" | "TextArea" => {
                    language::string(&value)?;
                }
                "Toggle" => {
                    boolean(&value)?;
                }
                _ => (),
            }
            model_write = self.assign(&target.env, path, value, false, false)?;
            self.flush(turn);
        }
        if event == "change" && handler.busy.is_none() && handler.statements.len() == 1 {
            let statement = &handler.statements[0];
            if statement.kind == "emit"
                && statement.name == "change"
                && matches!(&statement.value,Some(Expr::Name(n)) if n=="event")
                && model_write.is_none()
                && let Some(boundary) = self.core.stage.boundaries.get(&target.env.boundary)
                && !boundary.root
                && let Some(caller) = &boundary.caller
            {
                return self.enqueue(caller.clone(), event, payload);
            }
        }
        let key = format!("{id}/{event}");
        if self.jobs.contains_key(&key) {
            if !handler.latest {
                return Ok(());
            }
            self.cancel(&key, true, turn);
        }
        if self.jobs.len() >= 64 {
            return Err(error("limitExceeded", "Pending invocation limit"));
        }
        self.generation += 1;
        if let Some(field) = &handler.busy {
            self.assign(&target.env, field, Value::Bool(true), false, true)?;
        }
        let mut job = Job {
            id,
            key: key.clone(),
            generation: self.generation,
            payload,
            busy: handler.busy.clone(),
            frames: vec![Frame::block(handler.statements.clone(), Map::new(), false)],
            waiting: None,
            checkpoint: None,
            budget: Budget::default(),
        };
        if let Some((name, value)) = model_write {
            self.yield_effect(
                &mut job,
                PendingEffect {
                    kind: "binding".into(),
                    name,
                    target: None,
                    payload: value.clone(),
                    into: None,
                    write: Some(value),
                },
                turn,
            );
            self.jobs.insert(key, job);
        } else if turn.candidate.is_some() {
            job.checkpoint = Some(Checkpoint::Resume);
            job.budget.pause();
            self.jobs.insert(key, job);
        } else {
            self.run(job, turn);
        }
        Ok(())
    }
    fn yield_effect(&mut self, job: &mut Job, pending: PendingEffect, turn: &mut Turn) {
        if turn.candidate.is_some() {
            job.checkpoint = Some(Checkpoint::Effect(pending));
            return;
        }
        let PendingEffect {
            kind,
            name,
            target,
            payload,
            into,
            write,
        } = pending;
        self.next_effect += 1;
        let effect = Effect {
            id: self.next_effect,
            owner: job.id.clone(),
            generation: job.generation,
            kind,
            name: name.clone(),
            target,
            payload,
            timeout_ms: 30_000,
        };
        job.waiting = Some(Waiting {
            effect: effect.clone(),
            into,
            host_write: write.map(|v| (name, v)),
            started: Instant::now(),
        });
        turn.effects.push(effect);
    }
    pub fn complete(
        &mut self,
        id: u64,
        result: std::result::Result<Value, Diagnostic>,
    ) -> Result<Turn> {
        self.open()?;
        let mut turn = Turn::default();
        let Some(key) = self
            .jobs
            .iter()
            .find(|(_, j)| j.waiting.as_ref().is_some_and(|w| w.effect.id == id))
            .map(|(k, _)| k.clone())
        else {
            return Ok(turn);
        };
        self.chain_count = 0;
        let mut job = self.jobs.remove(&key).unwrap();
        let waiting = job.waiting.take().unwrap();
        let result = if waiting.started.elapsed() > Duration::from_secs(30) {
            Err(error("timeout", "Action timed out"))
        } else {
            result
        };
        job.budget = Budget::default();
        let continuation = match result {
            Ok(value) => {
                if let Some((name, value)) = waiting.host_write {
                    if self.core.host.get(&name) != Some(&value) {
                        self.core.host.insert(name, value);
                        self.presentation_dirty = true;
                    }
                    self.flush(&mut turn);
                }
                if let Some(into) = waiting.into {
                    let mut frame = job.frames.pop().unwrap();
                    let bound = self.bind(&job, &mut frame.locals, &into, value);
                    job.frames.push(frame);
                    bound.err().map(Control::Error)
                } else {
                    None
                }
            }
            Err(e) => Some(Control::Error(e)),
        };
        if let Some(control) = continuation
            && let Some(control) = Self::unwind(&mut job, Some(control))
        {
            self.finish(job, Some(control), &mut turn);
            self.drain(&mut turn);
            return Ok(turn);
        }
        if turn.candidate.is_some() {
            job.checkpoint = Some(Checkpoint::Resume);
            job.budget.pause();
            self.jobs.insert(key, job);
        } else {
            self.run(job, &mut turn);
        }
        self.drain(&mut turn);
        Ok(turn)
    }
    /// The native scheduler calls this after the advertised deadline even if a host never returns.
    pub fn timeout(&mut self, id: u64) -> Result<Turn> {
        self.complete(id, Err(error("timeout", "Action timed out")))
    }
    fn cancel(&mut self, key: &str, cleanup: bool, turn: &mut Turn) {
        let Some(mut job) = self.jobs.remove(key) else {
            return;
        };
        if let Some(waiting) = job.waiting.take() {
            turn.cancelled.push(waiting.effect.id);
        }
        if cleanup && !self.closed && self.core.stage.targets.contains_key(&job.id) {
            job.budget = Budget::default();
            if Self::unwind(&mut job, Some(Control::Cancel)).is_none() {
                self.run(job, turn);
            }
        }
    }
    fn unwind(job: &mut Job, mut control: Option<Control>) -> Option<Control> {
        while let Some(frame) = job.frames.pop() {
            match frame.kind {
                FrameKind::Try {
                    name,
                    catch,
                    finally,
                    outer,
                } => {
                    if let Some(Control::Error(e)) = &control
                        && !name.is_empty()
                        && !frame.cleanup
                    {
                        let mut locals = outer.clone();
                        locals.insert(
                            name,
                            json!({"code":e.code,"message":e.message,"location":e.location}),
                        );
                        job.frames.push(Frame {
                            block: catch,
                            index: 0,
                            locals,
                            kind: FrameKind::Catch { finally, outer },
                            cleanup: frame.cleanup,
                        });
                        return None;
                    }
                    if !finally.is_empty() {
                        job.frames.push(Frame {
                            block: finally,
                            index: 0,
                            locals: outer,
                            kind: FrameKind::Finally {
                                pending: control.clone(),
                            },
                            cleanup: frame.cleanup || matches!(control, Some(Control::Cancel)),
                        });
                        return None;
                    }
                }
                FrameKind::Catch { finally, outer } => {
                    if !finally.is_empty() {
                        let cleanup = frame.cleanup || matches!(control, Some(Control::Cancel));
                        job.frames.push(Frame {
                            block: finally,
                            index: 0,
                            locals: outer,
                            kind: FrameKind::Finally { pending: control },
                            cleanup,
                        });
                        return None;
                    }
                }
                FrameKind::Finally { pending } => {
                    if control.is_none() {
                        control = pending;
                    }
                }
                FrameKind::Block => (),
            }
            control.as_ref()?;
        }
        control
    }
    fn finish(&mut self, job: Job, control: Option<Control>, turn: &mut Turn) {
        if let Some(Control::Error(e)) = &control {
            turn.errors.push(e.clone());
        }
        if !matches!(control, Some(Control::Cancel))
            && let Ok(env) = self.env(&job)
        {
            if let Some(field) = job.busy
                && let Err(e) = self.assign(&env, &field, Value::Bool(false), false, true)
            {
                turn.errors.push(e);
            }
            self.flush(turn);
        }
    }
    fn run(&mut self, mut job: Job, turn: &mut Turn) {
        loop {
            let Some(frame) = job.frames.last_mut() else {
                self.finish(job, None, turn);
                break;
            };
            if frame.index == frame.block.len() {
                let control = Self::unwind(&mut job, None);
                if let Some(control) = control {
                    self.finish(job, Some(control), turn);
                    break;
                }
                continue;
            }
            let statement = frame.block[frame.index].clone();
            frame.index += 1;
            let locals = frame.locals.clone();
            let cleanup = frame.cleanup;
            let action = self.step(&mut job, &statement, locals, cleanup, turn);
            match action {
                Ok(true) => {
                    job.budget.pause();
                    self.jobs.insert(job.key.clone(), job);
                    break;
                }
                Ok(false) => (),
                Err(control) => {
                    if let Some(control) = Self::unwind(&mut job, Some(control)) {
                        self.finish(job, Some(control), turn);
                        break;
                    }
                }
            }
        }
    }
    fn step(
        &mut self,
        job: &mut Job,
        s: &Statement,
        locals: Map<String, Value>,
        cleanup: bool,
        turn: &mut Turn,
    ) -> std::result::Result<bool, Control> {
        if s.kind == "return" {
            job.budget.tick(1).map_err(Control::Error)?;
            return Err(Control::Return);
        }
        self.instruction(job, s, locals, cleanup, turn)
            .map_err(Control::Error)
    }
    fn instruction(
        &mut self,
        job: &mut Job,
        s: &Statement,
        locals: Map<String, Value>,
        cleanup: bool,
        turn: &mut Turn,
    ) -> Result<bool> {
        job.budget.tick(1)?;
        match s.kind.as_str() {
            "let" => {
                let value = self.eval(job, s.value.as_ref().unwrap(), &locals)?;
                let mut frame = job.frames.pop().unwrap();
                let result = self.bind(job, &mut frame.locals, &s.name, value);
                job.frames.push(frame);
                result?;
            }
            "set" | "toggle" => {
                let value = if s.kind == "toggle" {
                    Value::Bool(!boolean(&self.eval(
                        job,
                        &language::expression(&s.name)?,
                        &locals,
                    )?)?)
                } else {
                    self.eval(job, s.value.as_ref().unwrap(), &locals)?
                };
                let env = self.env(job)?;
                if let Some((name, value)) = self.assign(&env, &s.name, value, cleanup, false)? {
                    self.flush(turn);
                    self.yield_effect(
                        job,
                        PendingEffect {
                            kind: "binding".into(),
                            name,
                            target: None,
                            payload: value.clone(),
                            into: None,
                            write: Some(value),
                        },
                        turn,
                    );
                    return Ok(true);
                }
            }
            "if" => {
                let condition = boolean(&self.eval(job, s.value.as_ref().unwrap(), &locals)?)?;
                job.frames.push(Frame::block(
                    if condition {
                        s.body.clone()
                    } else {
                        s.alternative.clone()
                    },
                    locals,
                    cleanup,
                ));
            }
            "try" => {
                job.frames.push(Frame {
                    block: s.body.clone(),
                    index: 0,
                    locals: locals.clone(),
                    kind: FrameKind::Try {
                        name: s.name.clone(),
                        catch: s.alternative.clone(),
                        finally: s.cleanup.clone(),
                        outer: locals,
                    },
                    cleanup,
                });
            }
            "return" => {
                // Implemented by step, where Return differs from ordinary errors.
                return Err(error("__return", ""));
            }
            "emit" => {
                if cleanup {
                    return Err(invalid("Emit forbidden during cancellation"));
                }
                let value = self.eval(job, s.value.as_ref().unwrap(), &locals)?;
                let env = self.env(job)?;
                if self.outputs.len() >= 64 {
                    return Err(error("limitExceeded", "Event queue limit"));
                }
                self.outputs
                    .push_back((env.boundary, s.name.clone(), value));
            }
            _ => {
                if cleanup {
                    return Err(invalid("Async operation forbidden during cancellation"));
                }
                let value = match &s.value {
                    Some(expr) => self.eval(job, expr, &locals)?,
                    None => json!({}),
                };
                self.flush(turn);
                let (kind, name, target) = if s.kind == "call" && s.name.starts_with("refs.") {
                    let p: Vec<_> = s.name.split('.').collect();
                    if turn.candidate.is_some() {
                        ("command".into(), p[2].into(), Some(p[1].into()))
                    } else {
                        let env = self.env(job)?;
                        if self.attachment.is_none() {
                            return Err(error("missingRef", "Surface detached"));
                        }
                        let target = self
                            .core
                            .stage
                            .refs
                            .get(&format!("{}/{}", env.ref_scope, p[1]))
                            .cloned()
                            .ok_or_else(|| error("missingRef", "Ref unavailable"))?;
                        ("command".into(), p[2].into(), Some(target))
                    }
                } else {
                    (s.kind.clone(), s.name.clone(), None)
                };
                self.yield_effect(
                    job,
                    PendingEffect {
                        kind,
                        name,
                        target,
                        payload: value,
                        into: s.into.clone(),
                        write: None,
                    },
                    turn,
                );
                return Ok(true);
            }
        }
        Ok(false)
    }
}
