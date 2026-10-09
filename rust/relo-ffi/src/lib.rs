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
