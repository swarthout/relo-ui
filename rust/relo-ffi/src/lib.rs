// Keep the motion C ABI in the same Apple archive as the UniFFI engine.
pub use relo_motion::*;
uniffi::setup_scaffolding!();
mod layout_probe;
pub use layout_probe::*;
mod native_layout;
pub use native_layout::*;
mod presentation;
pub use presentation::*;
mod mount;
pub use mount::*;

#[derive(uniffi::Record)]
pub struct Diagnostic {
    pub code: String,
    pub message: String,
    pub location: Option<String>,
}

#[derive(uniffi::Record)]
pub struct ValidationReport {
    pub valid: bool,
    pub scope: String,
    pub complete: bool,
    pub diagnostics: Vec<Diagnostic>,
    pub node_count: u32,
}

impl From<relo_core::ValidationReport> for ValidationReport {
    fn from(report: relo_core::ValidationReport) -> Self {
        Self {
            valid: report.valid,
            scope: report.scope,
            complete: report.complete,
            node_count: report.node_count,
            diagnostics: report
                .diagnostics
                .into_iter()
                .map(|error| Diagnostic {
                    code: error.code,
                    message: error.message,
                    location: error.location,
                })
                .collect(),
        }
    }
}

#[uniffi::export]
pub fn validate_document(document_json: String) -> ValidationReport {
    relo_core::validate_document(&document_json).into()
}

#[uniffi::export]
pub fn validate_source(source: String) -> ValidationReport {
    relo_core::validate_source(&source).into()
}

/// Full portable syntax/preflight; evaluated inputs are checked by session preparation.
#[uniffi::export]
pub fn validate_portable_document(document_json: String) -> String {
    let report = match relo_core::document::validate_portable(&document_json) {
        Ok(requirements) => {
            serde_json::json!({"valid":true,"scope":"portable-preflight","complete":false,
            "requirements":requirements,"diagnostics":[],"deferred":["initial-evaluated-inputs","native-registrations","custom-input-decoding"]})
        }
        Err(error) => {
            serde_json::json!({"valid":false,"scope":"portable-preflight","complete":false,"diagnostics":[error]})
        }
    };
    report.to_string()
}

#[derive(Debug, uniffi::Error)]
pub enum CoreError {
    Failure {
        code: String,
        detail: String,
        location: Option<String>,
    },
}
impl std::fmt::Display for CoreError {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        match self {
            Self::Failure { code, detail, .. } => write!(f, "{code}: {detail}"),
        }
    }
}
impl std::error::Error for CoreError {}
impl From<relo_core::Diagnostic> for CoreError {
    fn from(d: relo_core::Diagnostic) -> Self {
        Self::Failure {
            code: d.code,
            detail: d.message,
            location: d.location,
        }
    }
}
fn object(input: &str) -> Result<serde_json::Map<String, serde_json::Value>, CoreError> {
    relo_core::decode_value(input)?
        .as_object()
        .cloned()
        .ok_or_else(|| CoreError::Failure {
            code: "invalidArguments".into(),
            detail: "Expected record".into(),
            location: None,
        })
}

