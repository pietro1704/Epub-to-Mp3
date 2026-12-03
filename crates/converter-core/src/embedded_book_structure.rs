//! The chapter list of an open session without chapter text: what a client needs to choose a
//! range, show titles or size progress, at a cost bounded by the chapter count.
use crate::epub::Book;

/// The listed chapters of a session, in source order.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct EmbeddedBookStructure {
    pub title: String,
    pub chapters: Vec<EmbeddedChapterStructure>,
}

/// One chapter's identity, title, depth and length; its text stays in the session.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct EmbeddedChapterStructure {
    pub index: String,
    pub name: String,
    pub source_path: String,
    pub level: u32,
    pub text_chars: usize,
}

pub(super) fn structure_from_book(book: &Book) -> EmbeddedBookStructure {
    EmbeddedBookStructure {
        title: book.title.clone(),
        chapters: book
            .chapters
            .iter()
            .map(|chapter| EmbeddedChapterStructure {
                index: chapter.index.clone(),
                name: chapter.name.clone(),
                source_path: chapter.source_path.clone(),
                level: chapter.level,
                text_chars: chapter.text.chars().count(),
            })
            .collect(),
    }
}
