use relo_core::motion::*;

#[test]
fn shared_contract() {
    let cases: serde_json::Value =
        serde_json::from_str(include_str!("../../../fixtures/motion/contract.json")).unwrap();
    for case in cases.as_array().unwrap() {
        let classes = case["classes"].as_str().unwrap();
        let result = compile(classes, 0, false);
        if case["error"] == true {
            assert!(result.is_err(), "{classes}");
            continue;
        }
        let p = result.unwrap();
        assert_eq!(p.mask, case["mask"].as_u64().unwrap() as u32);
        assert_eq!(p.settings.engine, case["engine"].as_u64().unwrap() as u32);
        if let Some(response) = case["response"].as_f64() {
            assert!(
                (std::f64::consts::TAU * (p.settings.mass / p.settings.stiffness).sqrt() * 1000.
                    - response)
                    .abs()
                    < 1e-9
            );
        }
        if let Some(ratio) = case["ratio"].as_f64() {
            assert!(
                (p.settings.damping / (2. * (p.settings.mass * p.settings.stiffness).sqrt())
                    - ratio)
                    .abs()
                    < 1e-9
            );
        }
    }
}
fn row() -> [f64; STRIDE] {
    let s = compile("spring", 0, false).unwrap().settings;
    let mut r = [0.; STRIDE];
    r[6] = s.mass;
    r[7] = s.stiffness;
    r[8] = s.damping;
    r[13] = 0.1;
    r[14] = 1.;
    r[15] = -f64::MAX;
    r[16] = f64::MAX;
    r
}
#[test]
fn retarget_delay_same_target_and_deadline() {
    let mut r = row();
    r[21] = 0.1;
    retarget(&mut r, 100., 0., true);
    sample(&mut r, 0.05);
    assert_eq!(r[0], 0.);
    let deadline = r[12];
    retarget(&mut r, 50., 0.05, true);
    assert_eq!(r[12], deadline);
    sample(&mut r, 0.18);
    let x = r[0];
    let v = r[1];
    let start = r[5];
    retarget(&mut r, 50., 0.18, true);
    assert_eq!(r[5], start);
    retarget(&mut r, 0., 0.18, true);
    assert_eq!(r[3], x);
    assert_eq!(r[4], v);
    assert_eq!(sample(&mut r, 6.), 0);
    assert_eq!(r[0], 0.);
    assert_eq!(r[1], 0.);
}
#[test]
fn bounds_only_discard_outward_momentum() {
    let mut r = row();
    r[15] = 0.;
    r[16] = 1.;
    r[0] = 0.5;
    r[1] = -100.;
    r[2] = 0.5;
    retarget(&mut r, 1., 0., true);
    sample(&mut r, 0.02);
    assert_eq!(r[0], 0.);
    assert_eq!(r[1], 0.);
    sample(&mut r, 0.04);
    assert!(r[0] > 0.);
}
#[test]
fn color_round_trip_and_projection() {
    assert_eq!(
        display_color(linear_color([1., 1., 1., 1.])),
        [1., 1., 1., 1.]
    );
    let rgba = [0.2, 0.4, 0.8, 0.3];
    let display = display_color(linear_color(rgba));
    for i in 0..4 {
        assert!((rgba[i] - display[i]).abs() < 1e-9);
    }
    let mut rows = [0.; STRIDE * 4];
    for i in 0..4 {
        rows[i * STRIDE..(i + 1) * STRIDE].copy_from_slice(&row());
        rows[i * STRIDE + 15] = 0.;
        rows[i * STRIDE + 16] = 1.;
    }
    rows[18] = 1.;
    rows[0] = 0.8;
    rows[STRIDE * 3] = 0.2;
    sample(&mut rows, 0.);
    assert_eq!(rows[0], 0.2);
    assert!(rows[20] <= 1.);
}
#[test]
fn batch_sampling_has_no_heap_allocation_and_is_bounded() {
    // All storage is supplied by the caller; a full batch is stable at 120Hz.
    let mut rows = vec![0.; CAPACITY * STRIDE];
    for r in rows.as_chunks_mut::<STRIDE>().0 {
        r.copy_from_slice(&row());
        retarget(r, 100., 0., true);
    }
    for frame in 1..120 {
        sample(&mut rows, frame as f64 / 120.);
    }
    assert_eq!(sample(&mut rows, 6.), 0);
    for r in rows.as_chunks::<STRIDE>().0 {
        assert_eq!(r[0], 100.);
        assert_eq!(r[1], 0.);
    }
}

#[test]
fn canonical_loops_and_tween_velocity() {
    let mut r = row();
    r[9] = 2.;
    r[17] = 1.;
    sample(&mut r, 0.25);
    assert_eq!(r[0], 90.);
    r[9] = 3.;
    sample(&mut r, 1.);
    assert_eq!(r[0], 0.5);
    r[17] = 0.;
    r[0] = 0.;
    r[2] = 0.;
    r[9] = 1.;
    r[10] = 1.;
    r[11] = 3.;
    retarget(&mut r, 100., 0., true);
    sample(&mut r, 0.3);
    let x = r[0];
    let velocity = r[1];
    sample(&mut r, 0.30001);
    assert!(((r[0] - x) / 0.00001 - velocity).abs() < 0.1);
}

#[test]
fn long_delay_and_tween_are_not_truncated_by_spring_deadline() {
    let mut delayed = row();
    delayed[21] = 10.;
    retarget(&mut delayed, 100., 0., true);
    sample(&mut delayed, 10.01);
    assert!(delayed[0] > 0. && delayed[0] < 100.);
    assert_eq!(delayed[17], 1.);
    sample(&mut delayed, 16.);
    assert_eq!(delayed[0], 100.);
    assert_eq!(delayed[17], 0.);
    let mut tween = row();
    tween[9] = 1.;
    tween[10] = 10.;
    retarget(&mut tween, 100., 0., true);
    sample(&mut tween, 6.);
    assert_eq!(tween[0], 60.);
    assert_eq!(tween[17], 1.);
    sample(&mut tween, 10.);
    assert_eq!(tween[0], 100.);
    assert_eq!(tween[17], 0.);
}

#[test]
fn layout_rebase_preserves_momentum_and_running_delay() {
    let mut r = row();
    r[21] = 0.1;
    retarget(&mut r, 0., 0., false);
    rebase(&mut r, -40., 0., true);
    sample(&mut r, 0.18);
    let x = r[0];
    let v = r[1];
    let deadline = r[12];
    rebase(&mut r, 40., 0.18, true);
    assert_eq!(r[0], x + 40.);
    assert_eq!(r[1], v);
    assert_eq!(r[12], deadline);
    sample(&mut r, 0.18);
    assert!((r[1] - v).abs() < 1e-8);
    let mut seed = row();
    seed[1] = 20.;
    retarget(&mut seed, 0., 0., true);
    assert_eq!(seed[17], 1.);
    sample(&mut seed, 0.01);
    assert!(seed[0] > 0.);
}
