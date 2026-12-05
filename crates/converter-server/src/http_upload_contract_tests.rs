use super::*;
use crate::http_runtime_state::LocalUpload;
use crate::http_upload_routes::local_upload;
use axum::extract::ConnectInfo;
use axum::Json;

async fn upload_local_file(state: AppState, path: &std::path::Path) -> (StatusCode, String) {
    let response = local_upload(
        ConnectInfo(SocketAddr::from(([127, 0, 0, 1], 0))),
        State(state),
        axum::http::HeaderMap::new(),
        Json(LocalUpload {
            path: path.to_string_lossy().into_owned(),
        }),
    )
    .await;
    let status = response.status();
    let body = axum::body::to_bytes(response.into_body(), usize::MAX)
        .await
        .unwrap();
    (status, String::from_utf8_lossy(&body).into_owned())
}

fn uploads_are_empty(state: &AppState) -> bool {
    std::fs::read_dir(&state.config.paths.uploads_dir)
        .map(|mut entries| entries.next().is_none())
        .unwrap_or(true)
}

#[tokio::test]
async fn local_comic_archives_are_rejected_as_an_unsupported_format() {
    let root = TestRoot::new();
    let state = root.state();
    for name in ["comic.cbz", "comic.cbr", "COMIC.CBZ"] {
        let source = root.0.join(name);
        std::fs::write(&source, b"PK comic fixture").unwrap();
        let (status, body) = upload_local_file(state.clone(), &source).await;
        assert_eq!(status, StatusCode::UNSUPPORTED_MEDIA_TYPE, "{name}: {body}");
        assert!(body.contains("Unsupported format"), "{name}: {body}");
        assert!(
            body.contains("epub"),
            "{name} must list what is accepted: {body}"
        );
        assert!(uploads_are_empty(&state), "{name} must not be stored");
    }
}

#[tokio::test]
async fn local_epub_upload_is_still_accepted() {
    let root = TestRoot::new();
    let state = root.state();
    let source = root.0.join("book.epub");
    std::fs::write(&source, b"epub fixture").unwrap();
    let (status, body) = upload_local_file(state, &source).await;
    assert_eq!(status, StatusCode::OK, "{body}");
}

#[tokio::test]
async fn multipart_comic_archives_are_rejected_as_an_unsupported_format() {
    let root = TestRoot::new();
    let state = root.state();
    for name in ["comic.cbz", "comic.cbr"] {
        let boundary = "contract-boundary";
        let body = format!(
            "--{boundary}\r\nContent-Disposition: form-data; name=\"file\"; filename=\"{name}\"\r\nContent-Type: application/octet-stream\r\n\r\nPK comic fixture\r\n--{boundary}--\r\n"
        );
        let request = format!(
            "POST /api/uploads HTTP/1.1\r\nHost: localhost\r\nContent-Type: multipart/form-data; boundary={boundary}\r\nContent-Length: {}\r\nConnection: close\r\n\r\n{body}",
            body.len()
        );
        let response = http_fixture_request(state.config.clone(), request.as_bytes()).await;
        assert!(response.starts_with("HTTP/1.1 415"), "{name}: {response}");
        assert!(
            response.contains("Unsupported format"),
            "{name}: {response}"
        );
        assert!(uploads_are_empty(&state), "{name} must not be stored");
    }
}

fn multipart(name: &str, content: &[u8]) -> Vec<u8> {
    let boundary = "contract-boundary";
    let mut body = format!(
        "--{boundary}\r\nContent-Disposition: form-data; name=\"file\"; filename=\"{name}\"\r\nContent-Type: application/octet-stream\r\n\r\n"
    )
    .into_bytes();
    body.extend_from_slice(content);
    body.extend_from_slice(format!("\r\n--{boundary}--\r\n").as_bytes());
    let mut request = format!(
        "POST /api/uploads HTTP/1.1\r\nHost: localhost\r\nContent-Type: multipart/form-data; boundary={boundary}\r\nContent-Length: {}\r\nConnection: close\r\n\r\n",
        body.len()
    )
    .into_bytes();
    request.extend_from_slice(&body);
    request
}

#[tokio::test]
async fn multipart_files_outside_the_book_formats_are_rejected() {
    let root = TestRoot::new();
    let state = root.state();
    for name in [
        "page.html",
        "script.js",
        "archive.zip",
        "README",
        "image.svg",
    ] {
        let response =
            http_fixture_request(state.config.clone(), &multipart(name, b"<html></html>")).await;
        assert!(response.starts_with("HTTP/1.1 415"), "{name}: {response}");
        assert!(uploads_are_empty(&state), "{name} must not be stored");
    }
}

#[tokio::test]
async fn multipart_books_whose_content_is_not_their_format_are_rejected() {
    let root = TestRoot::new();
    let state = root.state();
    for name in ["fake.epub", "fake.pdf", "fake.docx"] {
        let response =
            http_fixture_request(state.config.clone(), &multipart(name, b"<html>not a book")).await;
        assert!(response.starts_with("HTTP/1.1 415"), "{name}: {response}");
        assert!(uploads_are_empty(&state), "{name} must not be stored");
    }
}

#[tokio::test]
async fn multipart_epub_and_pdf_uploads_are_stored_by_streaming() {
    let root = TestRoot::new();
    let state = root.state();
    for (name, content) in [
        ("book.epub", b"PK\x03\x04 zip".as_slice()),
        ("book.pdf", b"%PDF-1.7 x"),
    ] {
        let response = http_fixture_request(state.config.clone(), &multipart(name, content)).await;
        assert!(response.starts_with("HTTP/1.1 200"), "{name}: {response}");
    }
    let stored: Vec<_> = std::fs::read_dir(&state.config.paths.uploads_dir)
        .unwrap()
        .flatten()
        .map(|entry| {
            std::fs::read_dir(entry.path())
                .unwrap()
                .next()
                .unwrap()
                .unwrap()
                .file_name()
        })
        .collect();
    assert_eq!(stored.len(), 2, "{stored:?}");
}

#[tokio::test]
async fn local_upload_refuses_the_home_directory_unless_a_root_is_configured() {
    let root = TestRoot::new();
    let state = root.state();
    let Some(home) = std::env::var_os("HOME") else {
        return;
    };
    let directory = std::path::Path::new(&home).join(format!("converter-sec-{}", uuid()));
    std::fs::create_dir_all(&directory).unwrap();
    let source = directory.join("book.epub");
    std::fs::write(&source, b"PK\x03\x04").unwrap();
    let (status, body) = upload_local_file(state, &source).await;
    std::fs::remove_dir_all(&directory).unwrap();
    assert_eq!(status, StatusCode::FORBIDDEN, "{body}");
}

#[tokio::test]
async fn local_upload_refuses_requests_relayed_by_a_proxy() {
    let root = TestRoot::new();
    let state = root.state();
    let source = root.0.join("book.epub");
    std::fs::write(&source, b"PK\x03\x04").unwrap();
    for header in [
        "x-forwarded-for",
        "forwarded",
        "x-real-ip",
        "x-forwarded-host",
    ] {
        let mut headers = axum::http::HeaderMap::new();
        headers.insert(header, "203.0.113.9".parse().unwrap());
        let response = local_upload(
            ConnectInfo(SocketAddr::from(([127, 0, 0, 1], 0))),
            State(state.clone()),
            headers,
            Json(LocalUpload {
                path: source.to_string_lossy().into_owned(),
            }),
        )
        .await;
        assert_eq!(response.status(), StatusCode::FORBIDDEN, "{header}");
    }
}
