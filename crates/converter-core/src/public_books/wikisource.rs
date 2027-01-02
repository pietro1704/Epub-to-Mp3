//! Whole works on the Portuguese Wikisource whose title or author matches the search.
use serde::Deserialize;
use url::Url;

use super::{fold, terms, Book, BookFile};

pub(super) const HOST: &str = "pt.wikisource.org";
const LIMIT: usize = 20;
/// Leaves out the pages listing the editions of a work, which export as an empty book, and
/// the subpages: the chapters of one book would fill the whole answer.
const NOT_A_WORK: &str = r#"-incategory:"!Listas de versões" -intitle:/\//"#;
const WORKS: &str = "0";
const WORKS_AND_AUTHORS: &str = "0|102";
const AUTHOR_NAMESPACE: u32 = 102;
const AUTHOR_PREFIX: &str = "Autor:";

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
struct Page {
    pageid: u32,
    #[serde(default)]
    ns: u32,
    title: String,
    /// The rank in the search; the pages themselves come in id order.
    index: u32,
    pageprops: Option<PageProps>,
    /// Every author the page names, in its header or anywhere else.
    #[serde(default)]
    links: Vec<Link>,
}

#[derive(Deserialize)]
struct PageProps {
    disambiguation: Option<String>,
}

#[derive(Deserialize)]
struct Link {
    title: String,
}

#[derive(Deserialize)]
struct Hit {
    pageid: u32,
    wordcount: u32,
    /// HTML of the matching text, which for a work is its header: `Helena por Machado de Assis`.
    #[serde(default)]
    snippet: String,
}

enum Found {
    Work(Book),
    Author(String),
}

/// The matching works, best first, with those of the best matching author where the search
/// ranks that author. Any failure leaves out what it hides: the other sources still answer.
pub(super) fn books(query: &str, fetch: &dyn Fn(&Url) -> Result<Vec<u8>, String>) -> Vec<Book> {
    let ask = |search: &str, namespaces| {
        search_url(search, namespaces)
            .and_then(|url| fetch(&url).ok())
            .and_then(|body| parse(&body))
            .unwrap_or_default()
    };
    let wanted = terms(query);
    let mut author_listed = false;
    let mut books = Vec::new();
    for found in ask(&title_search(query), WORKS_AND_AUTHORS) {
        match found {
            Found::Work(book) => books.push(book),
            Found::Author(name) => {
                // The site also matches similar words and former names of the page.
                let folded = fold(&name);
                if author_listed || !wanted.iter().all(|term| folded.contains(term.as_str())) {
                    continue;
                }
                author_listed = true;
                let works = ask(&author_search(&name), WORKS);
                books.extend(works.into_iter().filter_map(|work| match work {
                    Found::Work(book) if book.authors.contains(&name) => Some(book),
                    _ => None,
                }));
            }
        }
    }
    let mut seen = std::collections::HashSet::new();
    books.retain(|book| seen.insert(book.id));
    books.truncate(LIMIT);
    books
}

/// Words go out as typed: the site folds accents itself and knows old spellings.
/// Splitting on everything else keeps its search operators out of the query.
fn title_search(query: &str) -> String {
    query
        .split(|c: char| !c.is_alphanumeric())
        .filter(|word| !word.is_empty())
        .map(|word| format!("intitle:{word} "))
        .collect()
}

