use std::io::{BufReader, Cursor};

use std::path::Path;

use converter_core::epub::{parse_epub, Book};
use converter_core::ingestion::pdf_text::PdfTextIngestion;
use converter_core::ocr_pages::OcrPages;
use serde_json::json;
use wasm_bindgen::prelude::*;
mod piper_marks;
mod piper_text;
mod reader;
mod session;
mod shared_rules;
pub use piper_marks::piper_sentence_marks_json_v1;
pub use piper_text::{piper_lead_space_ids_json_v1, piper_phonemizer_text_v1};

#[wasm_bindgen]
pub fn narration_text_json_v1(request_json: &str) -> Result<String, JsValue> {
    converter_core::punctuation_narration::narration_text_json(request_json)
        .map_err(|error| JsValue::from_str(&error.to_string()))
}
pub use reader::{
    reader_audio_pages_json_v1, reader_chapter_json_v1, reader_inspect_epub_json_v1,
    reader_scroll_plan_json_v1,
};
pub use session::ConversionSession;

#[wasm_bindgen]
pub fn tts_catalog_json_v2() -> String {
    converter_core::tts_session::catalog_json()
}

/// Base languages with at least one catalog model on `platform`
/// (`converter_tts_catalog_languages_json_v1`); `android_api` is 0 elsewhere.
#[wasm_bindgen]
pub fn tts_catalog_languages_json_v1(platform: &str, android_api: u32) -> Result<String, JsValue> {
    let platform = match platform.to_ascii_lowercase().as_str() {
        "android" => converter_core::model_catalog::ModelPlatform::Android,
        "ios" => converter_core::model_catalog::ModelPlatform::Ios,
        "macos" => converter_core::model_catalog::ModelPlatform::Macos,
        "linux" => converter_core::model_catalog::ModelPlatform::Linux,
        "windows" => converter_core::model_catalog::ModelPlatform::Windows,
        other => return Err(JsValue::from_str(&format!("unsupported platform: {other}"))),
    };
    let languages = converter_core::model_catalog::catalog_languages(
        platform,
        (android_api > 0).then_some(android_api),
    );
    Ok(serde_json::json!({ "schema_version": 1, "languages": languages }).to_string())
}

/// Resolves the narration for a book language (pure; never downloads). Same
/// contract as `converter_tts_resolve_language_model_json_v1`.
#[wasm_bindgen]
pub fn tts_resolve_language_model_json_v1(request_json: &str) -> Result<String, JsValue> {
    let error = |message: String| JsValue::from_str(&message);
    let request: converter_core::language_model_resolution::ResolutionRequest =
        serde_json::from_str(request_json).map_err(|e| error(e.to_string()))?;
    if request.schema_version != converter_core::language_model_resolution::SCHEMA_VERSION {
        return Err(error(format!(
            "unsupported language model request schema {}",
            request.schema_version
        )));
    }
    if request.book_language.trim().is_empty() {
        return Err(error("book_language must not be empty".into()));
    }
    serde_json::to_string(&converter_core::language_model_resolution::resolve(
        &request,
    ))
    .map_err(|e| error(e.to_string()))
}

/// The narration plan of a book (pure; never downloads). Same contract as
/// `converter_book_narration_plan_json_v1`, except that the browser has no book file: it sends
/// the chapter texts as `chapter_texts` and the language analysis and profile are made here.
#[wasm_bindgen]
pub fn book_narration_plan_json_v1(request_json: &str) -> Result<String, JsValue> {
    let error = |message: String| JsValue::from_str(&message);
    let mut value: serde_json::Value =
        serde_json::from_str(request_json).map_err(|e| error(e.to_string()))?;
    let texts: Vec<String> = match value
        .as_object_mut()
        .and_then(|o| o.remove("chapter_texts"))
    {
        Some(texts) => serde_json::from_value(texts).map_err(|e| error(e.to_string()))?,
        None => Vec::new(),
    };
    let mut request: converter_core::narration_plan::PlanRequest =
        serde_json::from_value(value).map_err(|e| error(e.to_string()))?;
    if request.schema_version != converter_core::narration_plan::SCHEMA_VERSION {
        return Err(error(format!(
            "unsupported narration plan request schema {}",
            request.schema_version
        )));
    }
    if !texts.is_empty() && request.analysis.is_none() {
        let declared = request.declared.clone();
        let texts = || texts.iter().map(String::as_str);
        request.analysis = Some(
            converter_core::language::analyze_book(texts(), declared.as_deref(), &|| false)
                .map_err(|_| error("cancelled".into()))?,
        );
        request.profile = Some(
            converter_core::language::profile::profile(texts(), declared.as_deref(), &|| false)
                .map_err(|_| error("cancelled".into()))?,
        );
    }
    serde_json::to_string(&converter_core::narration_plan::plan(&request))
        .map_err(|e| error(e.to_string()))
}