/// Serialized by the native facade. Locks never cover host decoders or callbacks.
#[derive(uniffi::Object)]
pub struct RustSession {
    inner: std::sync::Mutex<relo_core::runtime::Runtime>,
}
#[uniffi::export]
impl RustSession {
    #[uniffi::constructor]
    pub fn new(
        document_json: String,
        registrations_json: String,
        host_json: String,
    ) -> Result<std::sync::Arc<Self>, CoreError> {
        let document = relo_core::document::CompiledDocument::decode(&document_json)?;
        let registrations = serde_json::from_value(relo_core::decode_value(&registrations_json)?)
            .map_err(|_| CoreError::Failure {
            code: "invalidArguments".into(),
            detail: "Invalid registrations".into(),
            location: None,
        })?;
        let inner = relo_core::runtime::Runtime::new(document, registrations, object(&host_json)?)?;
        Ok(std::sync::Arc::new(Self {
            inner: std::sync::Mutex::new(inner),
        }))
    }
    pub fn snapshot(&self) -> String {
        let session = self.inner.lock().unwrap();
        if session.core.compact_transport {
            session.core.stage.compact_value().to_string()
        } else {
            session.core.stage.public_value().to_string()
        }
    }
    /// Native facades opt in before the initial snapshot. The public/full graph
    /// remains available to existing direct binding consumers by default.
    pub fn enable_compact_transport(&self) {
        self.inner.lock().unwrap().core.compact_transport = true;
    }
    pub fn prepare_update(&self, data_json: String, reset: bool) -> Result<String, CoreError> {
        let data = object(&data_json)?;
        Ok(self
            .inner
            .lock()
            .unwrap()
            .prepare_update(data, reset)?
            .to_string())
    }
    pub fn prepare_replace(&self, document_json: String) -> Result<String, CoreError> {
        let document = relo_core::document::CompiledDocument::decode(&document_json)?;
        Ok(self
            .inner
            .lock()
            .unwrap()
            .prepare_replace(document)?
            .to_string())
    }
    pub fn commit(&self, token: u64) -> Result<String, CoreError> {
        Ok(serde_json::to_string(&self.inner.lock().unwrap().commit(token)?).unwrap())
    }
    pub fn abort(&self) -> String {
        serde_json::to_string(&self.inner.lock().unwrap().abort()).unwrap()
    }
    pub fn dispatch(
        &self,
        id: String,
        event: String,
        payload_json: String,
    ) -> Result<String, CoreError> {
        let payload = relo_core::decode_value(&payload_json)?;
        Ok(
            serde_json::to_string(&self.inner.lock().unwrap().dispatch(id, event, payload)?)
                .unwrap(),
        )
    }
    pub fn complete(&self, id: u64, result_json: String) -> Result<String, CoreError> {
        let value = relo_core::decode_value(&result_json)?;
        let result = if let Some(e) = value.get("error") {
            Err(
                serde_json::from_value(e.clone()).map_err(|_| CoreError::Failure {
                    code: "invalidArguments".into(),
                    detail: "Invalid completion diagnostic".into(),
                    location: None,
                })?,
            )
        } else {
            Ok(value
                .get("result")
                .cloned()
                .unwrap_or(serde_json::json!({})))
        };
        Ok(serde_json::to_string(&self.inner.lock().unwrap().complete(id, result)?).unwrap())
    }
    pub fn timeout(&self, id: u64) -> Result<String, CoreError> {
        Ok(serde_json::to_string(&self.inner.lock().unwrap().timeout(id)?).unwrap())
    }
    pub fn attach(&self, owner: String, enabled: bool) -> Result<(), CoreError> {
        Ok(self.inner.lock().unwrap().attach(owner, enabled)?)
    }
    pub fn detach(&self, owner: String) {
        self.inner.lock().unwrap().detach(&owner);
    }
    pub fn set_enabled(&self, enabled: bool) {
        self.inner.lock().unwrap().set_enabled(enabled);
    }
    pub fn update_host(&self, host_json: String) -> Result<String, CoreError> {
        let host = object(&host_json)?;
        Ok(serde_json::to_string(&self.inner.lock().unwrap().update_host(host)?).unwrap())
    }
    pub fn shutdown(&self) -> String {
        serde_json::to_string(&self.inner.lock().unwrap().close()).unwrap()
    }
}

#[uniffi::export]
pub fn verify_document(request_json: String) -> String {
    relo_core::server::verify(&request_json).to_string()
}
#[uniffi::export]
pub fn validate_portable_evaluated(document_json: String) -> String {
    relo_core::server::validate(&document_json, false).to_string()
}
#[uniffi::export]
pub fn evaluate_expression(source: String, values_json: String) -> Result<String, CoreError> {
    let values = object(&values_json)?;
    Ok(relo_core::language::expression(&source)?
        .eval(
            &|name| {
                values
                    .get(name)
                    .cloned()
                    .ok_or_else(|| relo_core::Diagnostic {
                        code: "expressionError".into(),
                        message: "Unbound identifier".into(),
                        location: None,
                    })
            },
            &mut Default::default(),
        )?
        .to_string())
}

