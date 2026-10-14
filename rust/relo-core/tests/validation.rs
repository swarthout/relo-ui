use relo_core::{validate_document, validate_source};
use serde_json::{Value, json};
use std::{fs, path::Path};

#[test]
fn shared_contract_corpus() {
    let cases: Vec<Value> =
        serde_json::from_str(include_str!("../../../fixtures/rust-core/validation.json")).unwrap();
    for case in cases {
        let input = case["input"].as_str().unwrap();
        let report = if case["kind"] == "xml" {
            validate_source(input)
        } else {
            validate_document(input)
        };
        assert_eq!(
            report.valid,
            case["valid"].as_bool().unwrap(),
            "{}: {:?}",
            case["name"],
            report
        );
        assert!(!report.complete);
        assert_eq!(report.scope, "envelope-xml-structure");
        if !report.valid {
            assert_eq!(report.diagnostics[0].code, "invalidArguments");
        }
    }
}

#[test]
fn bounded_source_json_depth_and_node_count() {
    for source in [
        " ".repeat(1_048_577),
        format!("{}<Text/>{}", "<Row>".repeat(64), "</Row>".repeat(64)),
        format!("<Column>{}</Column>", "<Text/>".repeat(10_000)),
    ] {
        let report = validate_source(&source);
        assert!(!report.valid);
        assert_eq!(report.diagnostics[0].code, "limitExceeded");
    }
    assert!(
        validate_source(&format!(
            "{}<Text/>{}",
            "<Row>".repeat(63),
            "</Row>".repeat(63)
        ))
        .valid
    );
    let report = validate_document(&" ".repeat(relo_core::MAX_INPUT_BYTES + 1));
    assert_eq!(report.diagnostics[0].code, "limitExceeded");
    let nested = format!(
        "{{\"source\":\"<Text/>\",\"data\":{{\"x\":{}0{}}}}}",
        "[".repeat(65),
        "]".repeat(65)
    );
    assert_eq!(
        validate_document(&nested).diagnostics[0].code,
        "limitExceeded"
    );
}

#[test]
fn existing_cross_platform_documents_pass_structural_checks() {
    let root = Path::new(env!("CARGO_MANIFEST_DIR")).join("../..");
    let paths = fs::read_dir(root.join("android/relo-core/src/test/resources/examples"))
        .unwrap()
        .chain(fs::read_dir(root.join("fixtures")).unwrap());
    let mut count = 0;
    for entry in paths {
        let path = entry.unwrap().path();
        if path.parent() == Some(root.join("fixtures").as_path())
            && !["horizontal-paging.json", "composed-media-controls.json"]
                .iter()
                .any(|name| path.file_name().is_some_and(|value| value == *name))
        {
            continue;
        }
        if path
            .extension()
            .is_some_and(|extension| extension == "json")
        {
            let report = validate_document(&fs::read_to_string(&path).unwrap());
            assert!(report.valid, "{}: {:?}", path.display(), report);
            count += 1;
        }
    }
    assert_eq!(count, 10);
}

#[test]
fn diagnostics_do_not_echo_user_values() {
    let report = validate_document(
        r#"{"source":"<Text/>","data":{"SECRET_CUSTOMER_KEY":1,"SECRET_CUSTOMER_KEY":2}}"#,
    );
    assert!(!serde_json::to_string(&report).unwrap().contains("SECRET"));
    let report = validate_document(
        &json!({"source":"<Column><SECRET_CUSTOMER_VALUE></Column>"}).to_string(),
    );
    assert!(!serde_json::to_string(&report).unwrap().contains("SECRET"));
}
