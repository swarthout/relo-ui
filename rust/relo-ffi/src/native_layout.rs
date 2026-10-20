//! Native layout descriptions cross once as records, without rebuilding a JSON
//! object hierarchy. Only the open-ended primitive props remain JSON.
use crate::{CoreError, LayoutMetrics};
use relo_presentation::{
    resolve::{Paging, StyleInput},
    session::{Input, Resolved},
    tree::NodeHandle,
};
use serde_json::{Value, json};

#[derive(uniffi::Record)]
pub struct NativeLayoutHandle {
    pub slot: u32,
    pub generation: u32,
}
#[derive(uniffi::Record)]
pub struct NativeLayoutTarget {
    pub node: NativeLayoutHandle,
    pub width: f32,
    pub height: f32,
}
#[derive(uniffi::Enum)]
pub enum NativeLayoutPaging {
    Wrapper,
    Strip { pages: u16 },
    Page { pages: u16 },
}
#[derive(uniffi::Record)]
pub struct NativeLayoutSource {
    pub classes: String,
    pub props_json: String,
    pub padding: Vec<f32>,
    pub border: Vec<f32>,
    pub rtl: bool,
    pub shown: bool,
    pub stacked: bool,
    pub paging: Option<NativeLayoutPaging>,
    pub split_handle: f32,
    pub fill_width: bool,
    pub fill_height: bool,
    pub scroll_child: bool,
    pub minimum_height: f32,
}
#[derive(uniffi::Enum)]
// UniFFI value records use inline enum fields; these are transient bridge inputs.
#[allow(clippy::large_enum_variant)]
pub enum NativeLayoutInput {
    Reuse {
        node: NativeLayoutHandle,
    },
    Node {
        key: String,
        kind: String,
        source: NativeLayoutSource,
        materialized: bool,
        intrinsic_revision: Option<u64>,
        intrinsic_metrics: Option<LayoutMetrics>,
        children: Vec<NativeLayoutInput>,
    },
}
fn failure(message: &str) -> CoreError {
    CoreError::Failure {
        code: "layoutError".into(),
        detail: message.into(),
        location: None,
    }
}
impl NativeLayoutInput {
    pub(crate) fn into_input(self) -> Result<Input, CoreError> {
        let mut nodes = 0;
        let mut bytes = 0;
        self.convert(0, &mut nodes, &mut bytes)
    }
    fn convert(
        self,
        depth: usize,
        nodes: &mut usize,
        bytes: &mut usize,
    ) -> Result<Input, CoreError> {
        *nodes += 1;
        if depth >= 128 || *nodes > 10_000 {
            return Err(failure("Native layout tree limit"));
        }
        match self {
            Self::Reuse { node } => Ok(Input::Reuse(NodeHandle {
                slot: node.slot,
                generation: node.generation,
            })),
            Self::Node {
                key,
                kind,
                source,
                materialized,
                intrinsic_revision,
                intrinsic_metrics,
                children,
            } => {
                *bytes = bytes
                    .saturating_add(key.len())
                    .saturating_add(kind.len())
                    .saturating_add(source.classes.len())
                    .saturating_add(source.props_json.len())
                    .saturating_add(128);
                if *bytes > 8 * 1024 * 1024 {
                    return Err(failure("Native layout transport limit"));
                }
                let Value::Object(props) = relo_core::decode_engine_value(&source.props_json)?
                else {
                    return Err(failure("Layout props must be an object"));
                };
                let style = StyleInput {
                    kind: kind.clone(),
                    classes: source.classes,
                    props,
                    padding: source
                        .padding
                        .try_into()
                        .map_err(|_| failure("Four padding edges required"))?,
                    border: source
                        .border
                        .try_into()
                        .map_err(|_| failure("Four border edges required"))?,
                    rtl: source.rtl,
                    shown: source.shown,
                    stacked: source.stacked,
                    paging: source.paging.map(|paging| match paging {
                        NativeLayoutPaging::Wrapper => Paging::Wrapper,
                        NativeLayoutPaging::Strip { pages } => Paging::Strip(pages),
                        NativeLayoutPaging::Page { pages } => Paging::Page(pages),
                    }),
                    split_handle: source.split_handle,
                    fill_width: source.fill_width,
                    fill_height: source.fill_height,
                    scroll_child: source.scroll_child,
                    minimum_height: source.minimum_height,
                };
                Ok(Input::Resolved(Box::new(Resolved {
                    key,
                    kind,
                    layout: Default::default(),
                    source: Some(style),
                    properties: json!({"materialized":materialized})
                        .as_object()
                        .unwrap()
                        .clone(),
                    intrinsic_revision,
                    intrinsic_metrics: intrinsic_metrics.map(Into::into),
                    children: children
                        .into_iter()
                        .map(|child| child.convert(depth + 1, nodes, bytes))
                        .collect::<Result<_, _>>()?,
                })))
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use relo_presentation::session::PresentationSession;

    fn source() -> NativeLayoutSource {
        NativeLayoutSource {
            classes: "p-2 flex-1".into(),
            props_json: "{\"maxLines\":1.0}".into(),
            padding: vec![8.0; 4],
            border: vec![1.0; 4],
            rtl: true,
            shown: true,
            stacked: false,
            paging: None,
            split_handle: 44.0,
            fill_width: true,
            fill_height: true,
            scroll_child: true,
            minimum_height: 44.0,
        }
    }
    #[test]
    fn native_records_and_browser_json_resolve_identical_descriptions() {
        let input = NativeLayoutInput::Node {
            key: "root".into(),
            kind: "Column".into(),
            source: source(),
            materialized: true,
            intrinsic_revision: None,
            intrinsic_metrics: None,
            children: vec![],
        };
        let mut native = PresentationSession::new(1);
        let token = native
            .prepare_input(Some(input.into_input().unwrap()), false)
            .unwrap();
        let native_root = native.commit(token).unwrap().root.unwrap();
        let mut browser = PresentationSession::new(1);
        let token = browser
            .prepare_token(
                json!({"key":"root","kind":"Column","properties":{"materialized":true},
            "source":{"kind":"Column","classes":"p-2 flex-1","props":{"maxLines":1.0},
            "padding":[8,8,8,8],"border":[1,1,1,1],"rtl":true,"shown":true,"splitHandle":44,
            "fillWidth":true,"fillHeight":true,"scrollChild":true,"minimumHeight":44}}),
                false,
            )
            .unwrap();
        let browser_root = browser.commit(token).unwrap().root.unwrap();
        assert_eq!(
            native.engine.tree().description(native_root),
            browser.engine.tree().description(browser_root)
        );
    }
    #[test]
    fn malformed_native_sources_fail_before_staging() {
        for bad_props in ["[]", "{\"maxLines\":NaN}"] {
            let mut source = source();
            source.props_json = bad_props.into();
            let input = NativeLayoutInput::Node {
                key: "root".into(),
                kind: "Text".into(),
                source,
                materialized: true,
                intrinsic_revision: Some(1),
                intrinsic_metrics: None,
                children: vec![],
            };
            assert!(input.into_input().is_err());
        }
    }
}