/// Works that link the author and have `por <author>` in their text, as the header does.
fn author_search(name: &str) -> String {
    let name = name.replace('"', " ");
    format!(r#"linksto:"{AUTHOR_PREFIX}{name}" "por {name}" "#)
}

fn search_url(search: &str, namespaces: &str) -> Option<Url> {
    let search = format!("{search}{NOT_A_WORK}");
    let limit = LIMIT.to_string();
    Url::parse_with_params(
        &format!("https://{HOST}/w/api.php"),
        [
            ("action", "query"),
            ("generator", "search"),
            ("gsrsearch", search.as_str()),
            ("gsrnamespace", namespaces),
            ("gsrlimit", limit.as_str()),
            ("prop", "pageprops|links"),
            ("ppprop", "disambiguation"),
            ("plnamespace", "102"),
            ("pllimit", "max"),
            ("list", "search"),
            ("srsearch", search.as_str()),
            ("srnamespace", namespaces),
            ("srlimit", limit.as_str()),
            ("srprop", "wordcount|snippet"),
            ("format", "json"),
            ("formatversion", "2"),
        ],
    )
    .ok()
}

fn parse(body: &[u8]) -> Option<Vec<Found>> {
    let answer: Answer = serde_json::from_slice(body).ok()?;
    let Some(Query { mut pages, search }) = answer.query else {
        return Some(Vec::new());
    };
    pages.sort_by_key(|page| page.index);
    Some(
        pages
            .into_iter()
            .filter_map(|page| {
                let hit = search.iter().find(|hit| hit.pageid == page.pageid);
                found(page, hit)
            })
            .collect(),
    )
}

fn found(page: Page, hit: Option<&Hit>) -> Option<Found> {
    if page.ns == AUTHOR_NAMESPACE {
        let name = page.title.strip_prefix(AUTHOR_PREFIX)?;
        return Some(Found::Author(name.to_owned()));
    }
    let lists_other_pages = page
        .pageprops
        .as_ref()
        .is_some_and(|props| props.disambiguation.is_some());
    // A page can show the pages of a scan that was replaced: it has no word, and exports
    // an empty book. A short count is normal: a long work keeps its text in subpages.
    let empty = hit.is_some_and(|hit| hit.wordcount == 0);
    if page.title.contains('/') || lists_other_pages || empty {
        return None;
    }
    let authors = hit.map_or_else(Vec::new, |hit| header_authors(&hit.snippet, &page.links));
    book(page, authors).map(Found::Work)
}

/// The linked authors that the header names right after `por`. Empty when the snippet does
/// not show them: a page also links its translator and the people it writes about.
fn header_authors(snippet: &str, links: &[Link]) -> Vec<String> {
    let text: String = snippet
        .split('<')
        .enumerate()
        .map(|(index, part)| match part.split_once('>') {
            Some((_, text)) if index > 0 => text,
            _ => part,
        })
        .collect();
    let mut text =
        quick_xml::escape::unescape(&text).map_or(text.clone(), |text| text.into_owned());
    // A snippet can start at `por`, hiding whether `traduzido` comes before it. With one
    // linked name there is no one else to confuse it with.
    if links.len() == 1 {
        text.insert(0, ' ');
    }
    let linked = |text: &str| {
        links
            .iter()
            .filter_map(|link| link.title.strip_prefix(AUTHOR_PREFIX))
            .filter(|name| text.starts_with(name))
            .max_by_key(|name| name.len())
            .map(str::to_owned)
    };
    for (position, por) in text.match_indices(" por ") {
        // `Victor Hugo, traduzido por Machado de Assis` names a translator.
        let (before, mut rest) = (&text[..position], &text[position + por.len()..]);
        let role = before.rsplit_once(',').map_or("", |(_, role)| role.trim());
        if !role.is_empty() && !role.contains(' ') {
            continue;
        }
        let mut authors = Vec::new();
        while let Some(author) = linked(rest) {
            rest = &rest[author.len()..];
            rest = rest.strip_prefix(" e ").unwrap_or(rest);
            rest = rest.strip_prefix(", ").unwrap_or(rest);
            authors.push(author);
        }
        if !authors.is_empty() {
            return authors;
        }
    }
    Vec::new()
}

fn book(page: Page, authors: Vec<String>) -> Option<Book> {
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
        authors,
        languages: vec!["pt".into()],
        files: vec![BookFile {
            format: "epub",
            url: epub.into(),
        }],
        source: source.into(),
    })
}

#[cfg(test)]
mod tests {
    use super::{header_authors, Link};

    #[test]
    fn the_header_names_the_authors_and_not_the_translator_or_the_subject() {
        let authors = |snippet: &str, names: &[&str]| {
            let links: Vec<Link> = names
                .iter()
                .map(|name| Link {
                    title: format!("Autor:{name}"),
                })
                .collect();
            header_authors(snippet, &links)
        };
        let (machado, hugo) = ("Machado de Assis", "Victor Hugo");
        assert_eq!(
            authors(
                r#"Os Trabalhadores do <span class="searchmatch">Mar</span> por Victor Hugo, traduzido por Machado de Assis 2232Os"#,
                &[machado, hugo]
            ),
            [hugo]
        );
        // An author without a page is not replaced by the translator who has one.
        assert!(authors(
            "Reflexos por Thu-Fu, traduzido por Machado de Assis 10710Reflexos",
            &[machado]
        )
        .is_empty());
        assert_eq!(
            authors(
                "O Mysterio por Eça de Queirós e Ramalho Ortigão 203839O",
                &["Eça de Queirós", "Ramalho Ortigão"]
            ),
            ["Eça de Queirós", "Ramalho Ortigão"]
        );
        assert_eq!(
            authors(
                "Dizede-m&#039;ora, filha, por santa María: por Nuno Fernandes Torneol 18828",
                &["Nuno Fernandes Torneol"]
            ),
            ["Nuno Fernandes Torneol"]
        );
        // A snippet cut at the header's `por` names its only author, or stays undecided.
        let cut = "por Machado de Assis 14428Ressurreição";
        assert_eq!(authors(cut, &[machado]), [machado]);
        assert!(authors(cut, &[machado, hugo]).is_empty());
        assert!(authors("José de Alencar: Iracema", &["José de Alencar"]).is_empty());
    }
}
