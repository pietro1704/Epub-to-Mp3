//! Bounded HTTPS downloads from the hosts the search may ask, each within its own limits.
use std::cell::OnceCell;
use std::time::{Duration, Instant};

use url::Url;

const USER_AGENT: &str = "PublicBookSearch/1.0";
const CONNECT_TIMEOUT: Duration = Duration::from_secs(10);

pub(super) struct Limits {
    /// The only host asked, redirects included.
    pub(super) host: &'static str,
    /// The whole transfer, so a search always ends.
    pub(super) timeout: Duration,
    pub(super) max_bytes: usize,
}

impl Limits {
    /// The same limits with the time already spent taken off.
    pub(super) fn after(&self, spent: Duration) -> Result<Self, String> {
        let timeout = self.timeout.saturating_sub(spent);
        if timeout.is_zero() {
            return Err(format!("{} timed out", self.host));
        }
        Ok(Self { timeout, ..*self })
    }
}

static CATALOG: Limits = Limits {
    host: "www.gutenberg.org",
    timeout: Duration::from_secs(60),
    max_bytes: 20 * 1024 * 1024,
};
/// An optional source: a slow answer must not hold the catalog's results back.
static WIKISOURCE: Limits = Limits {
    host: super::wikisource::HOST,
    timeout: Duration::from_secs(10),
    max_bytes: 1024 * 1024,
};

/// The fetch of one search. Wikisource may be asked twice, and its timeout covers both, so the
/// second question never holds the catalog's results back longer than one could.
pub(super) fn for_one_search() -> impl Fn(&Url) -> Result<Vec<u8>, String> {
    let first_asked = OnceCell::new();
    move |url| {
        if !allowed(url, WIKISOURCE.host) {
            return get(url);
        }
        let spent = first_asked.get_or_init(Instant::now).elapsed();
        get_within(url, &WIKISOURCE.after(spent)?)
    }
}

pub(super) fn get(url: &Url) -> Result<Vec<u8>, String> {
    let limits = [&CATALOG, &WIKISOURCE]
        .into_iter()
        .find(|limits| allowed(url, limits.host))
        .ok_or("address refused")?;
    get_within(url, limits)
}

pub(super) fn get_within(url: &Url, limits: &Limits) -> Result<Vec<u8>, String> {
    let runtime = tokio::runtime::Builder::new_current_thread()
        .enable_all()
        .build()
        .map_err(|error| error.to_string())?;
    let body = runtime.block_on(download(url.clone(), limits));
    // A name lookup still running would otherwise hold the answer past the timeout.
    runtime.shutdown_background();
    body
}

fn allowed(url: &Url, host: &str) -> bool {
    url.scheme() == "https" && url.host_str() == Some(host)
}

async fn download(url: Url, limits: &Limits) -> Result<Vec<u8>, String> {
    let message = |error: reqwest::Error| error.to_string();
    let host = limits.host;
    let redirects = reqwest::redirect::Policy::custom(|attempt| {
        if attempt.previous().len() <= 3 && allowed(attempt.url(), host) {
            attempt.follow()
        } else {
            attempt.error("redirect refused")
        }
    });
    let client = reqwest::Client::builder()
        .user_agent(USER_AGENT)
        .referer(false)
        .redirect(redirects)
        .connect_timeout(CONNECT_TIMEOUT)
        .timeout(limits.timeout)
        .build()
        .map_err(message)?;
    let mut response = client.get(url).send().await.map_err(message)?;
    if response.status().as_u16() != 200 {
        return Err(format!("{} returned {}", limits.host, response.status()));
    }
    let mut body = Vec::new();
    while let Some(chunk) = response.chunk().await.map_err(message)? {
        if body.len() + chunk.len() > limits.max_bytes {
            return Err("answer is too large".into());
        }
        body.extend_from_slice(&chunk);
    }
    Ok(body)
}
