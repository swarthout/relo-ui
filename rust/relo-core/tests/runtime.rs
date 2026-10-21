use relo_core::{
    document::{CompiledDocument, Registrations},
    preparation::RenderNode,
    runtime::{Runtime, Turn},
};
use serde_json::{Value, json};
fn runtime(source: &str) -> Runtime {
    let mut registrations = Registrations::default();
    registrations.actions.insert("test.work".into());
    registrations.bindings.insert("name".into());
    Runtime::new(
        CompiledDocument::compile(source, Default::default()).unwrap(),
        registrations,
        json!({"name":"initial"}).as_object().unwrap().clone(),
    )
    .unwrap()
}
fn nodes(root: &RenderNode) -> Vec<&RenderNode> {
    std::iter::once(root)
        .chain(root.children.iter().flat_map(nodes))
        .collect()
}
fn id(r: &Runtime, tag: &str) -> String {
    nodes(&r.core.stage.graph)
        .into_iter()
        .find(|n| n.tag == tag)
        .unwrap()
        .id
        .clone()
}
fn settle(r: &mut Runtime, mut turn: Turn) -> Turn {
    for _ in 0..150 {
        let Some(candidate) = turn.candidate.take() else {
            return turn;
        };
        let next = r.commit(candidate["token"].as_u64().unwrap()).unwrap();
        turn.candidate = next.candidate;
        turn.effects.extend(next.effects);
        turn.outputs.extend(next.outputs);
        turn.errors.extend(next.errors);
        turn.cancelled.extend(next.cancelled);
    }
    panic!("graph/event cycle never settled");
}
fn dispatch(r: &mut Runtime, tag: &str, event: &str, payload: Value) -> Turn {
    let turn = r.dispatch(id(r, tag), event.into(), payload).unwrap();
    settle(r, turn)
}
fn texts(r: &Runtime) -> Vec<String> {
    nodes(&r.core.stage.graph)
        .into_iter()
        .filter(|n| n.shown)
        .filter_map(|n| {
            n.props
                .get("text")
                .and_then(Value::as_str)
                .map(str::to_owned)
        })
        .collect()
}
#[test]
fn model_precedes_handler_and_template_change_passthrough() {
    let mut r = runtime(
        "<UI><Component name='Inner' props=\"value=''\"><TextField bind-value='props.value' on-change='emit change with event'/></Component><Component name='Outer' props=\"value=''\"><Inner bind-value='props.value' on-change='emit change with event'/></Component><Column state=\"{value:'', observed:''}\"><Outer model='value' on-change='set observed to value'/><Text bind-text='observed'/></Column></UI>",
    );
    let turn = dispatch(&mut r, "TextField", "change", json!({"value":"ordered"}));
    assert!(turn.errors.is_empty(), "{:?}", turn.errors);
    assert_eq!(texts(&r), ["ordered"]);
}
#[test]
fn latest_cancels_old_continuation_drop_keeps_first_and_busy_is_owned() {
    let mut r = runtime(
        "<Column state=\"{result:'', busy:false}\"><Button title='run' on-press.latest='call test.work with event into response; set result to response' on-press.busy='busy'/><Text bind-text='result'/></Column>",
    );
    let first = dispatch(&mut r, "Button", "press", json!({"a":1}));
    let first_id = first.effects[0].id;
    assert_eq!(r.core.stage.states()[&r.core.stage.graph.id]["busy"], true);
    let second = dispatch(&mut r, "Button", "press", json!({"a":2}));
    assert_eq!(second.cancelled, [first_id]);
    let turn = r
        .complete(second.effects[0].id, Ok(json!("latest")))
        .unwrap();
    let turn = settle(&mut r, turn);
    assert!(turn.errors.is_empty());
    let turn = r.complete(first_id, Ok(json!("stale"))).unwrap();
    assert!(turn.candidate.is_none());
    assert_eq!(texts(&r), ["latest"]);
    assert_eq!(r.core.stage.states()[&r.core.stage.graph.id]["busy"], false);
    let mut r = runtime("<Button title='run' on-press='call test.work'/>");
    let first = dispatch(&mut r, "Button", "press", json!({}));
    let second = dispatch(&mut r, "Button", "press", json!({}));
    assert!(second.effects.is_empty());
    assert_eq!(first.effects.len(), 1);
    let mut r = runtime(
        "<Button state='{busy:false}' title='run' on-press='set busy to false' on-press.busy='busy'/>",
    );
    assert_eq!(
        dispatch(&mut r, "Button", "press", json!({})).errors[0].code,
        "invalidArguments"
    );
}
#[test]
fn errors_returns_finally_and_block_locals() {
    let mut r = runtime(
        "<Column state=\"{value:'', done:false}\"><Button title='run' on-press=\"let prefix be 'ok'; try call test.work into result; set value to result catch failure set value to prefix + failure.code finally set done to true end\"/><Text bind-text='value'/><Text if='done' text='done'/></Column>",
    );
    let turn = dispatch(&mut r, "Button", "press", json!({}));
    let turn = r
        .complete(
            turn.effects[0].id,
            Err(relo_core::Diagnostic {
                code: "unavailable".into(),
                message: "Host failed".into(),
                location: None,
            }),
        )
        .unwrap();
    let turn = settle(&mut r, turn);
    assert!(turn.errors.is_empty());
    assert_eq!(texts(&r), ["okunavailable", "done"]);
    let mut r = runtime(
        "<Column state='{done:false}'><Button title='run' on-press='try return finally set done to true end'/><Text if='done' text='done'/></Column>",
    );
    assert!(
        dispatch(&mut r, "Button", "press", json!({}))
            .errors
            .is_empty()
    );
    assert_eq!(texts(&r), ["done"]);
    let mut r = runtime(
        "<Button title='run' on-press='if true then let temporary be 1 end; set missing to temporary'/>",
    );
    assert_eq!(
        dispatch(&mut r, "Button", "press", json!({})).errors[0].code,
        "expressionError"
    );
}
#[test]
fn cancellation_runs_safe_finally_and_destroy_replace_close_reject_late_results() {
    let mut r = runtime(
        "<Column state='{cleaned:false}'><Button title='run' on-press.latest='try call test.work finally set cleaned to true end'/><Text if='cleaned' text='cleaned'/></Column>",
    );
    let first = dispatch(&mut r, "Button", "press", json!({}));
    let second = dispatch(&mut r, "Button", "press", json!({}));
    assert_eq!(second.cancelled, [first.effects[0].id]);
    assert_eq!(texts(&r), ["cleaned"]);
    let candidate = r
        .prepare_replace(
            CompiledDocument::compile("<Text text='replacement'/>", Default::default()).unwrap(),
        )
        .unwrap();
    let turn = r.commit(candidate["token"].as_u64().unwrap()).unwrap();
    assert_eq!(turn.cancelled, [second.effects[0].id]);
    assert!(
        r.complete(second.effects[0].id, Ok(json!({})))
            .unwrap()
            .candidate
            .is_none()
    );
    assert_eq!(texts(&r), ["replacement"]);
    r.attach("surface".into(), true).unwrap();
    assert_eq!(
        r.attach("other".into(), true).err().unwrap().code,
        "attachmentConflict"
    );
    r.detach("other");
    r.detach("surface");
    r.attach("other".into(), false).unwrap();
    assert!(
        r.dispatch(id(&r, "Text"), "press".into(), json!({}))
            .unwrap()
            .errors
            .is_empty()
    );
    r.close();
    r.close();
    assert_eq!(
        r.dispatch("old".into(), "press".into(), json!({}))
            .err()
            .unwrap()
            .code,
        "closedSession"
    );
}
#[test]
fn command_resolution_waits_for_prepared_graph_and_detach_preserves_actions() {
    let mut r = runtime(
        "<Column state='{visible:false}'><Button title='run' on-press='set visible to true; call refs.input.focus'/><TextField if='visible' ref='input'/></Column>",
    );
    r.attach("surface".into(), true).unwrap();
    let turn = dispatch(&mut r, "Button", "press", json!({}));
    assert!(turn.errors.is_empty(), "{:?}", turn.errors);
    assert_eq!(
        turn.effects[0].target.as_deref(),
        Some(id(&r, "TextField").as_str())
    );
    r.detach("surface");
    let turn = r.complete(turn.effects[0].id, Ok(json!({}))).unwrap();
    settle(&mut r, turn);
    let turn = dispatch(&mut r, "Button", "press", json!({}));
    assert_eq!(turn.errors[0].code, "missingRef");
    let mut r = runtime("<Button title='run' on-press='call test.work'/>");
    r.attach("surface".into(), true).unwrap();
    let turn = dispatch(&mut r, "Button", "press", json!({}));
    r.detach("surface");
    let turn = r.complete(turn.effects[0].id, Ok(json!({}))).unwrap();
    assert!(settle(&mut r, turn).errors.is_empty());
}
#[test]
fn host_write_yields_outside_lock_and_resumes_with_accepted_value() {
    let mut r = runtime(
        "<Column><Button title='run' on-press=\"set host.name to 'changed'; emit saved with host.name\"/><Text bind-text='host.name'/></Column>",
    );
    let turn = dispatch(&mut r, "Button", "press", json!({}));
    assert_eq!(turn.effects[0].kind, "binding");
    assert_eq!(texts(&r), ["initial"]);
    let turn = r.complete(turn.effects[0].id, Ok(json!({}))).unwrap();
    let turn = settle(&mut r, turn);
    assert_eq!(texts(&r), ["changed"]);
    assert_eq!(turn.outputs[0]["payload"], "changed");
}
#[test]
fn failed_flush_keeps_last_coherent_graph_but_script_state_write_survives() {
    let mut r = runtime(
        "<Column state=\"{value:'ok'}\"><Button title='run' on-press='set value to 3'/><Text bind-text='value'/></Column>",
    );
    let turn = dispatch(&mut r, "Button", "press", json!({}));
    assert!(!turn.errors.is_empty());
    assert_eq!(texts(&r), ["ok"]);
    assert_eq!(
        r.core.stage.states()[&r.core.stage.graph.id]["value"].as_f64(),
        Some(3.0)
    );
}

