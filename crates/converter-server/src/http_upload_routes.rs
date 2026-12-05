//! Bounded upload ingestion and permitted local-source intake.
use super::http_input_paths::uuid;
use super::http_runtime_state::{AppState, LocalUpload, UploadResponse};
use axum::extract::ConnectInfo;
use axum::extract::Multipart;
use axum::extract::State;
use axum::http::{HeaderMap, StatusCode};
use axum::response::IntoResponse;
use axum::response::Response;
use axum::Json;
use std::ffi::OsStr;
use std::net::SocketAddr;
use std::path::Path;
use std::path::PathBuf;
use tokio::io::AsyncWriteExt;

/// Ceiling for one uploaded book, enforced while streaming to disk.
pub(super) const MAX_UPLOAD_BYTES: usize = 100 * 1024 * 1024;

/// Extra directories `/api/uploads/local` may read from, in `PATH` syntax.
/// The home directory is deliberately not a default root.
pub(super) const LOCAL_UPLOAD_ROOTS_VARIABLE: &str = "CONVERTER_LOCAL_UPLOAD_ROOTS";

/// Book formats the upload routes accept. Anything else, including comic archives
/// (CBZ/CBR) the converter cannot narrate, is refused.
const ACCEPTED_EXTENSIONS: &[&str] = &["epub", "pdf", "fb2", "docx", "mobi", "prc", "azw", "azw3"];

/// Leading bytes of the formats with a fixed signature: ZIP containers and PDF.
fn signature_matches(extension: &str, head: &[u8]) -> bool {
    match extension {
        "epub" | "docx" => head.starts_with(b"PK\x03\x04"),
        "pdf" => head.starts_with(b"%PDF"),
        _ => true,
    }
}

fn refusal(status: StatusCode, detail: &str) -> Response {
    (status, Json(serde_json::json!({ "detail": detail }))).into_response()
}

fn extension_of(path: &Path) -> Option<String> {
    path.extension()
        .and_then(|value| value.to_str())
        .map(str::to_ascii_lowercase)
}

/// Actionable refusal naming the rejected extension and the accepted ones.
fn unsupported_format(extension: Option<&str>) -> Response {
    let found = extension.map_or_else(
        || "a file without an extension".to_owned(),
        |ext| format!(".{ext}"),
    );
    let detail = format!(
        "Unsupported format: {found}. Choose a book in one of these formats: {}.",
        ACCEPTED_EXTENSIONS.join(", ")
    );
    (
        StatusCode::UNSUPPORTED_MEDIA_TYPE,
        Json(serde_json::json!({ "detail": detail })),
    )
        .into_response()
}

pub(super) async fn upload(State(state): State<AppState>, mut multipart: Multipart) -> Response {
    let Some(mut field) = (match multipart.next_field().await {
        Ok(field) => field,
        Err(_) => return StatusCode::BAD_REQUEST.into_response(),
    }) else {
        return StatusCode::BAD_REQUEST.into_response();
    };
    let filename = field
        .file_name()
        .map(Path::new)
        .and_then(|path| path.file_name())
        .and_then(|value| value.to_str())
        .filter(|value| !value.is_empty())
        .unwrap_or("source.epub")
        .to_owned();
    let extension = extension_of(Path::new(&filename));
    let Some(extension) = extension
        .as_deref()
        .filter(|ext| ACCEPTED_EXTENSIONS.contains(ext))
    else {
        return unsupported_format(extension.as_deref());
    };
    let id = uuid();
    let directory = state.config.paths.uploads_dir.join(&id);
    if tokio::fs::create_dir_all(&directory).await.is_err() {
        return StatusCode::INTERNAL_SERVER_ERROR.into_response();
    }
    // Stream to disk so concurrent uploads never hold whole books in memory.
    let outcome = store_field(&mut field, &directory.join(&filename), extension).await;
    if let Err(response) = outcome {
        let _ = tokio::fs::remove_dir_all(&directory).await;
        return response;
    }
    (
        StatusCode::OK,
        Json(UploadResponse {
            upload_id: id,
            file_name: filename,
            book_title: None,
            book_author: None,
            cover_url: None,
            cover_mime_type: None,
        }),
    )
        .into_response()
}

