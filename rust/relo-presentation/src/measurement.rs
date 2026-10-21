//! One bounded native-metrics store shared by natural and presented layout.
//! Keys contain every measurement constraint. Content/environment revisions are
//! invalidated by the committed journal; no widget or callback is retained.
use crate::{
    Result,
    layout::{AvailableSpace, IntrinsicMetrics, MeasureRequest},
    tree::NodeHandle,
};
use std::collections::{BTreeMap, VecDeque};

const MAX_NODES: usize = 4096;
const PROPOSALS_PER_NODE: usize = 16;

#[derive(Clone, Copy, PartialEq, Eq)]
struct Proposal {
    width: Option<u32>,
    height: Option<u32>,
    available_width: (u8, u32),
    available_height: (u8, u32),
}
impl From<&MeasureRequest> for Proposal {
    fn from(request: &MeasureRequest) -> Self {
        fn space(value: AvailableSpace) -> (u8, u32) {
            match value {
                AvailableSpace::Definite(value) => (0, value.to_bits()),
                AvailableSpace::MinContent => (1, 0),
                AvailableSpace::MaxContent => (2, 0),
            }
        }
        Self {
            width: request.known_width.map(f32::to_bits),
            height: request.known_height.map(f32::to_bits),
            available_width: space(request.available_width),
            available_height: space(request.available_height),
        }
    }
}

#[derive(Default)]
pub(crate) struct Measurements {
    nodes: BTreeMap<NodeHandle, VecDeque<(Proposal, IntrinsicMetrics)>>,
}
impl Measurements {
    pub fn invalidate(&mut self, node: NodeHandle) {
        self.nodes.remove(&node);
    }
    pub fn clear(&mut self) {
        self.nodes.clear();
    }
    pub fn measure(
        &mut self,
        node: NodeHandle,
        request: MeasureRequest,
        callback: &mut dyn FnMut(MeasureRequest) -> Result<IntrinsicMetrics>,
    ) -> Result<IntrinsicMetrics> {
        let proposal = Proposal::from(&request);
        if let Some(metrics) = self.nodes.get(&node).and_then(|entries| {
            entries
                .iter()
                .find(|(key, _)| *key == proposal)
                .map(|(_, value)| *value)
        }) {
            return Ok(metrics);
        }
        let metrics = callback(request)?;
        metrics.validate()?;
        if self.nodes.len() == MAX_NODES && !self.nodes.contains_key(&node) {
            self.nodes.pop_first();
        }
        let entries = self.nodes.entry(node).or_default();
        if entries.len() == PROPOSALS_PER_NODE {
            entries.pop_front();
        }
        entries.push_back((proposal, metrics));
        Ok(metrics)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    fn request(width: f32) -> MeasureRequest {
        MeasureRequest {
            node: "leaf".into(),
            known_width: Some(width),
            known_height: None,
            available_width: AvailableSpace::Definite(width),
            available_height: AvailableSpace::MaxContent,
        }
    }
    fn metrics() -> IntrinsicMetrics {
        IntrinsicMetrics {
            width: 40.0,
            height: 20.0,
            first_baseline: Some(15.0),
        }
    }
    #[test]
    fn proposal_changes_and_explicit_invalidation_require_fresh_native_metrics() {
        let mut store = Measurements::default();
        let node = NodeHandle {
            slot: 1,
            generation: 1,
        };
        let mut calls = 0;
        let mut measure = |_| {
            calls += 1;
            Ok(metrics())
        };
        store.measure(node, request(40.0), &mut measure).unwrap();
        store.measure(node, request(40.0), &mut measure).unwrap();
        let mut changed = request(40.0);
        changed.available_height = AvailableSpace::MinContent;
        store.measure(node, changed, &mut measure).unwrap();
        store.invalidate(node);
        store.measure(node, request(40.0), &mut measure).unwrap();
        assert_eq!(calls, 3);
    }
    #[test]
    fn failed_and_invalid_metrics_are_not_cached_and_storage_is_bounded() {
        let mut store = Measurements::default();
        let node = NodeHandle {
            slot: 1,
            generation: 1,
        };
        assert!(
            store
                .measure(node, request(40.0), &mut |_| Ok(IntrinsicMetrics {
                    width: f32::NAN,
                    ..metrics()
                }))
                .is_err()
        );
        assert!(store.nodes.is_empty());
        for width in 0..32 {
            store
                .measure(node, request(width as f32), &mut |_| Ok(metrics()))
                .unwrap();
        }
        assert_eq!(store.nodes[&node].len(), PROPOSALS_PER_NODE);
        for slot in 0..MAX_NODES + 8 {
            store
                .measure(
                    NodeHandle {
                        slot: slot as u32,
                        generation: 2,
                    },
                    request(40.0),
                    &mut |_| Ok(metrics()),
                )
                .unwrap();
        }
        assert_eq!(store.nodes.len(), MAX_NODES);
        store.clear();
        assert!(store.nodes.is_empty());
    }
}
