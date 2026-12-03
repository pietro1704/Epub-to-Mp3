use super::*;

/// Opens and parses an EPUB or text-layer PDF at a NUL-terminated UTF-8 path.
///
/// On failure, returns null and stores a thread-local error retrievable with
/// `converter_last_error`.
#[no_mangle]
pub unsafe extern "C" fn converter_session_open(path: *const c_char) -> *mut ConverterSession {
    ffi_guard("converter_session_open", std::ptr::null_mut(), || {
        open_session(path, |path, options, config| {
            EmbeddedConversionSession::open(path, options, config)
        })
    })
}

/// Like `converter_session_open`, for listening in a reader that shows one chapter per EPUB
/// file: metadata and conversion keep unnamed files as chapters of their own.
#[no_mangle]
pub unsafe extern "C" fn converter_session_open_per_file_v1(
    path: *const c_char,
) -> *mut ConverterSession {
    ffi_guard(
        "converter_session_open_per_file_v1",
        std::ptr::null_mut(),
        || {
            open_session(path, |path, options, config| {
                EmbeddedConversionSession::open_per_file(path, options, config)
            })
        },
    )
}

type OpenSession =
    fn(
        &Path,
        converter_core::embedded::EmbeddedConversionOptions,
        AppConfig,
    ) -> Result<EmbeddedConversionSession, converter_core::embedded::EmbeddedConversionError>;

unsafe fn open_session(path: *const c_char, open: OpenSession) -> *mut ConverterSession {
    clear_last_error();
    let path = match c_string(path, "path") {
        Ok(path) => path,
        Err(error) => return fail(error),
    };
    let config = AppConfig::from_paths(resolve_paths_from(
        HashMap::<String, String>::new(),
        std::env::temp_dir().join("converter-ffi"),
    ));
    match open(Path::new(&path), Default::default(), config) {
        Ok(session) => Box::into_raw(Box::new(ConverterSession {
            session,
            platform_tts: None,
        })),
        // The additive code lets clients explain an image-only PDF page.
        Err(error) => fail(error.message_with_code()),
    }
}

/// Returns metadata as an owned UTF-8 JSON string, or null for an invalid handle.
#[no_mangle]
pub unsafe extern "C" fn converter_session_metadata_json(
    handle: *const ConverterSession,
) -> *mut c_char {
    ffi_guard(
        "converter_session_metadata_json",
        std::ptr::null_mut(),
        || {
            clear_last_error();
            let session = match handle.as_ref() {
                Some(handle) => handle,
                None => return fail("invalid null session handle".to_owned()),
            };
            let metadata = metadata_json(
                session.session.metadata(),
                session.session.structure_verification(),
            );
            match CString::new(metadata) {
                Ok(value) => value.into_raw(),
                Err(error) => fail(format!("metadata contains an interior NUL byte: {error}")),
            }
        },
    )
}

/// Returns the chapter list without chapter text as an owned UTF-8 JSON string, or null for an
/// invalid handle: `{"title", "chapters": [{"index", "name", "sourcePath", "level",
/// "textChars"}]}`. Its size follows the chapter count, not the book's text.
#[no_mangle]
pub unsafe extern "C" fn converter_session_structure_json(
    handle: *const ConverterSession,
) -> *mut c_char {
    ffi_guard(
        "converter_session_structure_json",
        std::ptr::null_mut(),
        || {
            clear_last_error();
            let session = match handle.as_ref() {
                Some(handle) => handle,
                None => return fail("invalid null session handle".to_owned()),
            };
            let structure = session.session.structure();
            let value = json!({
                "title": structure.title,
                "chapters": structure.chapters.iter().map(|chapter| json!({
                    "index": chapter.index,
                    "name": chapter.name,
                    "sourcePath": chapter.source_path,
                    "level": chapter.level,
                    "textChars": chapter.text_chars,
                })).collect::<Vec<_>>(),
            });
            match CString::new(value.to_string()) {
                Ok(value) => value.into_raw(),
                Err(error) => fail(format!("structure contains an interior NUL byte: {error}")),
            }
        },
    )
}
