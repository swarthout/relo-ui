//! Internal comparison endpoint. The live SDK renderers are not switched by this
//! probe. It owns its tree locally and never calls a host while holding a lock.
use crate::CoreError;
use relo_presentation::layout::{AvailableSpace, IntrinsicMetrics, LayoutNode, LayoutTree};

#[uniffi::export(callback_interface)]
pub trait LayoutProbeMeasurer: Send + Sync {
    /// JSON is limited to the small, typed MeasureRequest/IntrinsicMetrics
    /// records. Application payloads do not travel through this endpoint.
    fn measure(&self, request: String) -> Result<String, CoreError>;
}
fn failure(detail: impl ToString) -> CoreError {
    CoreError::Failure {
        code: "layoutError".into(),
        detail: detail.to_string(),
        location: None,
    }
}
#[uniffi::export]
pub fn probe_layout(
    description: String,
    width: f32,
    height: Option<f32>,
    measurer: Box<dyn LayoutProbeMeasurer>,
) -> Result<String, CoreError> {
    let node: LayoutNode =
        serde_json::from_value(relo_core::decode_value(&description)?).map_err(failure)?;
    let mut tree = LayoutTree::new(&node).map_err(failure)?;
    let snapshot = tree
        .compute(
            AvailableSpace::Definite(width),
            height.map_or(AvailableSpace::MaxContent, AvailableSpace::Definite),
            &mut |request| {
                let request = serde_json::to_string(&request)
                    .map_err(|error| relo_presentation::PresentationError(error.to_string()))?;
                let result = measurer
                    .measure(request)
                    .map_err(|error| relo_presentation::PresentationError(error.to_string()))?;
                let value = relo_core::decode_value(&result)
                    .map_err(|error| relo_presentation::PresentationError(error.message))?;
                serde_json::from_value::<IntrinsicMetrics>(value)
                    .map_err(|error| relo_presentation::PresentationError(error.to_string()))
            },
        )
        .map_err(failure)?;
    serde_json::to_string(&snapshot).map_err(failure)
}
