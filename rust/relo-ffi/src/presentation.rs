//! Retained presentation bridge. Taking exclusive ownership releases the mutex
//! before any native measurement, and rejects reentrant access without blocking.
use crate::{CoreError, LayoutMeasurer};
use relo_presentation::{layout::AvailableSpace, session::PresentationSession};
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
    impl LayoutMeasurer for Reentrant {
        fn measure(
            &self,
            _: crate::LayoutMeasureRequest,
        ) -> Result<crate::LayoutMetrics, CoreError> {
            assert!(self.owner.require_full_frames().is_err());
            if self.fail {
                Err(failure("Unavailable font"))
            } else {
                Ok(crate::LayoutMetrics {
                    width: 40.0,
                    height: 20.0,
                    first_baseline: Some(15.0),
                })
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
        let handle = || crate::NativeLayoutHandle {
            slot: frames["frames"][0]["node"]["slot"].as_u64().unwrap() as u32,
            generation: frames["frames"][0]["node"]["generation"].as_u64().unwrap() as u32,
        };
        for fail in [false, true] {
            let sizes = owner
                .compute_target_sizes(
                    200.0,
                    None,
                    vec![handle()],
                    Box::new(Reentrant {
                        owner: owner.clone(),
                        fail,
                    }),
                )
                .unwrap();
            assert_eq!(sizes.len(), 1);
            assert_eq!(sizes[0].height, 20.0);
        }
        // A settled natural layout still returns explicitly requested sizes;
        // the second callback above would fail if the warm cache were ignored.
        assert!(
            owner
                .compute_target_sizes(
                    200.0,
                    None,
                    vec![crate::NativeLayoutHandle {
                        slot: u32::MAX,
                        generation: 1
                    }],
                    Box::new(Reentrant {
                        owner: owner.clone(),
                        fail: true
                    })
                )
                .is_err()
        );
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
        measurer: Box<dyn LayoutMeasurer>,
        targets: bool,
    ) -> Result<String, CoreError> {
        self.with_owner(|owner| {
            let mut measure = |request: relo_presentation::layout::MeasureRequest| {
                let response = measurer
                    .measure(request.into())
                    .map_err(|error| relo_presentation::PresentationError(error.to_string()))?;
                Ok(response.into())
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
    pub fn prepare_native(
        &self,
        description: crate::NativeLayoutInput,
        replace: bool,
    ) -> Result<u32, CoreError> {
        self.with_owner(|owner| {
            owner.abort();
            let input = description.into_input()?;
            owner.prepare_input(Some(input), replace).map_err(failure)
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
        measurer: Box<dyn LayoutMeasurer>,
    ) -> Result<String, CoreError> {
        self.compute_pass(width, height, measurer, true)
    }
    /// Native motion needs sizes only for geometry-animated widgets, not a JSON
    /// frame delta for every changed descendant. Cached targets remain queryable
    /// when a widget enables an animation after its layout has already settled.
    pub fn compute_target_sizes(
        &self,
        width: f32,
        height: Option<f32>,
        nodes: Vec<crate::NativeLayoutHandle>,
        measurer: Box<dyn LayoutMeasurer>,
    ) -> Result<Vec<crate::NativeLayoutTarget>, CoreError> {
        self.with_owner(|owner| {
            if nodes.len() > 10_000 {
                return Err(failure("Target query limit"));
            }
            let handles: Vec<_> = nodes
                .into_iter()
                .map(|node| relo_presentation::tree::NodeHandle {
                    slot: node.slot,
                    generation: node.generation,
                })
                .collect();
            if handles
                .iter()
                .any(|node| owner.engine.tree().description(*node).is_none())
            {
                return Err(failure("Retired target-size node"));
            }
            let mut measure = |request: relo_presentation::layout::MeasureRequest| {
                measurer
                    .measure(request.into())
                    .map(Into::into)
                    .map_err(|error| relo_presentation::PresentationError(error.to_string()))
            };
            owner
                .engine
                .compute_targets(
                    AvailableSpace::Definite(width),
                    height.map_or(AvailableSpace::MaxContent, AvailableSpace::Definite),
                    &mut measure,
                )
                .map_err(failure)?;
            handles
                .into_iter()
                .map(|node| {
                    let (width, height) = owner
                        .engine
                        .target_size(node)
                        .ok_or_else(|| failure("Unavailable natural target"))?;
                    Ok(crate::NativeLayoutTarget {
                        node: crate::NativeLayoutHandle {
                            slot: node.slot,
                            generation: node.generation,
                        },
                        width,
                        height,
                    })
                })
                .collect()
        })
    }
    pub fn compute(
        &self,
        width: f32,
        height: Option<f32>,
        measurer: Box<dyn LayoutMeasurer>,
    ) -> Result<String, CoreError> {
        self.compute_pass(width, height, measurer, false)
    }
}