/// Voices to download on first launch for the device languages (pure; never downloads). Same
/// contract as `converter_tts_first_launch_models_json_v1`.
#[wasm_bindgen]
pub fn tts_first_launch_models_json_v1(request_json: &str) -> Result<String, JsValue> {
    converter_core::device_language_models::first_launch_plan_json(request_json)
        .map_err(|message| JsValue::from_str(&message))
}

#[wasm_bindgen]
pub fn tts_manual_catalog_json_v2() -> String {
    converter_core::tts_session::manual_catalog_json()
}

#[wasm_bindgen]
pub fn tts_request_cache_material_v2(
    source: &str,
    language: &str,
    preferences_json: &str,
    identities_json: &str,
) -> Result<String, JsValue> {
    let error = |error: serde_json::Error| JsValue::from_str(&error.to_string());
    let preferences = serde_json::from_str(preferences_json).map_err(error)?;
    let identities: Vec<String> = serde_json::from_str(identities_json).map_err(error)?;
    converter_core::tts_session::request_cache_material(
        source,
        Some(language),
        &preferences,
        &identities,
    )
    .map_err(|error| JsValue::from_str(&error.to_string()))
}

/// ONNX Runtime Web threads for the Piper worker, from the shared synthesis performance profile.
#[wasm_bindgen]
pub fn synthesis_onnx_threads_v1(hardware_concurrency: u32, cross_origin_isolated: bool) -> u32 {
    converter_core::synthesis_performance::browser_onnx_threads(
        hardware_concurrency,
        cross_origin_isolated,
    )
}

#[wasm_bindgen]
pub fn encode_pcm_f32_mp3(samples: &[f32], sample_rate: u32) -> Result<Vec<u8>, JsValue> {
    converter_core::tts_session::encode_pcm_f32(samples, sample_rate)
        .map_err(|error| JsValue::from_str(&error.to_string()))
}

/// Parse an EPUB supplied by the browser and return its book structure as JSON.
/// Audio synthesis remains a separate capability until a browser-safe backend
/// is wired into the shared Rust pipeline.
#[wasm_bindgen]
pub fn inspect_epub(bytes: &[u8]) -> Result<String, JsValue> {
    inspect_epub_json(bytes).map_err(|error| JsValue::from_str(&error))
}

/// The same book structure for a text PDF; each chapter's `sourcePath` is `page-N`, its
/// first page, as the native clients receive it.
#[wasm_bindgen]
pub fn inspect_pdf(bytes: &[u8], file_name: &str) -> Result<String, JsValue> {
    inspect_pdf_json(bytes, file_name).map_err(|error| JsValue::from_str(&error))
}

/// The 1-based numbers of the pages with content but no text layer, which the browser's
/// OCR has to read, as a JSON array.
#[wasm_bindgen]
pub fn pdf_image_pages(bytes: &[u8], file_name: &str) -> Result<String, JsValue> {
    pdf_image_pages_json(bytes, file_name).map_err(|error| JsValue::from_str(&error))
}

/// [`inspect_pdf`] with the text recognised for those pages, as `{"pages":{"1":"..."}}`.
#[wasm_bindgen]
pub fn inspect_pdf_with_ocr(
    bytes: &[u8],
    file_name: &str,
    ocr_json: &str,
) -> Result<String, JsValue> {
    inspect_pdf_with_ocr_json(bytes, file_name, ocr_json).map_err(|error| JsValue::from_str(&error))
}

fn inspect_pdf_json(bytes: &[u8], file_name: &str) -> Result<String, String> {
    let book = PdfTextIngestion::from_bytes(Path::new(file_name), bytes)
        .map_err(|error| error.to_string())?;
    book_json(&book)
}

fn pdf_image_pages_json(bytes: &[u8], file_name: &str) -> Result<String, String> {
    let pages = PdfTextIngestion::image_pages(Path::new(file_name), bytes)
        .map_err(|error| error.to_string())?;
    serde_json::to_string(&pages).map_err(|error| error.to_string())
}

fn inspect_pdf_with_ocr_json(
    bytes: &[u8],
    file_name: &str,
    ocr_json: &str,
) -> Result<String, String> {
    let ocr: OcrPages = serde_json::from_str(ocr_json).map_err(|error| error.to_string())?;
    let book =
        PdfTextIngestion::from_bytes_with_ocr(Path::new(file_name), bytes, &|| false, Some(&ocr))
            .map_err(|error| error.to_string())?;
    book_json(&book)
}