#[test]
fn timeout_is_catchable_and_cancellation_forbids_async_cleanup() {
    let mut r = runtime(
        "<Column state=\"{status:''}\"><Button title='Run' on-press=\"try call test.work catch failure set status to failure.code end\"/><Text bind-text='status'/></Column>",
    );
    let turn = dispatch(&mut r, "Button", "press", json!({}));
    let turn = r.timeout(turn.effects[0].id).unwrap();
    assert!(settle(&mut r, turn).errors.is_empty());
    assert_eq!(texts(&r), ["timeout"]);
    let mut r = runtime(
        "<Button title='Run' on-press.latest='try call test.work finally call test.work end'/>",
    );
    dispatch(&mut r, "Button", "press", json!({}));
    let turn = dispatch(&mut r, "Button", "press", json!({}));
    assert_eq!(turn.effects.len(), 1);
    assert_eq!(turn.errors[0].code, "invalidArguments");
}
#[test]
fn removed_instance_cancels_without_cleanup_writes() {
    let mut registrations = Registrations::default();
    registrations.actions.insert("test.work".into());
    let document = CompiledDocument::compile(
        "<Column><Button if='data.visible' title='Run' on-press='call test.work'/></Column>",
        json!({"visible":true}).as_object().unwrap().clone(),
    )
    .unwrap();
    let mut r = Runtime::new(document, registrations, Default::default()).unwrap();
    let turn = dispatch(&mut r, "Button", "press", json!({}));
    let invocation = turn.effects[0].id;
    let candidate = r
        .prepare_update(json!({"visible":false}).as_object().unwrap().clone(), false)
        .unwrap();
    assert_eq!(
        r.commit(candidate["token"].as_u64().unwrap())
            .unwrap()
            .cancelled,
        [invocation]
    );
    assert!(
        r.complete(invocation, Ok(json!({})))
            .unwrap()
            .candidate
            .is_none()
    );
    assert!(r.core.stage.graph.children.is_empty());
}

