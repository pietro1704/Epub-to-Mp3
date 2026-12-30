use super::*;
use std::{ffi::CString, ptr};
#[path = "../../converter-core/tests/support/epub_fixture.rs"]
mod epub_fixture;

include!("ffi_tests/platform_and_options_contract_tests.rs");
include!("ffi_tests/conversion_fixtures.rs");
include!("ffi_tests/control_and_streaming_contract_tests.rs");
include!("ffi_tests/typed_options_contract_tests.rs");
include!("ffi_tests/recovery_policy_contract_tests.rs");
include!("ffi_tests/recovery_identity_contract_tests.rs");
include!("ffi_tests/recovery_tamper_contract_tests.rs");
include!("ffi_tests/cached_control_contract_tests.rs");
include!("ffi_tests/session_catalog_contract_tests.rs");
include!("ffi_tests/language_model_contract_tests.rs");
include!("ffi_tests/model_install_operation_contract_tests.rs");
include!("ffi_tests/listening_contract_tests.rs");
include!("ffi_tests/installed_piper_session_tests.rs");
include!("ffi_tests/panic_boundary_contract_tests.rs");
include!("ffi_tests/library_metadata_contract_tests.rs");
include!("ffi_tests/chapter_names_contract_tests.rs");
include!("ffi_tests/reader_book_contract_tests.rs");
include!("ffi_tests/reader_scroll_contract_tests.rs");
include!("ffi_tests/library_order_contract_tests.rs");
include!("ffi_tests/reading_position_contract_tests.rs");
include!("ffi_tests/playback_resume_contract_tests.rs");
include!("ffi_tests/resume_rewind_contract_tests.rs");
include!("ffi_tests/chapter_duration_contract_tests.rs");
include!("ffi_tests/chapter_range_contract_tests.rs");
include!("ffi_tests/sentence_spans_contract_tests.rs");
include!("ffi_tests/pdf_ocr_pages_contract_tests.rs");
include!("ffi_tests/export_contract_tests.rs");
include!("ffi_tests/chapter_footnotes_contract_tests.rs");
include!("ffi_tests/opening_toc_contract_tests.rs");
include!("ffi_tests/per_file_conversion_contract_tests.rs");
include!("ffi_tests/toc_contract_tests.rs");
include!("ffi_tests/error_code_contract_tests.rs");
include!("ffi_tests/session_structure_contract_tests.rs");

#[path = "ffi_tests/pdf_contract_tests.rs"]
mod pdf_contract_tests;

#[path = "ffi_tests/cover_search_contract_tests.rs"]
mod cover_search_contract_tests;
#[path = "ffi_tests/public_books_contract_tests.rs"]
mod public_books_contract_tests;
