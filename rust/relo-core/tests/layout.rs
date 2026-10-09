use relo_core::layout::{Request, finish, measure_sizes};
use serde_json::{Value, json};
#[test]
fn authored_geometry_corpus() {
    let cases: Vec<Value> =
        serde_json::from_str(include_str!("../../../fixtures/layout-parity.json")).unwrap();
    for case in cases {
        let request: Request = serde_json::from_value(case["request"].clone()).unwrap();
        let cross: Vec<f64> = serde_json::from_value(case["crosses"].clone()).unwrap();
        let expected: relo_core::layout::Geometry =
            serde_json::from_value(case["expected"].clone()).unwrap();
        let sizes = measure_sizes(&request).unwrap();
        assert_eq!(
            sizes,
            expected
                .boxes
                .iter()
                .map(|b| b.main_size)
                .collect::<Vec<_>>(),
            "{}",
            case["name"]
        );
        assert_eq!(
            finish(&request, &cross).unwrap(),
            expected,
            "{}",
            case["name"]
        );
    }
}
#[test]
fn rejects_invalid_measurement_and_arithmetic() {
    let cases: Vec<Value> =
        serde_json::from_str(include_str!("../../../fixtures/layout-parity.json")).unwrap();
    let mut request: Request = serde_json::from_value(cases[0]["request"].clone()).unwrap();
    assert!(finish(&request, &[f64::NAN, 1.0]).is_err());
    assert!(finish(&request, &[1.0]).is_err());
    request.items[0].max_main = Some(-1.0);
    assert!(measure_sizes(&request).is_err());
    request.items[0].max_main = None;
    request.items[0].basis = f64::MAX;
    request.items[1].basis = f64::MAX;
    assert!(measure_sizes(&request).is_err());
}
#[test]
fn style_policy_uses_validation_grammar() {
    use relo_core::layout_style::{accepts, parse};
    assert_eq!(
        parse("w-1/3 gap-2.5 flex-row-reverse self-center aspect-video")["width"],
        json!({"fraction":1.0/3.0})
    );
    assert_eq!(
        parse("grow shrink-0 flex-none flex-1")["basis"],
        json!({"fixed":0.0})
    );
    assert!(accepts("w-999.5"));
    assert!(!accepts("w-01"));
    assert!(!accepts("gap-z-2"));
    assert_eq!(parse("w-01")["width"], Value::Null);
}