#[uniffi::export]
pub fn compile_document_json(document_json: String) -> Result<String, CoreError> {
    let document = relo_core::document::CompiledDocument::decode(&document_json)?;
    Ok(serde_json::json!({"source":document.source,"data":document.data,"format":1}).to_string())
}
#[uniffi::export]
pub fn decode_json_value(value_json: String) -> Result<String, CoreError> {
    Ok(relo_core::decode_value(&value_json)?.to_string())
}

fn layout_request(input: &str) -> Result<relo_core::layout::Request, CoreError> {
    if input.len() > relo_core::MAX_INPUT_BYTES {
        return Err(CoreError::Failure {
            code: "limitExceeded".into(),
            detail: "Layout input limit".into(),
            location: None,
        });
    }
    serde_json::from_value(relo_core::decode_value(input)?).map_err(|_| CoreError::Failure {
        code: "invalidArguments".into(),
        detail: "Invalid layout request".into(),
        location: None,
    })
}
#[uniffi::export]
pub fn flex_measure_sizes(request_json: String) -> Result<Vec<f64>, CoreError> {
    Ok(relo_core::layout::measure_sizes(&layout_request(
        &request_json,
    )?)?)
}
#[uniffi::export]
pub fn flex_finish(request_json: String, cross_sizes: Vec<f64>) -> Result<String, CoreError> {
    Ok(serde_json::to_string(&relo_core::layout::finish(
        &layout_request(&request_json)?,
        &cross_sizes,
    )?)
    .unwrap())
}
#[uniffi::export]
pub fn parse_icon_geometry(paths: Vec<String>) -> Result<String, CoreError> {
    Ok(serde_json::to_string(&relo_core::icon::parse(&paths)?).unwrap())
}
#[uniffi::export]
pub fn merge_theme(theme_json: String, tokens_json: String) -> Result<String, CoreError> {
    let theme = serde_json::from_value::<relo_core::primitives::Theme>(relo_core::decode_value(
        &theme_json,
    )?)
    .map_err(|_| CoreError::Failure {
        code: "invalidArguments".into(),
        detail: "Invalid theme".into(),
        location: None,
    })?;
    Ok(serde_json::to_string(&theme.merging(&object(&tokens_json)?)?).unwrap())
}
#[uniffi::export]
pub fn parse_layout_style(classes: String) -> Result<String, CoreError> {
    if classes.len() > relo_core::MAX_INPUT_BYTES {
        return Err(CoreError::Failure {
            code: "limitExceeded".into(),
            detail: "Layout class limit".into(),
            location: None,
        });
    }
    Ok(relo_core::layout_style::parse(&classes).to_string())
}
#[uniffi::export]
pub fn accepts_layout_token(token: String) -> bool {
    relo_core::layout_style::accepts(&token)
}
#[uniffi::export]
pub fn expand_theme(
    theme_json: String,
    classes: String,
    control: bool,
) -> Result<String, CoreError> {
    let theme = serde_json::from_value::<relo_core::primitives::Theme>(relo_core::decode_value(
        &theme_json,
    )?)
    .map_err(|_| CoreError::Failure {
        code: "invalidArguments".into(),
        detail: "Invalid theme".into(),
        location: None,
    })?;
    Ok(theme.expand(&classes, control)?)
}

