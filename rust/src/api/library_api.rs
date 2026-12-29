//! The library of documents and groups, in one SQLite file. The rules for names and numbers are in
//! Dart (`GroupTree`); this only stores what they decide.
use crate::error::DocError;

/// Text recognized on one page. `json` also has the place of every line.
#[derive(Clone, Debug, PartialEq)]
pub struct LibraryText {
    pub page_id: String,
    pub full_text: String,
    pub json: String,
}

/// Who a document belongs to. Changes of names and numbers need nothing else of a document.
#[derive(Clone, Debug, PartialEq)]
pub struct LibraryPlace {
    pub id: String,
    pub name: String,
    pub group_id: Option<String>,
    pub number: Option<i32>,
    pub created_at: String,
    pub updated_at: String,
}

/// A whole document. `json` has the pages, without their recognized text. Where it says something
/// that `place` has too, `place` counts.
#[derive(Clone, Debug, PartialEq)]
pub struct LibraryDocument {
    pub place: LibraryPlace,
    pub json: String,
    pub texts: Vec<LibraryText>,
}

#[derive(Clone, Debug, PartialEq)]
pub struct LibraryGroup {
    pub id: String,
    pub json: String,
}

/// Everything that one action changes. It is saved as a whole or not at all.
#[derive(Clone, Debug, Default)]
pub struct LibraryChange {
    /// New documents, which go on top, and known ones, which stay where they are.
    pub documents: Vec<LibraryDocument>,
    /// Known documents that go on top.
    pub on_top: Vec<String>,
    /// Documents of which only the place changes.
    pub places: Vec<LibraryPlace>,
    pub removed: Vec<String>,
    /// All groups, or nothing when none of them changes.
    pub groups: Option<Vec<LibraryGroup>>,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum LibraryState {
    /// Nothing was ever saved here, so an older list may have to move in.
    Fresh,
    Ready,
    /// The file was damaged and the last backup took its place. It may lack the newest documents.
    Restored,
    /// The file was damaged and there was no usable backup, so it starts empty.
    Lost,
}

/// Opens the library at `path` and checks it. A damaged one is kept beside it under another name.
pub fn library_open(path: String) -> Result<LibraryState, DocError> {
    crate::library::store::open(&path)
}

/// Notes that the library is complete: what had to move in or be found again is saved.
pub fn library_finish(path: String) -> Result<(), DocError> {
    crate::library::store::finish(&path)
}

/// Closes the library. The next call opens it again.
pub fn library_close(path: String) {
    crate::library::store::close(&path)
}

/// Closes the library and deletes its files.
pub fn library_discard(path: String) -> Result<(), DocError> {
    crate::library::store::discard(&path)
}

/// Copies the library beside itself, unless the last copy is younger than `max_age_hours`.
/// Returns whether it made one.
pub fn library_back_up(path: String, max_age_hours: u32) -> Result<bool, DocError> {
    crate::library::store::back_up(&path, max_age_hours)
}

/// All documents, the newest first.
pub fn library_documents(path: String) -> Result<Vec<LibraryDocument>, DocError> {
    crate::library::store::documents(&path)
}

pub fn library_document(path: String, id: String) -> Result<Option<LibraryDocument>, DocError> {
    crate::library::store::document(&path, &id)
}

/// Like `library_documents`, but only who they belong to.
pub fn library_places(path: String) -> Result<Vec<LibraryPlace>, DocError> {
    crate::library::store::places(&path)
}

pub fn library_groups(path: String) -> Result<Vec<LibraryGroup>, DocError> {
    crate::library::store::groups(&path)
}

pub fn library_write(path: String, change: LibraryChange) -> Result<(), DocError> {
    crate::library::store::write(&path, &change)
}

/// Replaces all documents, all groups, or both.
pub fn library_replace(
    path: String,
    documents: Option<Vec<LibraryDocument>>,
    groups: Option<Vec<LibraryGroup>>,
) -> Result<(), DocError> {
    crate::library::store::replace(&path, documents.as_deref(), groups.as_deref())
}
