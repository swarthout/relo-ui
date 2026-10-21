//! Conservative field subscriptions select affected evaluation sites. Executed
//! projection reads then distinguish changes inside the same record or binding.
//! Candidate indexes are persistent and become a baseline only after commit.
use super::{Stage, States};
use imbl::ordmap::DiffItem;
use serde_json::{Map, Value};
use std::{collections::BTreeSet, sync::Arc};

#[derive(Debug, Clone, PartialEq, Eq, PartialOrd, Ord)]
pub(super) enum Source {
    Data(Option<String>),
    Host(Option<String>),
    State(String, String),
}
fn changed_fields(
    before: &Map<String, Value>,
    after: &Map<String, Value>,
    mut changed: impl FnMut(&str),
) -> bool {
    let mut any = false;
    for (field, value) in before {
        if !after
            .get(field)
            .is_some_and(|next| super::equality::value(value, next))
        {
            changed(field);
            any = true;
        }
    }
    for field in after.keys() {
        if !before.contains_key(field) {
            changed(field);
            any = true;
        }
    }
    any
}
pub(super) fn changes(
    prior: &Stage,
    states: &States,
    data: &Arc<Value>,
    host: &Arc<Value>,
) -> BTreeSet<Source> {
    let mut sources = BTreeSet::new();
    for change in prior.prepared_states.diff(states) {
        match change {
            DiffItem::Add(scope, state) | DiffItem::Remove(scope, state) => {
                sources.extend(
                    state
                        .keys()
                        .map(|field| Source::State(scope.clone(), field.clone())),
                );
            }
            DiffItem::Update {
                old: (scope, before),
                new: (_, after),
            } => {
                changed_fields(before, after, |field| {
                    sources.insert(Source::State(scope.clone(), field.into()));
                });
            }
        }
    }
    if !Arc::ptr_eq(&prior.data_snapshot, data)
        && changed_fields(
            prior
                .data_snapshot
                .as_object()
                .expect("Document data is an object"),
            data.as_object().expect("Document data is an object"),
            |field| {
                sources.insert(Source::Data(Some(field.into())));
            },
        )
    {
        sources.insert(Source::Data(None));
    }
    if !Arc::ptr_eq(&prior.host_snapshot, host)
        && changed_fields(
            prior
                .host_snapshot
                .as_object()
                .expect("Host bindings are an object"),
            host.as_object().expect("Host bindings are an object"),
            |field| {
                sources.insert(Source::Host(Some(field.into())));
            },
        )
    {
        sources.insert(Source::Host(None));
    }
    sources
}