#[test]
fn shared_headless_trace_corpus() {
    let cases: Vec<Value> =
        serde_json::from_str(include_str!("../../../fixtures/runtime-traces.json")).unwrap();
    for case in cases {
        let report = relo_core::server::verify(&case.to_string());
        assert_eq!(report["valid"], true, "{report}");
        assert_eq!(report["texts"], case["expectedTexts"]);
        if !case["expectedOutput"].is_null() {
            assert_eq!(report["outputs"][0]["name"], case["expectedOutput"]);
        }
    }
    let report = relo_core::server::validate(
        &json!({"source":"<Text bind-text='host.name'/>"}).to_string(),
        false,
    );
    assert_eq!(report["valid"], true);
    assert_eq!(report["evaluationComplete"], false);
}

#[test]
fn resumed_template_reads_current_props_after_data_update() {
    // Large enough to exercise isolated expansion reuse across the checkpoint.
    let source = r#"<UI><Component name="Child" props="label,suffix"><Column state="{result:'initial'}"><Text bind-text="result"/><Button title="Run" on-press="call test.work with {}; set result to props.suffix + props.label"/><Column/><Column/><Column/><Column/><Column/></Column></Component><Child bind-label="data.label" bind-suffix="data.suffix"/></UI>"#;
    let mut registrations = Registrations::default();
    registrations.actions.insert("test.work".into());
    let mut r = Runtime::new(
        CompiledDocument::compile(
            source,
            json!({"label":"A","suffix":"old"})
                .as_object()
                .unwrap()
                .clone(),
        )
        .unwrap(),
        registrations,
        Default::default(),
    )
    .unwrap();
    let turn = dispatch(&mut r, "Button", "press", json!({}));
    let effect = turn.effects[0].id;
    let candidate = r
        .prepare_update(
            json!({"label":"B","suffix":"new"})
                .as_object()
                .unwrap()
                .clone(),
            false,
        )
        .unwrap();
    let turn = r.commit(candidate["token"].as_u64().unwrap()).unwrap();
    settle(&mut r, turn);
    let turn = r.complete(effect, Ok(Value::Null)).unwrap();
    let turn = settle(&mut r, turn);
    assert!(turn.errors.is_empty(), "{:?}", turn.errors);
    assert_eq!(texts(&r), ["newB"]);
}

