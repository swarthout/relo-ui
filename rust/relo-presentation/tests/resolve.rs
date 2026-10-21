use relo_presentation::{
    resolve::{StyleInput, resolve},
    style::{Display, Length},
};
use serde_json::{Map, json};

#[test]
fn selection_grid_does_not_turn_its_child_grid_into_a_content_hugging_row_item() {
    let style = resolve(&StyleInput {
        kind: "SelectionGroup".into(),
        props: Map::from_iter([("orientation".into(), json!("grid"))]),
        ..Default::default()
    })
    .unwrap();
    assert_eq!(style.display, Display::Column);
}
#[test]
fn flex_one_preserves_percentage_basis_and_authored_override_order() {
    let style = |classes: &str| {
        resolve(&StyleInput {
            classes: classes.into(),
            ..Default::default()
        })
        .unwrap()
    };
    assert_eq!(style("flex-1").basis, Length::Percent(0.0));
    assert_eq!(style("basis-4 flex-1").basis, Length::Percent(0.0));
    assert_eq!(style("flex-1 basis-4").basis, Length::Fixed(16.0));
    assert_eq!(style("flex-1 flex-auto").basis, Length::Auto);
}
