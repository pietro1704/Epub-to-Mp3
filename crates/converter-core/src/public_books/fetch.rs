//! Bounded HTTPS download of the catalog from Project Gutenberg only.
use std::time::Duration;

use url::Url;

const USER_AGENT: &str = "PublicBookSearch/1.0";
const CONNECT_TIMEOUT: Duration = Duration::from_secs(10);
/// The whole transfer, so a search always ends.
const TIMEOUT: Duration = Duration::from_secs(60);
const MAX_BYTES: usize = 20 * 1024 * 1024;

pub(super) fn get(url: &Url) -> Result<Vec<u8>, String> {
    tokio::runtime::Builder::new_current_thread()
        .enable_all()
        .build()
        .map_err(|error| error.to_string())?
        .block_on(download(url.clone()))
}

fn allowed(url: &Url) -> bool {
    url.scheme() == "https" && url.host_str() == Some("www.gutenberg.org")
}

async fn download(url: Url) -> Result<Vec<u8>, String> {
    let message = |error: reqwest::Error| error.to_string();
    let redirects = reqwest::redirect::Policy::custom(|attempt| {
        if attempt.previous().len() <= 3 && allowed(attempt.url()) {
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
        .timeout(TIMEOUT)
        .build()
        .map_err(message)?;
    let mut response = client.get(url).send().await.map_err(message)?;
    if response.status().as_u16() != 200 {
        return Err(format!("catalog returned {}", response.status()));
    }
    let mut body = Vec::new();
    while let Some(chunk) = response.chunk().await.map_err(message)? {
        if body.len() + chunk.len() > MAX_BYTES {
            return Err("catalog is too large".into());
        }
        body.extend_from_slice(&chunk);
    }
    Ok(body)
}