async fn store_field(
    field: &mut axum::extract::multipart::Field<'_>,
    destination: &Path,
    extension: &str,
) -> Result<(), Response> {
    let mut file = tokio::fs::File::create(destination)
        .await
        .map_err(|_| StatusCode::INTERNAL_SERVER_ERROR.into_response())?;
    let mut received = 0usize;
    let mut first = true;
    while let Some(chunk) = field
        .chunk()
        .await
        .map_err(|_| StatusCode::BAD_REQUEST.into_response())?
    {
        received += chunk.len();
        if received > MAX_UPLOAD_BYTES {
            return Err(refusal(
                StatusCode::PAYLOAD_TOO_LARGE,
                "The book is larger than the 100 MiB upload limit.",
            ));
        }
        if first && !signature_matches(extension, &chunk) {
            return Err(refusal(
                StatusCode::UNSUPPORTED_MEDIA_TYPE,
                &format!("The file content is not a valid .{extension} book."),
            ));
        }
        first = false;
        file.write_all(&chunk)
            .await
            .map_err(|_| StatusCode::INTERNAL_SERVER_ERROR.into_response())?;
    }
    file.flush()
        .await
        .map_err(|_| StatusCode::INTERNAL_SERVER_ERROR.into_response())
}

/// A reverse proxy on this host makes every remote client a loopback peer.
fn forwarded_by_proxy(headers: &HeaderMap) -> bool {
    [
        "forwarded",
        "x-forwarded-for",
        "x-forwarded-host",
        "x-real-ip",
    ]
    .iter()
    .any(|name| headers.contains_key(*name))
}

pub(super) async fn local_upload(
    ConnectInfo(peer): ConnectInfo<SocketAddr>,
    State(state): State<AppState>,
    headers: HeaderMap,
    Json(input): Json<LocalUpload>,
) -> Response {
    if !peer.ip().is_loopback() || forwarded_by_proxy(&headers) {
        return StatusCode::FORBIDDEN.into_response();
    }
    let raw_path = PathBuf::from(input.path);
    if !raw_path.is_absolute() {
        return StatusCode::BAD_REQUEST.into_response();
    }
    let Ok(source) = raw_path.canonicalize() else {
        return StatusCode::NOT_FOUND.into_response();
    };
    if !source.is_file() || !is_allowed_local_source(&source) {
        return StatusCode::FORBIDDEN.into_response();
    }
    let extension = extension_of(&source);
    if !extension
        .as_deref()
        .is_some_and(|ext| ACCEPTED_EXTENSIONS.contains(&ext))
    {
        return unsupported_format(extension.as_deref());
    }
    let filename = source
        .file_name()
        .and_then(|v| v.to_str())
        .unwrap_or("source.epub")
        .to_owned();
    let id = uuid();
    let directory = state.config.paths.uploads_dir.join(&id);
    if tokio::fs::create_dir_all(&directory).await.is_err()
        || tokio::fs::copy(&source, directory.join(&filename))
            .await
            .is_err()
    {
        return StatusCode::UNPROCESSABLE_ENTITY.into_response();
    }
    (
        StatusCode::OK,
        Json(UploadResponse {
            upload_id: id,
            file_name: filename,
            book_title: None,
            book_author: None,
            cover_url: None,
            cover_mime_type: None,
        }),
    )
        .into_response()
}

/// Directories a local source may live in: temporary directories, the working
/// directory, removable volumes and the operator's explicit extra roots.
pub(super) fn local_source_roots(cwd: Option<PathBuf>, extra: Option<&OsStr>) -> Vec<PathBuf> {
    let mut roots = vec![PathBuf::from("/tmp"), PathBuf::from("/private/tmp")];
    roots.extend(cwd);
    if Path::new("/var/folders").exists() {
        roots.push(PathBuf::from("/var/folders"));
    }
    if Path::new("/Volumes").exists() {
        roots.push(PathBuf::from("/Volumes"));
    }
    if let Some(extra) = extra {
        roots.extend(std::env::split_paths(extra).filter(|root| root.is_absolute()));
    }
    roots
}

pub(super) fn is_allowed_local_source(source: &Path) -> bool {
    let extra = std::env::var_os(LOCAL_UPLOAD_ROOTS_VARIABLE);
    local_source_roots(std::env::current_dir().ok(), extra.as_deref())
        .iter()
        .any(|root| source.starts_with(root))
}
