//! Platform-free retained presentation. Platform views and text shaping stay in
//! adapters; layout algorithms and their caches live here.
pub mod layout;
mod measurement;
pub mod mount;
pub mod presentation;
pub mod resolve;
pub mod session;
pub mod style;
pub mod testing;
pub mod tree;
pub mod viewport;

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct PresentationError(pub String);
impl std::fmt::Display for PresentationError {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        self.0.fmt(f)
    }
}
impl std::error::Error for PresentationError {}
impl From<taffy::TaffyError> for PresentationError {
    fn from(error: taffy::TaffyError) -> Self {
        Self(error.to_string())
    }
}
pub type Result<T> = std::result::Result<T, PresentationError>;