#[test]
fn unchanged_checkpoints_do_not_prepare_but_effects_and_outputs_still_run() {
    let mut r = runtime(
        "<Column state=\"{name:'initial'}\"><Button title='Run' on-press=\"set name to 'initial'; call test.work; emit saved with name\"/><Text bind-text='name'/></Column>",
    );
    let revision = r.core.revision;
    let turn = dispatch(&mut r, "Button", "press", json!({}));
    assert_eq!(r.core.revision, revision);
    assert_eq!(turn.effects.len(), 1);
    let turn = r.complete(turn.effects[0].id, Ok(Value::Null)).unwrap();
    let turn = settle(&mut r, turn);
    assert_eq!(r.core.revision, revision);
    assert_eq!(turn.outputs[0]["payload"], "initial");
    let turn = r.update_host(r.core.host().clone()).unwrap();
    assert!(turn.candidate.is_none());
}

#[test]
fn rejected_native_batch_remains_dirty_until_a_later_successful_commit() {
    let mut r = runtime(
        "<Column state=\"{name:'initial'}\"><TextField model='name'/><Button title='Run' on-press='call test.work'/><Text bind-text='name'/></Column>",
    );
    let turn = r
        .dispatch(
            id(&r, "TextField"),
            "change".into(),
            json!({"value":"draft"}),
        )
        .unwrap();
    assert!(turn.candidate.is_some());
    let turn = r.abort();
    let turn = settle(&mut r, turn);
    assert!(turn.errors.is_empty());
    assert_eq!(texts(&r), ["draft"]);
    let revision = r.core.revision;
    dispatch(&mut r, "Button", "press", json!({}));
    assert_eq!(r.core.revision, revision);
}

#[test]
fn cached_isolated_templates_keep_private_edits_refs_and_live_host_values() {
    let mut r = runtime(
        r#"<UI><Component name="Heavy" props="initial">
      <Column state="{draft:props.initial}"><Text bind-text="draft"/><Text bind-text="host.name"/>
        <Text text="1"/><Text text="2"/><Text text="3"/><Text text="4"/><Text text="5"/>
        <TextField ref="editor" model="draft"/><Button title="Focus" on-press="call refs.editor.focus"/>
      </Column></Component><Component name="Wrapper" props="flag"><Heavy initial="seed"/></Component>
      <Wrapper bind-flag="data.flag"/></UI>"#,
    );
    r.attach("surface".into(), true).unwrap();
    let turn = dispatch(&mut r, "TextField", "change", json!({"value":"edited"}));
    assert!(turn.errors.is_empty());
    // Rebuild the wrapper while reusing its host-reading child, then change
    // host below. Nested cache hits must propagate their host dependency.
    let candidate = r
        .prepare_update(json!({"flag":true}).as_object().unwrap().clone(), false)
        .unwrap();
    let turn = r.commit(candidate["token"].as_u64().unwrap()).unwrap();
    settle(&mut r, turn);
    assert_eq!(&texts(&r)[..2], ["edited", "initial"]);
    let turn = dispatch(&mut r, "Button", "press", json!({}));
    assert_eq!(turn.effects[0].target.as_ref(), Some(&id(&r, "TextField")));
    let turn = r.complete(turn.effects[0].id, Ok(Value::Null)).unwrap();
    settle(&mut r, turn);
    let turn = r
        .update_host(json!({"name":"current"}).as_object().unwrap().clone())
        .unwrap();
    settle(&mut r, turn);
    assert_eq!(&texts(&r)[..2], ["edited", "current"]);
}

