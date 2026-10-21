//! Keyed row geometry for adapters that do not have a native collection layout.
//! Structure updates are linear; height edits, offsets and viewport lookup are
//! logarithmic. Logical document validation remains eager and independent.
use crate::{PresentationError, Result};
use serde::Serialize;
use std::collections::BTreeMap;

#[derive(Default)]
pub struct HeightIndex {
    keys: Vec<String>,
    positions: BTreeMap<String, usize>,
    heights: Vec<f64>,
    sums: Vec<f64>,
}
#[derive(Debug, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Window {
    pub start: usize,
    pub end: usize,
    pub offset: f64,
    pub total: f64,
}
fn valid_height(height: f64) -> Result<()> {
    if !height.is_finite() || !(0.0..=1e9).contains(&height) {
        return Err(PresentationError("Invalid row height".into()));
    }
    Ok(())
}
impl HeightIndex {
    /// Validate first, then replace the index. Reorders retain measured keyed
    /// heights; a width/font revision can explicitly discard those estimates.
    pub fn reset(&mut self, keys: Vec<String>, estimate: f64, clear: bool) -> Result<()> {
        valid_height(estimate)?;
        if keys.len() > 10_000 || keys.iter().map(String::len).sum::<usize>() > 4 * 1024 * 1024 {
            return Err(PresentationError("Row index limit".into()));
        }
        let mut positions = BTreeMap::new();
        let mut heights = Vec::with_capacity(keys.len());
        for (index, key) in keys.iter().enumerate() {
            if key.is_empty() || positions.insert(key.clone(), index).is_some() {
                return Err(PresentationError("Duplicate or empty row key".into()));
            }
            heights.push(if clear {
                estimate
            } else {
                self.positions
                    .get(key)
                    .map_or(estimate, |index| self.heights[*index])
            });
        }
        let mut sums = vec![0.0; keys.len() + 1];
        for (index, height) in heights.iter().enumerate() {
            let at = index + 1;
            sums[at] += height;
            let parent = at + at.isolate_lowest_one();
            if parent < sums.len() {
                sums[parent] += sums[at];
            }
        }
        *self = Self {
            keys,
            positions,
            heights,
            sums,
        };
        Ok(())
    }
    pub fn set_height(&mut self, key: &str, height: f64) -> Result<bool> {
        valid_height(height)?;
        let index = *self
            .positions
            .get(key)
            .ok_or_else(|| PresentationError("Retired row key".into()))?;
        let delta = height - self.heights[index];
        if delta == 0.0 {
            return Ok(false);
        }
        self.heights[index] = height;
        let mut at = index + 1;
        while at < self.sums.len() {
            self.sums[at] += delta;
            at += at.isolate_lowest_one();
        }
        Ok(true)
    }
    fn prefix(&self, end: usize) -> f64 {
        let mut at = end;
        let mut value = 0.0;
        while at > 0 {
            value += self.sums[at];
            at &= at - 1;
        }
        value.max(0.0)
    }
    pub fn offset(&self, key: &str) -> Option<f64> {
        self.positions.get(key).map(|index| self.prefix(*index))
    }
    pub fn total(&self) -> f64 {
        self.prefix(self.keys.len())
    }
    /// Number of rows whose end is at/before an offset. Zero-height rows are
    /// skipped consistently, including at offset zero and exact boundaries.
    fn ending_before(&self, offset: f64, inclusive: bool) -> usize {
        let mut at = 0;
        let mut sum = 0.0;
        let mut step = self.keys.len().checked_next_power_of_two().unwrap_or(1);
        while step > 0 {
            let next = at + step;
            if next < self.sums.len()
                && (sum + self.sums[next] < offset || inclusive && sum + self.sums[next] == offset)
            {
                sum += self.sums[next];
                at = next;
            }
            step >>= 1;
        }
        at
    }
    pub fn anchor(&self, offset: f64) -> Option<(&str, f64)> {
        if !offset.is_finite() {
            return None;
        }
        let at = self
            .ending_before(offset.max(0.0), true)
            .min(self.keys.len().checked_sub(1)?);
        Some((&self.keys[at], self.prefix(at) - offset))
    }
    pub fn window(
        &self,
        offset: f64,
        viewport: f64,
        overscan: f64,
        limit: usize,
    ) -> Result<Window> {
        if ![offset, viewport, overscan]
            .iter()
            .all(|v| v.is_finite() && *v >= 0.0)
            || limit == 0
            || limit > 128
        {
            return Err(PresentationError("Invalid viewport request".into()));
        }
        let start = self.ending_before((offset - overscan).max(0.0), true);
        let bottom = offset + viewport + overscan;
        let at = self.ending_before(bottom, false);
        let end = (at + usize::from(at < self.keys.len() && self.prefix(at) < bottom))
            .max(start)
            .min(start.saturating_add(limit))
            .min(self.keys.len());
        Ok(Window {
            start,
            end,
            offset: self.prefix(start),
            total: self.total(),
        })
    }
}
