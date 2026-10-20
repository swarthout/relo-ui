//! Retained presentation bridge. Taking exclusive ownership releases the mutex
//! before any native measurement, and rejects reentrant access without blocking.
use crate::{CoreError, LayoutProbeMeasurer};
use relo_presentation::{
    layout::{AvailableSpace, IntrinsicMetrics},
    session::PresentationSession,
};
use std::sync::{Arc, Mutex};

fn failure(detail: impl ToString) -> CoreError {
    CoreError::Failure {
        code: "layoutError".into(),
        detail: detail.to_string(),
        location: None,
    }
}
#[uniffi::export]
pub fn resolve_presentation_style(input: String) -> Result<String, CoreError> {
    let value = relo_core::decode_value(&input)?;
    let input = serde_json::from_value(value).map_err(failure)?;
    let style = relo_presentation::resolve::resolve(&input).map_err(failure)?;
    serde_json::to_string(&style).map_err(failure)
}
#[derive(uniffi::Object)]
pub struct RustPresentation {
    inner: Mutex<Option<PresentationSession>>,
}

#[cfg(test)]
mod tests {
    use super::*;
    struct Reentrant {
        owner: Arc<RustPresentation>,
        fail: bool,
    }
    impl LayoutProbeMeasurer for Reentrant {
        fn measure(&self, _: String) -> Result<String, CoreError> {
            assert!(self.owner.require_full_frames().is_err());
            if self.fail {
                Err(failure("Unavailable font"))
            } else {
                Ok(r#"{"width":40,"height":20,"firstBaseline":15}"#.into())
            }
        }
    }
    #[test]
    fn measurement_reentrancy_is_rejected_without_holding_the_mutex_or_losing_the_owner() {
        let owner = RustPresentation::new(1);
        let prepared: serde_json::Value = serde_json::from_str(
            &owner
                .prepare(
                    r#"{"key":"text","kind":"Text","intrinsicRevision":1}"#.into(),
                    false,
                )
                .unwrap(),
        )
        .unwrap();
        owner
            .commit(prepared["token"].as_u64().unwrap() as u32)
            .unwrap();
        assert!(
            owner
                .compute(
                    200.0,
                    None,
                    Box::new(Reentrant {
                        owner: owner.clone(),
                        fail: true
                    })
                )
                .is_err()
        );
        let frames: serde_json::Value = serde_json::from_str(
            &owner
                .compute(
                    200.0,
                    None,
                    Box::new(Reentrant {
                        owner: owner.clone(),
                        fail: false,
                    }),
                )
                .unwrap(),
        )
        .unwrap();
        assert_eq!(frames["frames"][0]["frame"]["height"], 20.0);
        owner.require_full_frames().unwrap();
    }
}
struct Owner<'a> {
    slot: &'a Mutex<Option<PresentationSession>>,
    value: Option<PresentationSession>,
}
impl Drop for Owner<'_> {
    fn drop(&mut self) {
        *self
            .slot
            .lock()
            .unwrap_or_else(|poison| poison.into_inner()) = self.value.take();
    }
}
impl RustPresentation {
    fn compute_pass(
        &self,
        width: f32,
        height: Option<f32>,
        measurer: Box<dyn LayoutProbeMeasurer>,
        targets: bool,
    ) -> Result<String, CoreError> {
        self.with_owner(|owner| {
            let mut measure = |request| {
                let request = serde_json::to_string(&request)
                    .map_err(|error| relo_presentation::PresentationError(error.to_string()))?;
                let response = measurer
                    .measure(request)
                    .map_err(|error| relo_presentation::PresentationError(error.to_string()))?;
                let value = relo_core::decode_value(&response)
                    .map_err(|error| relo_presentation::PresentationError(error.message))?;
                serde_json::from_value::<IntrinsicMetrics>(value)
                    .map_err(|error| relo_presentation::PresentationError(error.to_string()))
            };
            let width = AvailableSpace::Definite(width);
            let height = height.map_or(AvailableSpace::MaxContent, AvailableSpace::Definite);
            let frames = if targets {
                owner.engine.compute_targets(width, height, &mut measure)
            } else {
                owner.engine.compute(width, height, &mut measure)
            }
            .map_err(failure)?;
            serde_json::to_string(&frames).map_err(failure)
        })
    }
    fn with_owner<T>(
        &self,
        run: impl FnOnce(&mut PresentationSession) -> Result<T, CoreError>,
    ) -> Result<T, CoreError> {
        let value = self
            .inner
            .lock()
            .map_err(failure)?
            .take()
            .ok_or_else(|| failure("Reentrant presentation access"))?;
        let mut owner = Owner {
            slot: &self.inner,
            value: Some(value),
        };
        run(owner.value.as_mut().unwrap())
    }
}
#[uniffi::export]
impl RustPresentation {
    #[uniffi::constructor]
    pub fn new(attachment_generation: u32) -> Arc<Self> {
        Arc::new(Self {
            inner: Mutex::new(Some(PresentationSession::new(attachment_generation))),
        })
    }
    pub fn prepare(&self, description: String, replace: bool) -> Result<String, CoreError> {
        self.with_owner(|owner| {
            owner.abort();
            let value = relo_core::decode_engine_value(&description)?;
            owner
                .prepare_token(value, replace)
                .map(|token| serde_json::json!({"token":token}).to_string())
                .map_err(failure)
        })
    }
    pub fn commit(&self, token: u32) -> Result<String, CoreError> {
        self.with_owner(|owner| {
            serde_json::to_string(&owner.commit_layout(token).map_err(failure)?).map_err(failure)
        })
    }
    pub fn abort(&self) -> Result<(), CoreError> {
        self.with_owner(|owner| {
            owner.abort();
            Ok(())
        })
    }
    pub fn invalidate_all_intrinsics(&self) -> Result<(), CoreError> {
        self.with_owner(|owner| owner.engine.invalidate_all_intrinsics().map_err(failure))
    }
    pub fn require_full_frames(&self) -> Result<(), CoreError> {
        self.with_owner(|owner| {
            owner.engine.require_full_frames();
            Ok(())
        })
    }
    pub fn set_layout_overrides(&self, overrides: String) -> Result<(), CoreError> {
        self.with_owner(|owner| {
            let values =
                serde_json::from_value(relo_core::decode_value(&overrides)?).map_err(failure)?;
            owner.engine.set_overrides(values).map_err(failure)
        })
    }
    pub fn compute_targets(
        &self,
        width: f32,
        height: Option<f32>,
        measurer: Box<dyn LayoutProbeMeasurer>,
    ) -> Result<String, CoreError> {
        self.compute_pass(width, height, measurer, true)
    }
    pub fn compute(
        &self,
        width: f32,
        height: Option<f32>,
        measurer: Box<dyn LayoutProbeMeasurer>,
    ) -> Result<String, CoreError> {
        self.compute_pass(width, height, measurer, false)
    }
}