#[derive(Clone, uniffi::Enum)]
pub enum SharedFlexAlign {
    Start,
    Center,
    End,
    Stretch,
}
impl SharedFlexAlign {
    fn text(&self) -> &'static str {
        match self {
            Self::Start => "start",
            Self::Center => "center",
            Self::End => "end",
            Self::Stretch => "stretch",
        }
    }
}
#[derive(Clone, uniffi::Enum)]
pub enum SharedFlexJustify {
    Start,
    Center,
    End,
    Between,
    Around,
    Evenly,
}
impl SharedFlexJustify {
    fn text(&self) -> &'static str {
        match self {
            Self::Start => "start",
            Self::Center => "center",
            Self::End => "end",
            Self::Between => "between",
            Self::Around => "around",
            Self::Evenly => "evenly",
        }
    }
}
#[derive(uniffi::Record)]
pub struct SharedFlexItem {
    pub basis: f64,
    pub grow: f64,
    pub shrink: f64,
    pub min_main: f64,
    pub max_main: Option<f64>,
    pub align: Option<SharedFlexAlign>,
}
#[derive(uniffi::Record)]
pub struct SharedFlexConfig {
    pub main_limit: Option<f64>,
    pub exact_main: bool,
    pub cross_limit: Option<f64>,
    pub exact_cross: bool,
    pub wrap: bool,
    pub main_gap: f64,
    pub cross_gap: f64,
    pub align: SharedFlexAlign,
    pub justify: SharedFlexJustify,
    pub content: SharedFlexJustify,
    pub stretch_lines: bool,
    pub reverse_main: bool,
    pub reverse_cross: bool,
}
#[derive(uniffi::Record)]
pub struct SharedFlexBox {
    pub main: f64,
    pub cross: f64,
    pub main_size: f64,
    pub cross_size: f64,
}
#[derive(uniffi::Record)]
pub struct SharedFlexGeometry {
    pub main_size: f64,
    pub cross_size: f64,
    pub boxes: Vec<SharedFlexBox>,
}
#[derive(uniffi::Record)]
pub struct SharedFlexMeasurements {
    pub main_sizes: Vec<f64>,
    pub continuation: std::sync::Arc<SharedFlexPlan>,
}
#[derive(uniffi::Object)]
pub struct SharedFlexPlan {
    plan: relo_core::layout::PreparedLayout,
}
#[uniffi::export]
impl SharedFlexPlan {
    pub fn finish(&self, cross_sizes: Vec<f64>) -> Result<SharedFlexGeometry, CoreError> {
        let result = self.plan.finish(&cross_sizes)?;
        Ok(SharedFlexGeometry {
            main_size: result.main_size,
            cross_size: result.cross_size,
            boxes: result
                .boxes
                .into_iter()
                .map(|b| SharedFlexBox {
                    main: b.main,
                    cross: b.cross,
                    main_size: b.main_size,
                    cross_size: b.cross_size,
                })
                .collect(),
        })
    }
}
#[uniffi::export]
pub fn prepare_flex_layout(
    items: Vec<SharedFlexItem>,
    config: SharedFlexConfig,
) -> Result<SharedFlexMeasurements, CoreError> {
    let request = relo_core::layout::Request {
        items: items
            .into_iter()
            .map(|i| relo_core::layout::Item {
                basis: i.basis,
                grow: i.grow,
                shrink: i.shrink,
                min_main: i.min_main,
                max_main: i.max_main,
                align: i.align.map(|a| a.text().into()),
            })
            .collect(),
        config: relo_core::layout::Config {
            main_limit: config.main_limit,
            exact_main: config.exact_main,
            cross_limit: config.cross_limit,
            exact_cross: config.exact_cross,
            wrap: config.wrap,
            main_gap: config.main_gap,
            cross_gap: config.cross_gap,
            align: config.align.text().into(),
            justify: config.justify.text().into(),
            content: config.content.text().into(),
            stretch_lines: config.stretch_lines,
            reverse_main: config.reverse_main,
            reverse_cross: config.reverse_cross,
        },
    };
    let plan = relo_core::layout::PreparedLayout::new(request)?;
    let main_sizes = plan.main_sizes().to_vec();
    Ok(SharedFlexMeasurements {
        main_sizes,
        continuation: std::sync::Arc::new(SharedFlexPlan { plan }),
    })
}