fn inspect_epub_json(bytes: &[u8]) -> Result<String, String> {
    let book = parse_epub(BufReader::new(Cursor::new(bytes))).map_err(|error| error.to_string())?;
    book_json(&book)
}

fn book_json(book: &Book) -> Result<String, String> {
    let chapters: Vec<_> = book
        .chapters
        .iter()
        .map(|chapter| {
            json!({
                "index": chapter.index,
                "name": chapter.name,
                "sourcePath": chapter.source_path,
                "textChars": chapter.text.chars().count(),
                "text": chapter.text,
                "level": chapter.level,
            })
        })
        .collect();
    serde_json::to_string(&json!({
        "bookTitle": book.title,
        "bookAuthor": book.author,
        "language": book.language,
        "chapters": chapters,
        "skippedPages": book.skipped_pages,
    }))
    .map_err(|error| error.to_string())
}

#[cfg(test)]
mod tests {
    use super::*;

    /// A two-page text PDF built in memory; no fixture file and no private content.
    fn synthetic_pdf() -> Vec<u8> {
        let page = |content: u32| {
            format!("<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Resources << /Font << /F1 7 0 R >> >> /Contents {content} 0 R >>")
        };
        let stream = |line: &str| {
            let body = format!("BT /F1 18 Tf 72 700 Td ({line}) Tj ET");
            format!("<< /Length {} >>\nstream\n{body}\nendstream", body.len())
        };
        let objects = [
            "<< /Type /Catalog /Pages 2 0 R >>".to_string(),
            "<< /Type /Pages /Kids [3 0 R 4 0 R] /Count 2 >>".to_string(),
            page(5),
            page(6),
            stream("The harbor was quiet at dawn."),
            stream("Nobody answered the second bell."),
            "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>".to_string(),
        ];
        pdf_of(&objects)
    }

    fn pdf_of(objects: &[String]) -> Vec<u8> {
        let mut pdf = b"%PDF-1.4\n".to_vec();
        let mut offsets = Vec::new();
        for (number, object) in objects.iter().enumerate() {
            offsets.push(pdf.len());
            pdf.extend(format!("{} 0 obj\n{object}\nendobj\n", number + 1).bytes());
        }
        let start = pdf.len();
        pdf.extend(format!("xref\n0 {}\n0000000000 65535 f \n", objects.len() + 1).bytes());
        for offset in offsets {
            pdf.extend(format!("{offset:010} 00000 n \n").bytes());
        }
        pdf.extend(
            format!(
                "trailer\n<< /Size {} /Root 1 0 R >>\nstartxref\n{start}\n%%EOF\n",
                objects.len() + 1
            )
            .bytes(),
        );
        pdf
    }

    #[test]
    fn inspects_a_text_pdf_into_page_addressed_chapters() {
        let json = inspect_pdf_json(&synthetic_pdf(), "synthetic.pdf").expect("pdf");
        let value: serde_json::Value = serde_json::from_str(&json).expect("json");
        let chapters = value["chapters"].as_array().expect("chapters");
        assert_eq!(chapters[0]["sourcePath"], "page-1", "{value}");
        let text: String = chapters
            .iter()
            .filter_map(|chapter| chapter["text"].as_str())
            .collect();
        assert!(text.contains("harbor was quiet"), "{text}");
        assert!(text.contains("second bell"), "{text}");
        assert_eq!(value["skippedPages"], 0);
    }

    /// A scan: two pages that only paint a shape, as a picture of text would, with no text layer.
    fn synthetic_scan() -> Vec<u8> {
        let drawing = "q 612 0 0 792 0 0 cm BI /W 1 /H 1 /CS /G /BPC 8 ID x EI Q";
        let stream = format!(
            "<< /Length {} >>\nstream\n{drawing}\nendstream",
            drawing.len()
        );
        let page = "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Contents 5 0 R >>";
        pdf_of(&[
            "<< /Type /Catalog /Pages 2 0 R >>".to_string(),
            "<< /Type /Pages /Kids [3 0 R 4 0 R] /Count 2 >>".to_string(),
            page.to_string(),
            page.to_string(),
            stream,
        ])
    }

    #[test]
    fn lists_the_scanned_pages_a_browser_ocr_must_read() {
        let pages = pdf_image_pages_json(&synthetic_scan(), "scan.pdf").expect("pages");
        assert_eq!(pages, "[1,2]");
        let text = pdf_image_pages_json(&synthetic_pdf(), "text.pdf").expect("pages");
        assert_eq!(text, "[]");
    }

