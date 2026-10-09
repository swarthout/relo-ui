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
    inner: std::sync::Mutex<relo_core::preparation::PreparedSession>,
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
        let inner = relo_core::preparation::PreparedSession::new(
            document,
            registrations,
            object(&host_json)?,
        )?;
        Ok(std::sync::Arc::new(Self {
            inner: std::sync::Mutex::new(inner),
        }))
    }
    pub fn snapshot(&self) -> String {
        self.inner.lock().unwrap().stage.public_value().to_string()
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
    pub fn commit(&self, token: u64) -> Result<(), CoreError> {
        Ok(self.inner.lock().unwrap().commit(token)?)
    }
    pub fn abort(&self) {
        self.inner.lock().unwrap().abort();
    }
}
