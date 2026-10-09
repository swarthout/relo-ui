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
