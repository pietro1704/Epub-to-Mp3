//! Whole works on the Portuguese Wikisource whose title matches the search.
use serde::Deserialize;
use url::Url;

use super::{Book, BookFile};

pub(super) const HOST: &str = "pt.wikisource.org";
const LIMIT: &str = "20";
/// Leaves out the pages listing the editions of a work, which export as an empty book, and
/// the subpages: the chapters of one book would fill the whole answer.
const NOT_A_WORK: &str = r#"-incategory:"!Listas de versões" -intitle:/\//"#;

#[derive(Deserialize)]
struct Answer {
    /// Missing when nothing matches.
    query: Option<Query>,
}

#[derive(Deserialize)]
struct Query {
    #[serde(default)]
    pages: Vec<Page>,
    /// The same search again, for what the site only says in this list.
    #[serde(default)]
    search: Vec<Hit>,
}

#[derive(Deserialize)]
struct Hit {
    pageid: u32,
    wordcount: u32,
}

#[derive(Deserialize)]
struct Page {
    pageid: u32,
    title: String,
    /// The rank in the search; the pages themselves come in id order.
    index: u32,
    pageprops: Option<PageProps>,
}

#[derive(Deserialize)]
struct PageProps {
    disambiguation: Option<String>,
}

/// The matching works, best first. Any failure is an empty list: the other sources still answer.
pub(super) fn books(query: &str, fetch: &dyn Fn(&Url) -> Result<Vec<u8>, String>) -> Vec<Book> {
    search_url(query)
        .and_then(|url| fetch(&url).ok())
        .and_then(|body| parse(&body))
        .unwrap_or_default()
}

/// Words go out as typed: the site folds accents itself and knows old spellings.
/// Splitting on everything else keeps its search operators out of the query.
fn search_url(query: &str) -> Option<Url> {
    let mut search: String = query
        .split(|c: char| !c.is_alphanumeric())
        .filter(|word| !word.is_empty())
        .map(|word| format!("intitle:{word} "))
        .collect();
    search.push_str(NOT_A_WORK);
    Url::parse_with_params(
        &format!("https://{HOST}/w/api.php"),
        [
            ("action", "query"),
            ("generator", "search"),
            ("gsrsearch", search.as_str()),
            ("gsrnamespace", "0"),
            ("gsrlimit", LIMIT),
            ("prop", "pageprops"),
            ("ppprop", "disambiguation"),
            ("list", "search"),
            ("srsearch", search.as_str()),
            ("srnamespace", "0"),
            ("srlimit", LIMIT),
            ("srprop", "wordcount"),
            ("format", "json"),
            ("formatversion", "2"),
        ],
    )
    .ok()
}

fn parse(body: &[u8]) -> Option<Vec<Book>> {
    let answer: Answer = serde_json::from_slice(body).ok()?;
    let Some(Query { mut pages, search }) = answer.query else {
        return Some(Vec::new());
    };
    pages.sort_by_key(|page| page.index);
    let mut seen = std::collections::HashSet::new();
    pages.retain(|page| {
        let lists_other_pages = page
            .pageprops
            .as_ref()
            .is_some_and(|props| props.disambiguation.is_some());
        // A page can show the pages of a scan that was replaced: it has no word, and exports
        // an empty book. A short count is normal: a long work keeps its text in subpages.
        let empty = search
            .iter()
            .any(|hit| hit.pageid == page.pageid && hit.wordcount == 0);
        !page.title.contains('/') && !lists_other_pages && !empty && seen.insert(page.pageid)
    });
    Some(pages.into_iter().filter_map(book).collect())
}

fn book(page: Page) -> Option<Book> {
    let name = page.title.replace(' ', "_");
    let epub = Url::parse_with_params(
        "https://ws-export.wmcloud.org/",
        [("format", "epub"), ("lang", "pt"), ("page", name.as_str())],
    )
    .ok()?;
    let mut source = Url::parse(&format!("https://{HOST}/wiki/")).ok()?;
    source.path_segments_mut().ok()?.pop_if_empty().push(&name);
    Some(Book {
        provider: "wikisource",
        id: page.pageid,
        title: page.title,
        // The search does not name the author; the exported EPUB does.
        authors: Vec::new(),
        languages: vec!["pt".into()],
        files: vec![BookFile {
            format: "epub",
            url: epub.into(),
        }],
        source: source.into(),
    })
}
