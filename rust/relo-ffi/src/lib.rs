uniffi::setup_scaffolding!();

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
        self.inner
            .lock()
            .unwrap()
            .core
            .stage
            .public_value()
            .to_string()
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
