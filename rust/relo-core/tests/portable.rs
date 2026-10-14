use relo_core::{
    document::{CompiledDocument, Registrations, validate_portable},
    language::{Budget, equal, expression, script},
};
use serde_json::{Value, json};

#[test]
fn android_expression_baseline() {
    let cases: Vec<Value> =
        serde_json::from_str(include_str!("../../../fixtures/core-parity.json")).unwrap();
    for case in cases
        .into_iter()
        .filter(|case| case["kind"] == "expression")
    {
        let result = expression(case["source"].as_str().unwrap()).and_then(|expr| {
            expr.eval(
                &|_| {
                    Err(relo_core::Diagnostic {
                        code: "expressionError".into(),
                        message: "Unbound identifier".into(),
                        location: None,
                    })
                },
                &mut Budget::default(),
            )
        });
        if case["valid"] == false {
            assert!(result.is_err(), "{}", case["name"]);
        } else {
            assert!(
                equal(&result.unwrap(), &case["expected"]),
                "{}",
                case["name"]
            );
        }
    }
}

#[test]
fn full_syntax_checked_in_unused_definitions_and_custom_requirements_deferred() {
    assert!(validate_portable(&json!({"source":"<UI><Component name='Unused'><Button title='x' on-press='bad command'/></Component><Text text='ok'/></UI>"}).to_string()).is_err());
    let document=CompiledDocument::compile("<Column><Map if='false'/><Button title='Go' on-press=\"call app.save; navigate 'next'\"/></Column>",Default::default()).unwrap();
    let requirements = document.validate(None).unwrap();
    assert!(requirements.components.contains("Map"));
    assert!(requirements.actions.contains("app.save"));
    assert!(requirements.routes.contains("next"));
    assert!(requirements.custom_inputs_deferred);
    assert!(document.validate(Some(&Registrations::default())).is_err());
    let unused = CompiledDocument::compile(
        "<UI><Component name='Unused'><Map/></Component><Text text='ok'/></UI>",
        Default::default(),
    )
    .unwrap();
    assert!(unused.validate(Some(&Registrations::default())).is_ok());
}

#[test]
fn blocks_and_malformed_inputs_are_bounded() {
    for source in [
        "set x to 1 set y to 2",
        "set x to 1\nset y to 2",
        "try return end",
        "call refs.x.focus into data",
    ] {
        let parsed = script(source);
        if source.ends_with("data") {
            assert!(parsed.is_ok());
        } else {
            assert!(parsed.is_err(), "{source}");
        }
    }
    assert!(script("try if true then return else set x to 1 end finally set x to 2 end").is_ok());
    assert!(expression(&"1+".repeat(5000)).is_err());
    assert!(expression(&format!("{}1{}", "(".repeat(65), ")".repeat(65))).is_err());
    // Identifiers resembling literal token labels must never panic.
    assert!(expression("{string:1, number:2}").is_ok());
    assert!(script("navigate string").is_err());
}

#[test]
fn syntax_dependency_and_contract_cases() {
    for source in [
        "<Column typo='1'/>",
        "<Button title='x' on-missing='return'/>",
        "<Text text='a' bind-text=\"'b'\"/>",
        "<List bind-items='[]'/>",
        "<UI><Component name='Cycle'><Cycle/></Component><Cycle/></UI>",
        "<UI><Component name='A' props='x=missing'><Text text='x'/></Component><A/></UI>",
        "<Button title='x' on-press='call app.save into data'/>",
    ] {
        let result = CompiledDocument::compile(source, Default::default())
            .and_then(|document| document.validate(None));
        assert!(result.is_err(), "{source}");
    }
}

#[test]
fn attribute_diagnostics_map_normalized_entities_to_authored_offsets() {
    let source = "<Text bind-text=\"'a &amp; b' + @\"/>";
    let failure = CompiledDocument::compile(source, Default::default()).unwrap_err();
    assert!(
        failure
            .location
            .unwrap()
            .ends_with(&format!("offset {}", source.find('@').unwrap()))
    );
}