#[test]
fn caller_fills_are_reconciled_against_current_lexical_state() {
    let mut r = runtime(
        r#"<UI><Component name="Panel"><Column><Text text="1"/><Text text="2"/>
      <Text text="3"/><Text text="4"/><Text text="5"/><Text text="6"/><Slot/></Column></Component>
      <Column state="{draft:'first'}"><TextField model="draft"/><Panel><Text bind-text="draft"/></Panel></Column></UI>"#,
    );
    dispatch(&mut r, "TextField", "change", json!({"value":"second"}));
    assert_eq!(texts(&r).last().unwrap(), "second");
}

#[test]
fn resumed_loop_handler_reads_current_item_after_data_update() {
    let source = r#"<Column><For each="item" in="data.items" key="item.id">
      <Button title="Run" on-press="call test.work; emit current with item.label"/>
    </For></Column>"#;
    let mut registrations = Registrations::default();
    registrations.actions.insert("test.work".into());
    let document = CompiledDocument::compile(
        source,
        json!({"items":[{"id":"one","label":"old"}]})
            .as_object()
            .unwrap()
            .clone(),
    )
    .unwrap();
    let mut r = Runtime::new(document, registrations, Default::default()).unwrap();
    let turn = dispatch(&mut r, "Button", "press", json!({}));
    let effect = turn.effects[0].id;
    let candidate = r
        .prepare_update(
            json!({"items":[{"id":"one","label":"current"}]})
                .as_object()
                .unwrap()
                .clone(),
            false,
        )
        .unwrap();
    let turn = r.commit(candidate["token"].as_u64().unwrap()).unwrap();
    settle(&mut r, turn);
    let turn = r.complete(effect, Ok(Value::Null)).unwrap();
    let turn = settle(&mut r, turn);
    assert_eq!(turn.outputs[0]["payload"], "current");
}

#[test]
fn retained_event_targets_read_only_accepted_data_after_await() {
    let source = "<Column state=\"{observed:''}\"><Text text='1'/><Text text='2'/><Text text='3'/><Text text='4'/><Text text='5'/><Text text='6'/><Button title='Run' on-press='call test.work; set observed to data.version'/><Text bind-text='observed'/></Column>";
    let mut r = Runtime::new(
        CompiledDocument::compile(
            source,
            json!({"version":"First"}).as_object().unwrap().clone(),
        )
        .unwrap(),
        Registrations {
            actions: ["test.work".into()].into(),
            ..Default::default()
        },
        Default::default(),
    )
    .unwrap();
    let first = dispatch(&mut r, "Button", "press", json!({}));
    let effect = &first.effects[0];
    let rejected = r
        .prepare_update(
            json!({"version":"Rejected"}).as_object().unwrap().clone(),
            false,
        )
        .unwrap();
    r.abort();
    assert!(r.commit(rejected["token"].as_u64().unwrap()).is_err());
    let accepted = r
        .prepare_update(
            json!({"version":"Accepted"}).as_object().unwrap().clone(),
            false,
        )
        .unwrap();
    r.commit(accepted["token"].as_u64().unwrap()).unwrap();
    assert_eq!(r.core.stage.work.visited_elements, 0);
    let turn = r.complete(effect.id, Ok(json!({}))).unwrap();
    let settled = settle(&mut r, turn);
    assert!(settled.errors.is_empty());
    assert_eq!(texts(&r).last().unwrap(), "Accepted");
}
