use super::*;
use tokio::io::{AsyncReadExt, AsyncWriteExt};
use tokio::net::TcpListener;

/// One-shot plain-HTTP fixture on loopback; returns its address. `respond`
/// receives the request line and produces the raw response bytes.
async fn fixture_server(respond: impl Fn(&str) -> Vec<u8> + Send + 'static) -> String {
    let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
    let address = listener.local_addr().unwrap();
    tokio::spawn(async move {
        while let Ok((mut stream, _)) = listener.accept().await {
            let mut buffer = [0u8; 2048];
            let read = stream.read(&mut buffer).await.unwrap_or(0);
            let request = String::from_utf8_lossy(&buffer[..read]).into_owned();
            let line = request.lines().next().unwrap_or_default().to_owned();
            let _ = stream.write_all(&respond(&line)).await;
            let _ = stream.shutdown().await;
        }
    });
    format!("http://{address}")
}

fn ok_response(body: &[u8]) -> Vec<u8> {
    let mut response = format!(
        "HTTP/1.1 200 OK\r\nContent-Length: {}\r\nConnection: close\r\n\r\n",
        body.len()
    )
    .into_bytes();
    response.extend_from_slice(body);
    response
}

fn digest_of(bytes: &[u8]) -> String {
    hex::encode(Sha256::digest(bytes))
}

#[tokio::test]
async fn a_body_within_the_limit_is_stored_and_verified() {
    let body = b"model bytes".to_vec();
    let base = fixture_server({
        let body = body.clone();
        move |_| ok_response(&body)
    })
    .await;
    let directory = tempfile::tempdir().unwrap();
    let destination = directory.path().join("model.part");

    let actual = download_verified(
        &download_client(),
        &format!("{base}/model"),
        &destination,
        &digest_of(&body),
        1024,
    )
    .await
    .unwrap();

    assert_eq!(actual, digest_of(&body));
    assert_eq!(std::fs::read(&destination).unwrap(), body);
}

#[tokio::test]
async fn a_declared_length_above_the_limit_is_refused_before_any_byte_is_stored() {
    let base = fixture_server(|_| {
        b"HTTP/1.1 200 OK\r\nContent-Length: 999999999\r\nConnection: close\r\n\r\nx".to_vec()
    })
    .await;
    let directory = tempfile::tempdir().unwrap();
    let destination = directory.path().join("model.part");

    let error = download_verified(
        &download_client(),
        &format!("{base}/m"),
        &destination,
        "00",
        1024,
    )
    .await
    .unwrap_err();

    assert!(
        matches!(error, ModelStoreError::DownloadTooLarge { limit: 1024 }),
        "{error}"
    );
    assert!(!destination.exists());
}

#[tokio::test]
async fn a_stream_that_outgrows_the_limit_is_cut_off_and_leaves_no_file() {
    // No Content-Length: the size is only known by counting what arrives.
    let base = fixture_server(|_| {
        let mut response = b"HTTP/1.1 200 OK\r\nConnection: close\r\n\r\n".to_vec();
        response.extend(std::iter::repeat_n(b'a', 256 * 1024));
        response
    })
    .await;
    let directory = tempfile::tempdir().unwrap();
    let destination = directory.path().join("model.part");

    let error = download_verified(
        &download_client(),
        &format!("{base}/m"),
        &destination,
        "00",
        4096,
    )
    .await
    .unwrap_err();

    assert!(
        matches!(error, ModelStoreError::DownloadTooLarge { limit: 4096 }),
        "{error}"
    );
    assert!(
        !destination.exists(),
        "a rejected download must leave no file"
    );
}

#[tokio::test]
async fn a_checksum_mismatch_still_removes_the_download() {
    let base = fixture_server(|_| ok_response(b"unexpected")).await;
    let directory = tempfile::tempdir().unwrap();
    let destination = directory.path().join("model.part");

    let error = download_verified(
        &download_client(),
        &format!("{base}/m"),
        &destination,
        "00",
        1024,
    )
    .await
    .unwrap_err();

    assert!(
        matches!(error, ModelStoreError::ChecksumMismatch { .. }),
        "{error}"
    );
    assert!(!destination.exists());
}

#[tokio::test]
async fn a_redirect_to_plain_http_is_not_followed() {
    let target = fixture_server(|_| ok_response(b"payload")).await;
    let base = fixture_server(move |_| {
        format!("HTTP/1.1 302 Found\r\nLocation: {target}/payload\r\nContent-Length: 0\r\nConnection: close\r\n\r\n")
            .into_bytes()
    })
    .await;
    let directory = tempfile::tempdir().unwrap();
    let destination = directory.path().join("model.part");

    let error = download_verified(
        &download_client(),
        &format!("{base}/m"),
        &destination,
        "00",
        1024,
    )
    .await
    .unwrap_err();

    assert!(matches!(error, ModelStoreError::Http(_)), "{error}");
    assert!(!destination.exists());
}

fn url(value: &str) -> Url {
    Url::parse(value).unwrap()
}

#[test]
fn redirects_stay_on_public_https_hosts_within_the_hop_limit() {
    assert!(check_redirect(&url("https://cdn.example.org/file"), 0).is_ok());
    assert!(check_redirect(&url("https://cdn.example.org/file"), MAX_REDIRECTS - 1).is_ok());
    for refused in [
        "http://cdn.example.org/file",
        "https://localhost/file",
        "https://models.localhost/file",
        "https://127.0.0.1/file",
        "https://10.1.2.3/file",
        "https://192.168.0.9/file",
        "https://169.254.169.254/latest",
        "https://[::1]/file",
        "https://[fd00::1]/file",
        "ftp://cdn.example.org/file",
    ] {
        assert!(check_redirect(&url(refused), 0).is_err(), "{refused}");
    }
    assert!(check_redirect(&url("https://cdn.example.org/file"), MAX_REDIRECTS).is_err());
}

#[test]
fn catalog_artifacts_are_capped_near_their_declared_size() {
    let model = crate::model_catalog::MODELS
        .iter()
        .find(|model| !model.artifacts.is_empty())
        .expect("catalog model with artifacts");
    let artifact = &model.artifacts[0];
    let limit = artifact_limit(model.id, artifact.name);
    assert!(limit >= artifact.bytes, "the real file must fit");
    assert!(limit <= artifact.bytes + artifact.bytes / 10 + MIN_SLACK_BYTES);
    assert_eq!(
        artifact_limit("not-in-catalog", "model.onnx"),
        UNLISTED_ARTIFACT_LIMIT
    );
}
