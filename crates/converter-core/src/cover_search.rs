//! "Change cover": query cleaning, source requests, response parsing, ranking and
//! bounded image loading shared by every client.
mod contract;
mod fetch;
mod images;
mod query;
mod ranking;
mod sources;

pub use contract::cover_search_json;

use serde::{Deserialize, Serialize};

/// Where a candidate cover comes from, in the order clients start the searches.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum CoverSource {
    Book,
    OpenLibrary,
    GoogleBooks,
    Itunes,
}

/// One cover a client can show. `thumbnail` and `image` are `https` URLs or
/// `book:<entry>` references, both loaded through the `image` action.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct CoverCandidate {
    pub id: String,
    pub source: CoverSource,
    #[serde(default)]
    pub title: String,
    #[serde(default)]
    pub author: String,
    pub thumbnail: String,
    pub image: String,
}
