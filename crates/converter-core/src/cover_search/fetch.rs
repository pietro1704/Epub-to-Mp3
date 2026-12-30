//! HTTPS only, on the hosts the sources use, with bounded size and time.
use std::time::Duration;
use url::Url;

const USER_AGENT: &str = "BookCoverSearch/1.0";
const TIMEOUT: Duration = Duration::from_secs(15);
const MAX_REDIRECTS: usize = 5;
const HOSTS: [&str; 6] = [
    "openlibrary.org",
    "covers.openlibrary.org",
    "www.googleapis.com",
    "books.google.com",
    "books.googleusercontent.com",
    "itunes.apple.com",
];
/// Open Library covers redirect to the Internet Archive; Apple serves artwork from mzstatic.
const HOST_SUFFIXES: [&str; 2] = [".archive.org", ".mzstatic.com"];

/// Why a request gave no body; clients show a different message for each.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub(super) enum FetchError {
    Offline,
    Limited,
    Failed,
}

impl FetchError {
    pub(super) fn code(self) -> &'static str {
        match self {
            Self::Offline => "offline",
            Self::Limited => "limited",
            Self::Failed => "failed",
        }
    }
}

pub(super) fn is_allowed(url: &Url) -> bool {
    url.scheme() == "https"
        && url.username().is_empty()
        && url.password().is_none()
        && url.port().is_none()
        && url.host_str().is_some_and(|host| {
            HOSTS.contains(&host)
                || host == "archive.org"
                || HOST_SUFFIXES.iter().any(|suffix| host.ends_with(suffix))
        })
}

/// Blocking download of at most `limit` bytes. Clients call it off their UI thread.
pub(super) fn get(url: &Url, limit: u64) -> Result<Vec<u8>, FetchError> {
    if !is_allowed(url) {
        return Err(FetchError::Failed);
    }
    let runtime = tokio::runtime::Builder::new_current_thread()
        .enable_all()
        .build()
        .map_err(|_| FetchError::Failed)?;
    runtime.block_on(download(url.clone(), limit))
}

fn transport(error: reqwest::Error) -> FetchError {
    if error.is_connect() || error.is_timeout() {
        FetchError::Offline
    } else {
        FetchError::Failed
    }
}

async fn download(url: Url, limit: u64) -> Result<Vec<u8>, FetchError> {
    let redirects = reqwest::redirect::Policy::custom(|attempt| {
        if attempt.previous().len() <= MAX_REDIRECTS && is_allowed(attempt.url()) {
            attempt.follow()
        } else {
            attempt.error("redirect refused")
        }
    });
    let client = reqwest::Client::builder()
        .user_agent(USER_AGENT)
        .referer(false)
        .redirect(redirects)
        .timeout(TIMEOUT)
        .build()
        .map_err(|_| FetchError::Failed)?;
    let mut response = client.get(url).send().await.map_err(transport)?;
    match response.status().as_u16() {
        200 => {}
        403 | 429 => return Err(FetchError::Limited),
        _ => return Err(FetchError::Failed),
    }
    let mut body = Vec::new();
    while let Some(chunk) = response.chunk().await.map_err(transport)? {
        if (body.len() + chunk.len()) as u64 > limit {
            return Err(FetchError::Failed);
        }
        body.extend_from_slice(&chunk);
    }
    Ok(body)
}
