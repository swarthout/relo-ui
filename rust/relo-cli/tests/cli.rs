use serde_json::Value;
use std::{
    io::Write,
    process::{Command, Stdio},
};

fn stdin(input: &[u8], args: &[&str]) -> std::process::Output {
    let mut child = Command::new(env!("CARGO_BIN_EXE_relo-validate"))
        .args(args)
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .spawn()
        .unwrap();
    child.stdin.take().unwrap().write_all(input).unwrap();
    child.wait_with_output().unwrap()
}

#[test]
fn stdin_reports_and_exit_codes() {
    for (input, args, status) in [
        (b"{\"source\":\"<Text/>\"}".as_slice(), vec![], 0),
        (b"<Column/>".as_slice(), vec!["--xml", "-"], 0),
        (b"{}".as_slice(), vec![], 1),
    ] {
        let output = stdin(input, &args);
        assert_eq!(output.status.code(), Some(status));
        assert!(output.stderr.is_empty());
        let report: Value = serde_json::from_slice(&output.stdout).unwrap();
        assert_eq!(report["valid"], status == 0);
        assert_eq!(report["complete"], false);
    }
}

#[test]
fn file_usage_and_io_errors() {
    let fixture = concat!(
        env!("CARGO_MANIFEST_DIR"),
        "/../../fixtures/horizontal-paging.json"
    );
    let output = Command::new(env!("CARGO_BIN_EXE_relo-validate"))
        .arg(fixture)
        .output()
        .unwrap();
    assert!(output.status.success());
    for args in [
        vec!["--unknown"],
        vec!["/nonexistent/relo-document.json"],
        vec!["a", "b"],
    ] {
        let output = Command::new(env!("CARGO_BIN_EXE_relo-validate"))
            .args(args)
            .output()
            .unwrap();
        assert_eq!(output.status.code(), Some(2));
        assert!(output.stdout.is_empty());
    }
    assert_eq!(stdin(&[0xff], &[]).status.code(), Some(2));
}

#[test]
fn production_portable_cli_and_correlated_json_lines() {
    use std::io::Write;
    use std::process::{Command, Stdio};
    let mut child = Command::new(env!("CARGO_BIN_EXE_relo"))
        .args(["validate", "--json-lines", "-"])
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .spawn()
        .unwrap();
    child.stdin.take().unwrap().write_all(b"{\"source\":\"<Map bind-center='[1,2]'/>\"}\n{\"source\":\"<Text bind-text='3'/>\"}\n").unwrap();
    let result = child.wait_with_output().unwrap();
    assert_eq!(result.status.code(), Some(1));
    let values: Vec<serde_json::Value> = String::from_utf8(result.stdout)
        .unwrap()
        .lines()
        .map(|l| serde_json::from_str(l).unwrap())
        .collect();
    assert_eq!(values.len(), 2);
    assert_eq!(values[0]["index"], 0);
    assert_eq!(values[1]["index"], 1);
    assert_eq!(values[0]["valid"], true);
    assert_eq!(values[0]["requirements"]["components"][0], "Map");
    assert_eq!(values[0]["complete"], false);
    assert_eq!(values[1]["valid"], false);
}
