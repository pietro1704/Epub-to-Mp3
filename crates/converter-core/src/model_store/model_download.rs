//! Bounded, verified download of one model artifact.
//!
//! A catalog URL is pinned to a revision and a SHA-256, but the checksum can only
//! be compared once the whole body has arrived. Without a ceiling a compromised or
//! redirecting host could stream data until the disk is full, so the byte count is
//! enforced while streaming and redirects are restricted to bounded HTTPS hops.
use super::ModelStoreError;
use sha2::{Digest, Sha256};
use std::path::Path;
use tokio::io::AsyncWriteExt;
use url::{Host, Url};

/// Redirect hops a download may follow (Hugging Face needs one or two).
const MAX_REDIRECTS: usize = 5;
/// Ceiling for an artifact the catalog does not size, such as a custom CLI manifest.
pub(super) const UNLISTED_ARTIFACT_LIMIT: u64 = 1 << 30;
/// Catalog sizes may drift slightly from the served file; allow the larger of
/// 4 MiB and 10 % before treating the body as hostile.
const MIN_SLACK_BYTES: u64 = 4 << 20;

/// Largest body accepted for an artifact the catalog declares at `declared_bytes`.
pub(super) fn limit_for_declared_bytes(declared_bytes: u64) -> u64 {
    declared_bytes.saturating_add((declared_bytes / 10).max(MIN_SLACK_BYTES))
}

/// Largest body accepted for `artifact` of the catalog model `model_id`.
pub(super) fn artifact_limit(model_id: &str, artifact: &str) -> u64 {
    crate::model_catalog::model_by_id(model_id)
        .and_then(|model| model.artifacts.iter().find(|item| item.name == artifact))
        .filter(|item| item.bytes > 0)
        .map_or(UNLISTED_ARTIFACT_LIMIT, |item| {
            limit_for_declared_bytes(item.bytes)
        })
}

/// Why a redirect target is refused, or `Ok` when the hop may be followed.
pub(super) fn check_redirect(target: &Url, hops_so_far: usize) -> Result<(), String> {
    if hops_so_far >= MAX_REDIRECTS {
        return Err(format!("more than {MAX_REDIRECTS} redirects"));
    }
    if target.scheme() != "https" {
        return Err(format!("redirect to a non-HTTPS URL ({})", target.scheme()));
    }
    let local = match target.host() {
        None => true,
        Some(Host::Domain(name)) => {
            let name = name.to_ascii_lowercase();
            name == "localhost" || name.ends_with(".localhost")
        }
        Some(Host::Ipv4(address)) => {
            address.is_loopback()
                || address.is_private()
                || address.is_link_local()
                || address.is_unspecified()
        }
        Some(Host::Ipv6(address)) => {
            address.is_loopback()
                || address.is_unspecified()
                || (address.segments()[0] & 0xfe00) == 0xfc00
                || (address.segments()[0] & 0xffc0) == 0xfe80
        }
    };
    if local {
        return Err("redirect to a local or private address".into());
    }
    Ok(())
}

pub(super) fn download_client() -> reqwest::Client {
    reqwest::Client::builder()
        .redirect(reqwest::redirect::Policy::custom(
            |attempt| match check_redirect(attempt.url(), attempt.previous().len()) {
                Ok(()) => attempt.follow(),
                Err(reason) => attempt.error(reason),
            },
        ))
        .build()
        // Only a TLS backend that cannot start fails here; never fall back to
        // a client with the default redirect policy.
        .expect("model download client configuration")
}

/// Stream `url` into `destination`, refuse more than `max_bytes`, and return the
/// SHA-256 once it matches `expected_sha256`. A rejected download leaves no file.
pub(super) async fn download_verified(
    client: &reqwest::Client,
    url: &str,
    destination: &Path,
    expected_sha256: &str,
    max_bytes: u64,
) -> Result<String, ModelStoreError> {
    let result = stream_to_file(client, url, destination, max_bytes).await;
    let actual = match result {
        Ok(actual) if actual == expected_sha256 => return Ok(actual),
        Ok(actual) => Err(ModelStoreError::ChecksumMismatch {
            expected: expected_sha256.to_owned(),
            actual,
        }),
        Err(error) => Err(error),
    };
    let _ = tokio::fs::remove_file(destination).await;
    actual
}

async fn stream_to_file(
    client: &reqwest::Client,
    url: &str,
    destination: &Path,
    max_bytes: u64,
) -> Result<String, ModelStoreError> {
    let mut response = client.get(url).send().await?.error_for_status()?;
    if response
        .content_length()
        .is_some_and(|declared| declared > max_bytes)
    {
        return Err(ModelStoreError::DownloadTooLarge { limit: max_bytes });
    }
    let mut file = tokio::fs::File::create(destination).await?;
    let mut digest = Sha256::new();
    let mut received = 0u64;
    while let Some(chunk) = response.chunk().await? {
        received += chunk.len() as u64;
        if received > max_bytes {
            return Err(ModelStoreError::DownloadTooLarge { limit: max_bytes });
        }
        digest.update(&chunk);
        file.write_all(&chunk).await?;
    }
    file.flush().await?;
    Ok(hex::encode(digest.finalize()))
}

#[cfg(test)]
#[path = "model_download_contract_tests.rs"]
mod tests;