    #[test]
    fn narrates_a_scan_from_the_recognised_page_text() {
        let ocr = r#"{"pages":{"1":"The lighthouse keeper counted seven grey boats.","2":"Nobody answered the second bell."}}"#;
        let json =
            inspect_pdf_with_ocr_json(&synthetic_scan(), "scan.pdf", ocr).expect("recognised");
        let value: serde_json::Value = serde_json::from_str(&json).expect("json");
        assert_eq!(value["chapters"][0]["sourcePath"], "page-1", "{value}");
        let text: String = value["chapters"]
            .as_array()
            .expect("chapters")
            .iter()
            .filter_map(|chapter| chapter["text"].as_str())
            .collect();
        assert!(text.contains("seven grey boats"), "{text}");
        assert!(text.contains("second bell"), "{text}");
        assert_eq!(value["skippedPages"], 0);
        assert!(inspect_pdf_with_ocr_json(&synthetic_scan(), "scan.pdf", "not json").is_err());
    }

    #[test]
    fn rejects_invalid_epub() {
        assert!(inspect_epub_json(b"not-an-epub").is_err());
    }

    #[test]
    fn catalog_languages_lists_portuguese_for_the_browser_platform() {
        let json = tts_catalog_languages_json_v1("linux", 0).expect("languages");
        let value: serde_json::Value = serde_json::from_str(&json).expect("json");
        assert_eq!(value["schema_version"], 1);
        let tags: Vec<&str> = value["languages"]
            .as_array()
            .expect("array")
            .iter()
            .filter_map(|entry| entry["tag"].as_str())
            .collect();
        assert!(tags.contains(&"pt"), "{tags:?}");
        let mut sorted = tags.clone();
        sorted.sort_unstable();
        assert_eq!(tags, sorted, "languages are sorted by tag");
    }

    #[test]
    fn first_launch_models_list_the_device_language_voice() {
        let request = serde_json::json!({
            "schema_version": 1,
            "device_languages": ["pt-BR"],
            "platform": "Linux",
        })
        .to_string();
        let value: serde_json::Value =
            serde_json::from_str(&tts_first_launch_models_json_v1(&request).expect("plan"))
                .expect("json");
        assert_eq!(value["models"][0]["model_id"], "pt_BR-faber-medium");
    }

    #[test]
    fn plans_the_voice_of_an_english_chapter_of_a_portuguese_book() {
        let pt = "A tarde caiu devagar sobre a casa do jardim e ninguém ousou romper o silêncio que se instalara entre as velhas paredes. ".repeat(30);
        let en = "The afternoon fell slowly over the house in the garden and nobody dared to break the silence that had settled between the old walls. ".repeat(20);
        let request = serde_json::json!({
            "schema_version": 1,
            "chapter_texts": [pt, en],
            "declared": "pt-BR",
            "installed_model_ids": ["pt_BR-faber-medium", "en_US-ljspeech-high"],
            "platform": "Linux",
        })
        .to_string();
        let value: serde_json::Value =
            serde_json::from_str(&book_narration_plan_json_v1(&request).expect("plan"))
                .expect("json");
        assert_eq!(
            value["language_voices"]["en"]["model_id"],
            "en_US-ljspeech-high"
        );
    }

    #[test]
    fn resolves_an_installed_model_without_downloading() {
        let request = serde_json::json!({
            "schema_version": 1,
            "book_language": "pt-BR",
            "installed_model_ids": ["pt_BR-faber-medium"],
            "platform": "Linux",
        })
        .to_string();
        let value: serde_json::Value =
            serde_json::from_str(&tts_resolve_language_model_json_v1(&request).expect("resolved"))
                .expect("json");
        assert_eq!(value["status"], "selected");
        assert_eq!(value["selection"]["model_id"], "pt_BR-faber-medium");
    }

    #[test]
    fn reports_a_missing_model_with_suggestions_for_an_uninstalled_language() {
        let request = serde_json::json!({
            "schema_version": 1,
            "book_language": "pt-BR",
            "allow_automatic_system_voice_fallback": false,
            "platform": "Linux",
        })
        .to_string();
        let value: serde_json::Value =
            serde_json::from_str(&tts_resolve_language_model_json_v1(&request).expect("resolved"))
                .expect("json");
        assert_eq!(value["status"], "missing_model");
        assert!(value["selection"].is_null());
        assert!(!value["missing"]["suggested"]
            .as_array()
            .expect("suggested")
            .is_empty());
    }
}
