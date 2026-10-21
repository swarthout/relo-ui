//! Internal comparison endpoint. The live SDK renderers are not switched by this
//! probe. It owns its tree locally and never calls a host while holding a lock.
use crate::CoreError;
use relo_presentation::layout::{
    AvailableSpace, IntrinsicMetrics, LayoutNode, LayoutTree, MeasureRequest,
};

#[derive(Clone, uniffi::Enum)]
pub enum LayoutSpace {
    Definite { value: f32 },
    MinContent,
    MaxContent,
}
impl From<AvailableSpace> for LayoutSpace {
    fn from(value: AvailableSpace) -> Self {
        match value {
            AvailableSpace::Definite(value) => Self::Definite { value },
            AvailableSpace::MinContent => Self::MinContent,
            AvailableSpace::MaxContent => Self::MaxContent,
        }
    }
}
#[derive(uniffi::Record)]
pub struct LayoutMeasureRequest {
    pub node: String,
    pub known_width: Option<f32>,
    pub known_height: Option<f32>,
    pub available_width: LayoutSpace,
    pub available_height: LayoutSpace,
}
impl From<MeasureRequest> for LayoutMeasureRequest {
    fn from(value: MeasureRequest) -> Self {
        Self {
            node: value.node,
            known_width: value.known_width,
            known_height: value.known_height,
            available_width: value.available_width.into(),
            available_height: value.available_height.into(),
        }
    }
}
#[derive(uniffi::Record)]
pub struct LayoutMetrics {
    pub width: f32,
    pub height: f32,
    pub first_baseline: Option<f32>,
}
impl From<LayoutMetrics> for IntrinsicMetrics {
    fn from(value: LayoutMetrics) -> Self {
        Self {
            width: value.width,
            height: value.height,
            first_baseline: value.first_baseline,
        }
    }
}

#[uniffi::export(callback_interface)]
pub trait LayoutMeasurer: Send + Sync {
    /// Numeric proposals cross directly; Rust retains neither callback nor view.
    fn measure(&self, request: LayoutMeasureRequest) -> Result<LayoutMetrics, CoreError>;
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
    measurer: Box<dyn LayoutMeasurer>,
) -> Result<String, CoreError> {
    let node: LayoutNode =
        serde_json::from_value(relo_core::decode_value(&description)?).map_err(failure)?;
    let mut tree = LayoutTree::new(&node).map_err(failure)?;
    let snapshot = tree
        .compute(
            AvailableSpace::Definite(width),
            height.map_or(AvailableSpace::MaxContent, AvailableSpace::Definite),
            &mut |request| {
                let result = measurer
                    .measure(request.into())
                    .map_err(|error| relo_presentation::PresentationError(error.to_string()))?;
                Ok(result.into())
            },
        )
        .map_err(failure)?;
    serde_json::to_string(&snapshot).map_err(failure)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn numeric_bridge_preserves_every_proposal_constraint() {
        for space in [
            AvailableSpace::Definite(123.25),
            AvailableSpace::MinContent,
            AvailableSpace::MaxContent,
        ] {
            let request = LayoutMeasureRequest::from(MeasureRequest {
                node: "12:3".into(),
                known_width: None,
                known_height: Some(17.5),
                available_width: space,
                available_height: AvailableSpace::MaxContent,
            });
            assert_eq!(request.node, "12:3");
            assert_eq!(request.known_width, None);
            assert_eq!(request.known_height, Some(17.5));
            assert!(matches!(request.available_height, LayoutSpace::MaxContent));
            match (space, request.available_width) {
                (AvailableSpace::Definite(a), LayoutSpace::Definite { value: b }) => {
                    assert_eq!(a.to_bits(), b.to_bits())
                }
                (AvailableSpace::MinContent, LayoutSpace::MinContent)
                | (AvailableSpace::MaxContent, LayoutSpace::MaxContent) => {}
                _ => panic!("Changed available-space mode"),
            }
        }
    }
}
