//! Relo-owned style values. Taffy types never cross the SDK/host boundary.
use crate::{PresentationError, Result};
use serde::{Deserialize, Serialize};
use taffy::{geometry::Rect, prelude as t};

#[derive(Debug, Clone, Copy, Default, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum Length {
    #[default]
    Auto,
    Fixed(f32),
    Percent(f32),
}
impl Length {
    fn lower(self) -> t::Dimension {
        match self {
            Self::Auto => t::auto(),
            Self::Fixed(n) => t::length(n),
            Self::Percent(n) => t::percent(n),
        }
    }
    fn bound(self) -> t::LengthPercentageAuto {
        match self {
            Self::Auto => t::auto(),
            Self::Fixed(n) => t::length(n),
            Self::Percent(n) => t::percent(n),
        }
    }
    fn valid(self) -> bool {
        match self {
            Self::Auto => true,
            Self::Fixed(n) | Self::Percent(n) => n.is_finite() && n >= 0.0,
        }
    }
}
#[derive(Debug, Clone, Copy, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum Display {
    Row,
    #[default]
    Column,
    Grid,
    Overlay,
    None,
}
#[derive(Debug, Clone, Copy, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum Align {
    Start,
    Center,
    End,
    #[default]
    Stretch,
    Baseline,
}
impl Align {
    fn lower(self) -> t::AlignItems {
        match self {
            Self::Start => t::AlignItems::START,
            Self::Center => t::AlignItems::CENTER,
            Self::End => t::AlignItems::END,
            Self::Stretch => t::AlignItems::STRETCH,
            Self::Baseline => t::AlignItems::BASELINE,
        }
    }
}
#[derive(Debug, Clone, Copy, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum Justify {
    #[default]
    Start,
    Center,
    End,
    Between,
    Around,
    Evenly,
    Stretch,
}
impl Justify {
    fn lower(self) -> t::JustifyContent {
        match self {
            Self::Start => t::JustifyContent::START,
            Self::Center => t::JustifyContent::CENTER,
            Self::End => t::JustifyContent::END,
            Self::Between => t::JustifyContent::SPACE_BETWEEN,
            Self::Around => t::JustifyContent::SPACE_AROUND,
            Self::Evenly => t::JustifyContent::SPACE_EVENLY,
            Self::Stretch => t::JustifyContent::STRETCH,
        }
    }
}
#[derive(Debug, Clone, Copy, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum Track {
    Fixed(f32),
    Fraction(f32),
    Auto,
}
impl Track {
    fn valid(self) -> bool {
        match self {
            Self::Auto => true,
            Self::Fixed(n) | Self::Fraction(n) => n.is_finite() && n >= 0.0,
        }
    }
    fn lower(self) -> t::GridTemplateComponent<String> {
        match self {
            Self::Fixed(n) => t::length(n),
            Self::Fraction(n) => t::minmax(t::length(0.0), t::fr(n)),
            Self::Auto => t::auto(),
        }
    }
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(default, deny_unknown_fields, rename_all = "camelCase")]
pub struct LayoutStyle {
    pub display: Display,
    pub hidden: bool,
    pub width: Length,
    pub height: Length,
    pub min_width: Length,
    pub min_height: Length,
    pub max_width: Length,
    pub max_height: Length,
    pub basis: Length,
    pub grow: f32,
    pub shrink: f32,
    pub aspect: Option<f32>,
    /// Physical top/right/bottom/left after logical direction resolution.
    pub padding: [f32; 4],
    pub border: [f32; 4],
    pub gap_x: f32,
    pub gap_y: f32,
    pub align: Align,
    pub align_self: Option<Align>,
    pub justify: Justify,
    pub content: Justify,
    pub wrap: bool,
    pub reverse: bool,
    pub wrap_reverse: bool,
    pub rtl: bool,
    pub columns: Vec<Track>,
    pub rows: Vec<Track>,
    pub column_span: u16,
    pub row_span: u16,
    /// Scrolling is platform-owned; these flags affect CSS automatic minimums.
    pub scroll_x: bool,
    pub scroll_y: bool,
    /// Overlay children occupy the same grid cell. This is resolved by the
    /// layout compiler, independently of their logical/native parent identity.
    pub stacked: bool,
}
impl Default for LayoutStyle {
    fn default() -> Self {
        Self {
            display: Display::Column,
            hidden: false,
            width: Length::Auto,
            height: Length::Auto,
            min_width: Length::Auto,
            min_height: Length::Auto,
            max_width: Length::Auto,
            max_height: Length::Auto,
            basis: Length::Auto,
            grow: 0.0,
            shrink: 1.0,
            aspect: None,
            padding: [0.0; 4],
            border: [0.0; 4],
            gap_x: 0.0,
            gap_y: 0.0,
            align: Align::Stretch,
            align_self: None,
            justify: Justify::Start,
            content: Justify::Stretch,
            wrap: false,
            reverse: false,
            wrap_reverse: false,
            rtl: false,
            columns: vec![],
            rows: vec![],
            column_span: 1,
            row_span: 1,
            scroll_x: false,
            scroll_y: false,
            stacked: false,
        }
    }
}
impl LayoutStyle {
    pub(crate) fn lower(&self) -> Result<t::Style> {
        let lengths = [
            self.width,
            self.height,
            self.min_width,
            self.min_height,
            self.max_width,
            self.max_height,
            self.basis,
        ];
        if lengths.iter().any(|n| !n.valid())
            || self
                .padding
                .iter()
                .chain(&self.border)
                .chain([&self.gap_x, &self.gap_y, &self.grow, &self.shrink])
                .any(|n| !n.is_finite() || *n < 0.0)
            || self.aspect.is_some_and(|n| !n.is_finite() || n <= 0.0)
            || self.columns.len() > 128
            || self.rows.len() > 128
            || self.columns.iter().chain(&self.rows).any(|n| !n.valid())
            || self.column_span == 0
            || self.row_span == 0
            || self.column_span > 128
            || self.row_span > 128
        {
            return Err(PresentationError("Invalid layout style".into()));
        }
        fn edges(values: [f32; 4]) -> Rect<t::LengthPercentage> {
            Rect {
                top: t::length(values[0]),
                right: t::length(values[1]),
                bottom: t::length(values[2]),
                left: t::length(values[3]),
            }
        }
        let overlay_tracks = [Track::Fraction(1.0)];
        let columns = if self.display == Display::Overlay {
            &overlay_tracks[..]
        } else {
            &self.columns
        };
        let rows = if self.display == Display::Overlay {
            &overlay_tracks[..]
        } else {
            &self.rows
        };
        Ok(t::Style {
            display: match if self.hidden {
                Display::None
            } else {
                self.display
            } {
                Display::None => t::Display::None,
                Display::Grid | Display::Overlay => t::Display::Grid,
                _ => t::Display::Flex,
            },
            flex_direction: match (self.display == Display::Row, self.reverse) {
                (true, false) => t::FlexDirection::Row,
                (true, true) => t::FlexDirection::RowReverse,
                (false, false) => t::FlexDirection::Column,
                (false, true) => t::FlexDirection::ColumnReverse,
            },
            direction: if self.rtl {
                taffy::Direction::Rtl
            } else {
                taffy::Direction::Ltr
            },
            flex_wrap: if self.wrap_reverse {
                t::FlexWrap::WrapReverse
            } else if self.wrap {
                t::FlexWrap::Wrap
            } else {
                t::FlexWrap::NoWrap
            },
            size: t::Size {
                width: self.width.lower(),
                height: self.height.lower(),
            },
            min_size: t::Size {
                width: self.min_width.bound(),
                height: self.min_height.bound(),
            },
            max_size: t::Size {
                width: self.max_width.bound(),
                height: self.max_height.bound(),
            },
            flex_basis: self.basis.lower(),
            flex_grow: self.grow,
            flex_shrink: self.shrink,
            aspect_ratio: self.aspect,
            padding: edges(self.padding),
            border: edges(self.border),
            gap: t::Size {
                width: t::length(self.gap_x),
                height: t::length(self.gap_y),
            },
            align_items: self.align.lower(),
            align_self: self.align_self.map(Align::lower),
            justify_content: self.justify.lower(),
            justify_items: if self.display == Display::Overlay {
                match self.justify {
                    Justify::Center => t::AlignItems::CENTER,
                    Justify::End => t::AlignItems::END,
                    Justify::Stretch => t::AlignItems::STRETCH,
                    _ => t::AlignItems::START,
                }
            } else {
                Default::default()
            },
            align_content: self.content.lower(),
            grid_template_columns: columns.iter().map(|n| n.lower()).collect(),
            grid_template_rows: rows.iter().map(|n| n.lower()).collect(),
            grid_column: if self.stacked {
                taffy::geometry::Line {
                    start: t::line(1),
                    end: t::span(1),
                }
            } else {
                t::span(self.column_span)
            },
            grid_row: if self.stacked {
                taffy::geometry::Line {
                    start: t::line(1),
                    end: t::span(1),
                }
            } else {
                t::span(self.row_span)
            },
            overflow: taffy::geometry::Point {
                x: if self.scroll_x {
                    taffy::Overflow::Scroll
                } else {
                    taffy::Overflow::Visible
                },
                y: if self.scroll_y {
                    taffy::Overflow::Scroll
                } else {
                    taffy::Overflow::Visible
                },
            },
            ..Default::default()
        })
    }
}
