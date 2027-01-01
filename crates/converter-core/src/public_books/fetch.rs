//! Bounded HTTPS downloads from the hosts the search may ask, each within its own limits.
use std::time::Duration;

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

pub(super) fn get(url: &Url) -> Result<Vec<u8>, String> {
    let limits = [&CATALOG, &WIKISOURCE]
        .into_iter()
        .find(|limits| allowed(url, limits.host))
        .ok_or("address refused")?;
    get_within(url, limits)
}

pub(super) fn get_within(url: &Url, limits: &'static Limits) -> Result<Vec<u8>, String> {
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

async fn download(url: Url, limits: &'static Limits) -> Result<Vec<u8>, String> {
    let message = |error: reqwest::Error| error.to_string();
    let redirects = reqwest::redirect::Policy::custom(|attempt| {
        if attempt.previous().len() <= 3 && allowed(attempt.url(), limits.host) {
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
