use relo_presentation::viewport::HeightIndex;

#[test]
fn indexed_windows_and_offsets_match_an_independent_linear_oracle() {
    let mut index = HeightIndex::default();
    let keys: Vec<_> = (0..10_000).map(|i| format!("row-{i}")).collect();
    index.reset(keys.clone(), 64.0, false).unwrap();
    let heights: Vec<_> = (0..keys.len()).map(|i| ((i * 17) % 91) as f64).collect();
    for (key, height) in keys.iter().zip(&heights) {
        index.set_height(key, *height).unwrap();
    }
    for offset in (0..450_000).step_by(7919) {
        let offset = offset as f64;
        let mut sum = 0.0;
        let mut visible = Vec::new();
        for (row, height) in heights.iter().enumerate() {
            if sum + height > (offset - 300.0).max(0.0) && sum < offset + 600.0 {
                visible.push(row);
            }
            sum += height;
        }
        let window = index.window(offset, 300.0, 300.0, 128).unwrap();
        assert_eq!(window.total, sum);
        assert_eq!(window.start, visible.first().copied().unwrap_or(keys.len()));
        assert_eq!(window.end, visible.last().map_or(keys.len(), |i| i + 1));
        assert_eq!(window.offset, heights[..window.start].iter().sum::<f64>());
    }
}
#[test]
fn reorders_preserve_keyed_sizes_and_invalid_updates_are_atomic() {
    let mut index = HeightIndex::default();
    index
        .reset(vec!["a".into(), "b".into()], 64.0, false)
        .unwrap();
    index.set_height("a", 100.0).unwrap();
    assert_eq!(index.anchor(110.0), Some(("b", -10.0)));
    assert!(
        index
            .reset(vec!["x".into(), "x".into()], 64.0, false)
            .is_err()
    );
    assert_eq!(index.total(), 164.0);
    assert!(index.set_height("a", f64::NAN).is_err());
    index
        .reset(vec!["new".into(), "b".into(), "a".into()], 64.0, false)
        .unwrap();
    assert_eq!(index.offset("a"), Some(128.0));
    assert_eq!(index.total(), 228.0);
    index.reset(vec!["a".into()], 32.0, true).unwrap();
    assert_eq!(index.total(), 32.0);
    assert!(index.set_height("b", 1.0).is_err());
    index.set_height("a", 0.0).unwrap();
    let empty = index.window(0.0, 100.0, 0.0, 128).unwrap();
    assert_eq!((empty.start, empty.end), (1, 1));
}

#[test]
fn exact_boundaries_skip_zero_height_rows_outside_the_viewport() {
    let mut index = HeightIndex::default();
    index
        .reset(vec!["a".into(), "zero".into(), "b".into()], 10.0, false)
        .unwrap();
    index.set_height("zero", 0.0).unwrap();
    let first = index.window(0.0, 10.0, 0.0, 128).unwrap();
    assert_eq!((first.start, first.end), (0, 1));
    let second = index.window(10.0, 10.0, 0.0, 128).unwrap();
    assert_eq!((second.start, second.end), (2, 3));
}
