//! Content-stream repairs for `pdf_extract` and the operator checks that tell a scan from a
//! blank page.
use super::extraction_error;
use crate::ingestion::IngestionError;
use pdf_extract::{
    content::{Content, Operation},
    Document, Object,
};

// calibre writes `/CMapName Font-cmap def` without the slash on the value. The CMap lexer
// used by `pdf_extract` silently stops at that hyphen, so every glyph decodes to nothing.
// The name does not take part in decoding: drop the malformed line.
pub(super) fn repair_cmap_names(doc: &mut Document) {
    // Fonts may be objects of their own or inline in a resource dictionary.
    let mut pending: Vec<&Object> = doc.objects.values().collect();
    let mut maps = Vec::new();
    while let Some(object) = pending.pop() {
        match object {
            Object::Dictionary(dictionary) => {
                if let Ok(id) = dictionary.get(b"ToUnicode").and_then(Object::as_reference) {
                    maps.push(id);
                }
                pending.extend(dictionary.iter().map(|(_, value)| value));
            }
            Object::Array(items) => pending.extend(items),
            _ => {}
        }
    }
    for id in maps {
        let Ok(stream) = doc
            .get_object_mut(id)
            .and_then(|object| object.as_stream_mut())
        else {
            continue;
        };
        let content = stream
            .decompressed_content()
            .unwrap_or_else(|_| stream.content.clone());
        let malformed = |line: &[u8]| {
            line.trim_ascii()
                .strip_prefix(b"/CMapName")
                .is_some_and(|value| !value.trim_ascii_start().starts_with(b"/"))
        };
        let is_break = |byte: &u8| matches!(byte, b'\r' | b'\n');
        if content.split(is_break).any(malformed) {
            let kept: Vec<&[u8]> = content
                .split(is_break)
                .filter(|line| !malformed(line))
                .collect();
            stream.set_plain_content(kept.join(&b'\n'));
        }
    }
}

// `pdf_extract` ignores `'` and `"`, silently dropping their text. Spell each one with the
// operators it stands for (ISO 32000-1, 9.4.3).
pub(super) fn expand_quote_operators(doc: &mut Document) {
    let pages: Vec<_> = doc.get_pages().into_values().collect();
    for page in pages {
        let Ok(bytes) = doc.get_page_content(page) else {
            continue;
        };
        let Ok(mut content) = Content::decode(&bytes) else {
            continue;
        };
        if !content
            .operations
            .iter()
            .any(|operation| matches!(operation.operator.as_str(), "'" | "\""))
        {
            continue;
        }
        let mut operations = Vec::with_capacity(content.operations.len());
        for operation in content.operations {
            let mut operands = operation.operands.clone();
            match (operation.operator.as_str(), operands.len()) {
                ("'", 1) => {}
                ("\"", 3) => {
                    let text = operands.split_off(2);
                    let character = operands.split_off(1);
                    operations.push(Operation::new("Tw", operands));
                    operations.push(Operation::new("Tc", character));
                    operands = text;
                }
                _ => {
                    operations.push(operation);
                    continue;
                }
            }
            operations.push(Operation::new("T*", Vec::new()));
            operations.push(Operation::new("Tj", operands));
        }
        content.operations = operations;
        // A page that cannot be rewritten keeps its original content.
        if let Ok(encoded) = content.encode() {
            let _ = doc.change_page_content(page, encoded);
        }
    }
}

// Distinguishes a scanned book (OCR would help) from a PDF with only blank pages.
/// Whether the page content has a text-showing operator, or cannot be read to rule it out.
pub(super) fn page_shows_text(doc: &Document, page: pdf_extract::ObjectId) -> bool {
    let Ok(bytes) = doc.get_page_content(page) else {
        return true;
    };
    let Ok(content) = pdf_extract::content::Content::decode(&bytes) else {
        return true;
    };
    content
        .operations
        .iter()
        .any(|operation| matches!(operation.operator.as_str(), "Tj" | "TJ" | "'" | "\""))
}

pub(super) fn has_drawn_content(
    doc: &Document,
    page: pdf_extract::ObjectId,
) -> Result<bool, IngestionError> {
    let bytes = doc.get_page_content(page).map_err(extraction_error)?;
    let content = pdf_extract::content::Content::decode(&bytes).map_err(extraction_error)?;
    Ok(content
        .operations
        .iter()
        .any(|operation| matches!(operation.operator.as_str(), "Do" | "BI")))
}
