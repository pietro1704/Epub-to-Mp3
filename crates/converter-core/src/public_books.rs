//! Public-domain book search shared by every client, over Project Gutenberg's official
//! catalog file (their robot policy asks programs to use it instead of the website) and,
//! for Portuguese, the titles and authors of pt.wikisource.org.
mod catalog;
mod fetch;
#[cfg(test)]
mod tests;
mod wikisource;
#[cfg(test)]
mod wikisource_tests;

use std::path::Path;

use serde::{Deserialize, Serialize};
use url::Url;

const PAGE_SIZE: usize = 32;

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct Request {
    query: String,
    /// `all` or a catalog language code such as `pt`, `en` or `fr`.
    #[serde(default = "any_language")]
    language: String,
    #[serde(default = "first_page")]
    page: usize,
    cache_dir: String,
    /// Leaves the live Wikisource search out, so a cached catalog answers without the network.
    #[serde(default)]
    catalog_only: bool,
}

fn first_page() -> usize {
    1
}

fn any_language() -> String {
    "all".into()
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
struct Reply {
    state: State,
    books: Vec<Book>,
    has_more: bool,
}

#[derive(Serialize, PartialEq)]
#[serde(rename_all = "camelCase")]
enum State {
    Results,
    NoResults,
    /// The catalog could not be fetched; `books` are the verified editions and the Wikisource
    /// works that match.
    CatalogUnavailable,
    Failed,
}

#[derive(Clone, Serialize)]
struct Book {
    provider: &'static str,
    id: u32,
    title: String,
    authors: Vec<String>,
    languages: Vec<String>,
    files: Vec<BookFile>,
    source: String,
}

#[derive(Clone, Serialize)]
struct BookFile {
    format: &'static str,
    url: String,
}

impl Book {
    fn gutenberg(
        id: u32,
        title: String,
        authors: Vec<String>,
        languages: Vec<String>,
        epub: String,
    ) -> Self {
        Self {
            provider: "gutenberg",
            id,
            title,
            authors,
            languages,
            files: vec![BookFile {
                format: "epub",
                url: epub,
            }],
            source: format!("https://www.gutenberg.org/ebooks/{id}"),
        }
    }
}

/// Answers one `{query, language, page, cacheDir}` request. Blocks on the network when the
/// cached catalog is missing or old and on a Portuguese search, so clients call it off their UI thread.
pub fn public_books_json(request: &str) -> Result<String, String> {
    search_json(request, &fetch::for_one_search())
}

fn search_json(
    request: &str,
    fetch: &dyn Fn(&Url) -> Result<Vec<u8>, String>,
) -> Result<String, String> {
    let request: Request = serde_json::from_str(request)
        .map_err(|error| format!("invalid public book request: {error}"))?;
    serde_json::to_string(&search(&request, fetch)).map_err(|error| error.to_string())
}

fn search(request: &Request, fetch: &dyn Fn(&Url) -> Result<Vec<u8>, String>) -> Reply {
    let terms = terms(&request.query);
    let reply = |state, books, has_more| Reply {
        state,
        books,
        has_more,
    };
    if terms.is_empty() {
        return reply(State::NoResults, Vec::new(), false);
    }
    let wanted = |book: &Book| {
        (request.language == "all" || book.languages.contains(&request.language)) && {
            let searchable = fold(&format!("{} {}", book.title, book.authors.join(" ")));
            terms.iter().all(|term| searchable.contains(term.as_str()))
        }
    };
    let mut books: Vec<Book> = if request.page == 1 {
        brazilian_editions()
            .into_iter()
            .filter(|b| wanted(b))
            .collect()
    } else {
        Vec::new()
    };
    if request.page == 1 && !request.catalog_only && matches!(&*request.language, "all" | "pt") {
        books.extend(wikisource::books(&request.query, fetch));
    }
    match catalog::load(Path::new(&request.cache_dir), fetch) {
        Ok(csv) => {
            let mut found = catalog::books(&csv, &wanted);
            found.sort_by_cached_key(|book| {
                let title = fold(&book.title);
                let authors = fold(&book.authors.join(" "));
                let whole = |text: &str| terms.iter().all(|term| text.contains(term.as_str()));
                (!(whole(&title) || whole(&authors)), book.id)
            });
            let start = request.page.saturating_sub(1).saturating_mul(PAGE_SIZE);
            let has_more = found.len() > start.saturating_add(PAGE_SIZE);
            books.extend(found.into_iter().skip(start).take(PAGE_SIZE));
            let state = if books.is_empty() {
                State::NoResults
            } else {
                State::Results
            };
            reply(state, books, has_more)
        }
        Err(_) => {
            if request.page == 1 {
                books.extend(reviewed_editions().into_iter().filter(|b| wanted(b)));
            }
            let state = if books.is_empty() {
                State::Failed
            } else {
                State::CatalogUnavailable
            };
            reply(state, books, false)
        }
    }
}

/// Lowercase without accents, and with the spelling differences between a printed old
/// edition and today's removed: `Posthumas` and `póstumas`, `Braz` and `Brás`, `Pharmacia`
/// and `farmácia` fold to the same text.
fn fold(text: &str) -> String {
    use unicode_normalization::{char::is_combining_mark, UnicodeNormalization};
    let mut folded = String::with_capacity(text.len());
    for letter in text
        .nfd()
        .filter(|c| !is_combining_mark(*c))
        .flat_map(char::to_lowercase)
    {
        let last = folded.chars().next_back();
        match (last, letter) {
            (Some('p'), 'h') => {
                folded.pop();
                folded.push('f');
            }
            (Some('t' | 'r'), 'h') => {}
            (Some(last), letter) if last == letter && letter.is_alphabetic() => {}
            (_, 'y') => folded.push('i'),
            (_, 'z') => folded.push('s'),
            _ => folded.push(letter),
        }
    }
    folded
}

fn terms(query: &str) -> Vec<String> {
    fold(query)
        .split(|c: char| !c.is_alphanumeric())
        .filter(|term| !term.is_empty())
        .map(str::to_owned)
        .collect()
}

/// Curated editions that are not in Gutenberg's catalog.
fn brazilian_editions() -> Vec<Book> {
    let edition = |provider, id, files: &[(&'static str, &str)], source: &str| Book {
        provider,
        id,
        title: "Dom Casmurro".into(),
        authors: vec!["Machado de Assis".into()],
        languages: vec!["pt".into()],
        files: files
            .iter()
            .map(|(format, url)| BookFile {
                format,
                url: (*url).into(),
            })
            .collect(),
        source: source.into(),
    };
    vec![
        edition(
            "brasiliana",
            4828,
            &[(
                "pdf",
                "https://digital.bbm.usp.br/bitstream/bbm/4828/1/002038_COMPLETO.pdf",
            )],
            "https://digital.bbm.usp.br/handle/bbm/4828",
        ),
        edition(
            "camara",
            28739,
            &[
                (
                    "epub",
                    "https://bd-rest.camara.leg.br/server/api/core/bitstreams/2b30f5a5-5e5f-49fd-9db7-f4a6c31c457f/content",
                ),
                (
                    "pdf",
                    "https://bd-rest.camara.leg.br/server/api/core/bitstreams/8835c1ee-9566-4465-bc91-ce7003a6d4de/content",
                ),
            ],
            "https://livraria.camara.leg.br/produto/dom-casmurro/",
        ),
    ]
}

/// Verified Gutenberg editions offered while the catalog is unreachable.
fn reviewed_editions() -> Vec<Book> {
    [
        (
            57001,
            "Papeis Avulsos",
            "Machado de Assis",
            "pt",
            "pg57001-images-3",
        ),
        (
            11,
            "Alice's Adventures in Wonderland",
            "Lewis Carroll",
            "en",
            "pg11-images-3",
        ),
        (1342, "Pride and Prejudice", "Jane Austen", "en", "pg1342"),
        (
            76,
            "Adventures of Huckleberry Finn",
            "Mark Twain",
            "en",
            "pg76",
        ),
    ]
    .into_iter()
    .map(|(id, title, author, language, file)| {
        Book::gutenberg(
            id,
            title.into(),
            vec![author.into()],
            vec![language.into()],
            format!("https://gutenberg.pglaf.org/cache/epub/{id}/{file}.epub"),
        )
    })
    .collect()
}