/// Flat preorder values avoid a native JSON parser and preserve exact object keys.
#[derive(uniffi::Enum)]
pub enum NativeJsonNode {
    Null,
    Boolean { value: bool },
    Number { value: f64 },
    String { value: String },
    Array { length: u64 },
    Object { keys: Vec<String> },
}
#[uniffi::export]
pub fn decode_json_nodes(value_json: String) -> Result<Vec<NativeJsonNode>, CoreError> {
    json_nodes(relo_core::decode_value(&value_json)?)
}
/// SDK-owned graph and layout replies, never host-authored data decoding.
#[uniffi::export]
pub fn decode_engine_json_nodes(value_json: String) -> Result<Vec<NativeJsonNode>, CoreError> {
    json_nodes(relo_core::decode_engine_value(&value_json)?)
}
fn json_nodes(value: serde_json::Value) -> Result<Vec<NativeJsonNode>, CoreError> {
    fn append(value: serde_json::Value, out: &mut Vec<NativeJsonNode>) {
        use serde_json::Value;
        match value {
            Value::Null => out.push(NativeJsonNode::Null),
            Value::Bool(value) => out.push(NativeJsonNode::Boolean { value }),
            Value::Number(value) => out.push(NativeJsonNode::Number {
                value: value.as_f64().unwrap(),
            }),
            Value::String(value) => out.push(NativeJsonNode::String { value }),
            Value::Array(values) => {
                out.push(NativeJsonNode::Array {
                    length: values.len() as u64,
                });
                for value in values {
                    append(value, out);
                }
            }
            Value::Object(values) => {
                out.push(NativeJsonNode::Object {
                    keys: values.keys().cloned().collect(),
                });
                for (_, value) in values {
                    append(value, out);
                }
            }
        }
    }
    let mut nodes = vec![];
    append(value, &mut nodes);
    Ok(nodes)
}
#[uniffi::export]
pub fn valid_registration_name(name: String, kind: String) -> bool {
    relo_core::document::valid_registration_name(&name, &kind)
}

#[cfg(test)]
mod native_value_tests {
    use super::*;
    #[test]
    fn compact_native_transport_is_opt_in_and_keeps_checkpoints_compact() {
        let session = RustSession::new(
            r#"{"source":"<Column><Text bind-text='data.title'/></Column>","data":{"title":"Before"}}"#.into(),
            "{}".into(), "{}".into(),
        ).unwrap();
        let full: serde_json::Value = serde_json::from_str(&session.snapshot()).unwrap();
        assert!(full["graph"]["theme"].is_object());
        session.enable_compact_transport();
        let compact: serde_json::Value = serde_json::from_str(&session.snapshot()).unwrap();
        assert_eq!(compact["themes"][0], full["graph"]["theme"]);
        let candidate: serde_json::Value = serde_json::from_str(
            &session
                .prepare_update(r#"{"title":"After"}"#.into(), false)
                .unwrap(),
        )
        .unwrap();
        assert!(candidate["graph"]["theme"].is_number());
        session
            .commit(candidate["token"].as_u64().unwrap())
            .unwrap();
        assert!(session.snapshot().contains("After"));
    }
    #[test]
    fn typed_json_preserves_scalar_distinct_keys_and_rejects_duplicates() {
        let nodes = decode_json_nodes(r#"{"é":1,"e\u0301":2}"#.into()).unwrap();
        match &nodes[0] {
            NativeJsonNode::Object { keys } => {
                assert_eq!(keys.len(), 2);
                assert_ne!(keys[0].as_bytes(), keys[1].as_bytes());
            }
            _ => panic!("Expected object"),
        }
        assert!(decode_json_nodes(r#"{"x":1,"\u0078":2}"#.into()).is_err());
        assert!(decode_json_nodes("1e400".into()).is_err());
        assert!(valid_registration_name("test.save".into(), "action".into()));
        assert!(!valid_registration_name(
            "host.save".into(),
            "action".into()
        ));
        assert!(!valid_registration_name("Theme".into(), "component".into()));
    }
}
