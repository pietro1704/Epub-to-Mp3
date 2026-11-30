#![cfg(not(target_arch = "wasm32"))]
#[path = "support/pdf_fixture.rs"]
mod fixture;
use converter_core::{
    config::AppConfig, embedded::EmbeddedConversionSession, paths::resolve_paths_from,
};

#[test]
fn pdf_embedded_session_preserves_metadata_source_text_and_outline_sections() {
    let root = tempfile::tempdir().unwrap();
    let input = root.path().join("book.PDF");
    std::fs::write(
        &input,
        fixture::pdf(true, &["First page", "", "Third page", "Fourth page"]),
    )
    .unwrap();
    let config = AppConfig::from_paths(resolve_paths_from(
        std::collections::HashMap::<String, String>::new(),
        root.path().to_path_buf(),
    ));
    let session = EmbeddedConversionSession::open(&input, Default::default(), config)
        .expect("PDF must open through the actual embedded conversion entry point");
    assert_eq!(session.metadata().title, "PDF fixture");
    assert_eq!(session.metadata().author, "Fixture author");
    assert_eq!(session.metadata().language.as_deref(), Some("pt-BR"));
    let chapters = &session.metadata().chapters;
    assert_eq!(chapters.len(), 2);
    assert_eq!(chapters[0].name, "First section");
    assert!(chapters[0].text.contains("First page"));
    assert_eq!(chapters[1].name, "Second section");
    assert!(chapters[1].text.contains("Third page"));
    assert!(chapters[1].text.contains("Fourth page"));
    assert!(session.structure_verification().verified);
}

/// Turns the pages at `positions` into image-only pages (drawn content, no text layer).
fn pdf_with_image_pages(texts: &[&str], positions: &[usize]) -> Vec<u8> {
    fixture::pdf_with(false, texts, |objects| {
        let image = objects.len() + 1;
        objects.push("<< /Type /XObject /Subtype /Image /Width 1 /Height 1 /ColorSpace /DeviceRGB /BitsPerComponent 8 /Length 3 >>\nstream\nxyz\nendstream".into());
        for position in positions {
            let page = 2 + position * 2;
            objects[page] = objects[page].replace(
                "/Resources <<",
                &format!("/Resources << /XObject << /Im0 {image} 0 R >>"),
            );
            let content = "q 100 0 0 100 20 20 cm /Im0 Do Q";
            objects[page + 1] = format!(
                "<< /Length {} >>\nstream\n{content}\nendstream",
                content.len()
            );
        }
    })
}

fn open_bytes(
    source: &[u8],
) -> Result<EmbeddedConversionSession, converter_core::embedded::EmbeddedConversionError> {
    let root = tempfile::tempdir().unwrap();
    let path = root.path().join("source.pdf");
    std::fs::write(&path, source).unwrap();
    let config = AppConfig::from_paths(resolve_paths_from(
        std::collections::HashMap::<String, String>::new(),
        root.path().to_path_buf(),
    ));
    EmbeddedConversionSession::open(&path, Default::default(), config)
}

// calibre writes `/CMapName <font>-cmap def` without the slash on the font name.
#[test]
fn pdf_reads_text_through_a_calibre_to_unicode_map() {
    let source = fixture::pdf_with(false, &["x", "x", "x"], |objects| {
        let map = objects.len() + 1;
        let cmap = "/CIDInit /ProcSet findresource begin\n12 dict begin\nbegincmap\n/CMapName TimesNewRomanPSMT-cmap def\n/CMapType 2 def\n/CIDSystemInfo <<\n/Registry (Adobe)\n/Ordering (UCS)\n/Supplement 0\n>> def\n1 begincodespacerange\n<0000> <FFFF>\nendcodespacerange\n3 beginbfchar\n<0001> <004F>\n<0002> <006C>\n<0003> <00E1>\nendbfchar\nendcmap\nCMapName currentdict /CMap defineresource pop\nend\nend";
        objects.push(format!(
            "<< /Length {} >>\nstream\n{cmap}\nendstream",
            cmap.len()
        ));
        objects.push("<< /Type /FontDescriptor /FontName /Synthetic /Flags 4 >>".into());
        objects.push(format!("<< /Type /Font /Subtype /CIDFontType2 /BaseFont /Synthetic /CIDSystemInfo << /Registry (Adobe) /Ordering (Identity) /Supplement 0 >> /FontDescriptor {} 0 R /DW 500 >>", map + 1));
        for page in [2, 4, 6] {
            objects[page] = objects[page].replace(
                "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>",
                &format!("<< /Type /Font /Subtype /Type0 /BaseFont /Synthetic /Encoding /Identity-H /DescendantFonts [{} 0 R] /ToUnicode {map} 0 R >>", map + 2),
            );
            let content = "BT /F1 12 Tf 50 700 Td <000100020003> Tj ET";
            objects[page + 1] = format!(
                "<< /Length {} >>\nstream\n{content}\nendstream",
                content.len()
            );
        }
    });
    let session = open_bytes(&source).expect("the text layer is selectable");
    assert_eq!(session.metadata().skipped_pages, 0);
    for chapter in &session.metadata().chapters {
        assert_eq!(chapter.text, "Olá");
    }
}

#[test]
fn pdf_without_outline_preserves_blank_page_positions_and_roman_labels() {
    let session = open_bytes(&fixture::pdf(false, &["First", "", "Third", "Fourth"])).unwrap();
    let chapters = &session.metadata().chapters;
    assert_eq!(
        chapters.iter().map(|c| c.name.as_str()).collect::<Vec<_>>(),
        ["Page i", "Page ii", "Page 1", "Page 2"]
    );
    assert!(chapters[1].text.is_empty());
    assert_eq!(chapters[2].source_path, "page-3");
    assert!(!session.structure_verification().verified);
    assert!(session.structure_verification().requires_confirmation());
}

#[test]
fn pdf_rejects_image_only_and_malformed_documents_without_partial_success() {
    let no_text = open_bytes(&fixture::pdf(false, &["", "", ""]))
        .unwrap_err()
        .to_string();
    assert!(no_text.contains("no readable text"), "{no_text}");
    assert!(open_bytes(b"This is not a PDF").is_err());
    let broken = fixture::pdf_with(false, &["Readable", "", "Third"], |objects| {
        objects[6] =
            "<< /Length 12 /Filter /MissingFilter >>\nstream\ninvalid data\nendstream".into();
    });
    assert!(
        open_bytes(&broken).is_err(),
        "later-page errors must not publish truncated metadata"
    );
}

#[test]
fn pdf_rejects_unmapped_and_cyclic_outline_destinations() {
    let bad = fixture::pdf_with(true, &["First", "Second", "Third"], |objects| {
        let first = objects
            .iter_mut()
            .find(|o| o.contains("/Title (First section)"))
            .unwrap();
        *first = first.replace("/Dest [3 0 R /Fit]", "/Dest [999 0 R /Fit]");
    });
    assert!(open_bytes(&bad)
        .unwrap_err()
        .to_string()
        .contains("outside the document"));
    let cycle = fixture::pdf_with(true, &["First", "Second", "Third"], |objects| {
        let position = objects
            .iter()
            .position(|o| o.contains("/Title (First section)"))
            .unwrap();
        objects[position] = objects[position].replace(
            &format!("/Next {} 0 R", position + 2),
            &format!("/Next {} 0 R", position + 1),
        );
    });
    assert!(open_bytes(&cycle)
        .unwrap_err()
        .to_string()
        .contains("Cyclic"));
}

#[test]
fn pdf_resolves_named_outline_destinations_and_page_label_number_tree() {
    let named = fixture::pdf_with(true, &["First", "Second", "Third"], |objects| {
        objects[0] = objects[0].replace(
            "/Pages 2 0 R",
            "/Pages 2 0 R /Names << /Dests << /Names [(first) [3 0 R /Fit]] >> >>",
        );
        let first = objects
            .iter_mut()
            .find(|o| o.contains("/Title (First section)"))
            .unwrap();
        *first = first.replace("/Dest [3 0 R /Fit]", "/A << /S /GoTo /D (first) >>");
    });
    let session = open_bytes(&named).unwrap();
    assert_eq!(session.metadata().chapters[0].name, "First section");
    assert!(session.metadata().chapters[0].text.contains("Second"));
    let labels = fixture::pdf_with(false, &["First", "Second", "Third"], |objects| {
        objects[0] = objects[0].replace(
            "/Nums [0 << /S /r >> 2 << /S /D /St 1 >>]",
            "/Kids [<< /Nums [0 << /S /A /P (App-) /St 26 >>] >>]",
        );
    });
    let session = open_bytes(&labels).unwrap();
    assert_eq!(
        session
            .metadata()
            .chapters
            .iter()
            .map(|c| c.name.as_str())
            .collect::<Vec<_>>(),
        ["Page App-Z", "Page App-AA", "Page App-BB"]
    );
}

#[test]
fn pdf_preserves_front_matter_before_the_first_outline() {
    let source = fixture::pdf_with(
        true,
        &["Foreword", "Section one", "Section two"],
        |objects| {
            let first = objects
                .iter_mut()
                .find(|o| o.contains("/Title (First section)"))
                .unwrap();
            *first = first.replace("/Dest [3 0 R /Fit]", "/Dest [5 0 R /Fit]");
        },
    );
    let session = open_bytes(&source).unwrap();
    assert_eq!(session.metadata().chapters.len(), 3);
    assert_eq!(session.metadata().chapters[0].name, "Páginas iniciais");
    // Front matter before the first outline entry is reported, but the outline itself is sound.
    let check = session.structure_verification();
    assert!(check.warnings.is_empty(), "{:?}", check.warnings);
    assert!(check.verified);
    assert!(check
        .notes
        .iter()
        .any(|n| n.code == "PDF_FRONT_MATTER_OUTSIDE_TOC"));
    assert!(session.metadata().chapters[0].text.contains("Foreword"));
}

#[test]
fn pdf_reports_password_protection_and_accepts_empty_password_encryption() {
    use pdf_extract::{Document, EncryptionState, EncryptionVersion, Permissions};
    for password in ["secret", ""] {
        let mut doc =
            Document::load_mem(&fixture::pdf(false, &["Readable", "Second", "Third"])).unwrap();
        doc.trailer.set(
            "ID",
            pdf_extract::Object::Array(vec![
                pdf_extract::Object::string_literal("pdf-fixture-id-1"),
                pdf_extract::Object::string_literal("pdf-fixture-id-1"),
            ]),
        );
        let state = EncryptionState::try_from(EncryptionVersion::V1 {
            document: &doc,
            owner_password: "owner",
            user_password: password,
            permissions: Permissions::COPYABLE,
        })
        .unwrap();
        doc.encrypt(&state).unwrap();
        let mut bytes = Vec::new();
        doc.save_to(&mut bytes).unwrap();
        let result = open_bytes(&bytes);
        if password.is_empty() {
            assert!(result.is_ok(), "{result:?}");
        } else {
            assert!(result.unwrap_err().to_string().contains("password"));
        }
    }
}

#[test]
fn pdf_extraction_observes_cancellation_between_pages() {
    use std::sync::atomic::{AtomicUsize, Ordering};
    let calls = AtomicUsize::new(0);
    let source = fixture::pdf(false, &["First", "Second", "Third"]);
    let result = converter_core::ingestion::pdf_text::PdfTextIngestion::from_bytes_with_cancel(
        std::path::Path::new("cancelled.pdf"),
        &source,
        &|| calls.fetch_add(1, Ordering::SeqCst) >= 2,
    );
    assert_eq!(
        result.unwrap_err(),
        converter_core::ingestion::IngestionError::Cancelled
    );
    assert_eq!(calls.load(Ordering::SeqCst), 3);
}

#[test]
fn pdf_invalid_page_geometry_is_an_error_not_an_unwind() {
    let source = fixture::pdf_with(false, &["Readable", "Second", "Third"], |objects| {
        objects[2] = objects[2].replace("/MediaBox [0 0 600 800]", "");
    });
    assert!(open_bytes(&source).is_err());
}

/// PDF-COVER-BLOCKS-CONVERSION: an image page inside a text book is skipped, never a rejection.
#[test]
fn pdf_skips_an_image_page_inside_a_mixed_document() {
    let source = pdf_with_image_pages(&["Readable", "", "Last readable page"], &[1]);
    let session = open_bytes(&source).expect("an image page must not reject the whole book");
    let chapters = &session.metadata().chapters;
    assert!(chapters[0].text.contains("Readable"));
    assert!(chapters[1].text.is_empty());
    assert!(chapters[2].text.contains("Last readable page"));
}

/// PDF-COVER-BLOCKS-CONVERSION: an image-only cover must not block a book that has selectable text.
#[test]
fn pdf_with_an_image_only_cover_converts_the_text_pages() {
    let source = pdf_with_image_pages(&["", "Readable", "Last readable page"], &[0]);
    let session = open_bytes(&source).expect("an image cover must not reject the whole book");
    let text: String = session
        .metadata()
        .chapters
        .iter()
        .map(|chapter| chapter.text.as_str())
        .collect();
    assert!(text.contains("Readable"), "{text}");
    assert!(text.contains("Last readable page"), "{text}");
}

/// A scanned book (no page with text) is still refused, and clients localize it
/// from its own code instead of showing the generic failure.
#[test]
fn pdf_without_any_text_page_fails_with_the_ocr_required_code() {
    let source = pdf_with_image_pages(&["", "", ""], &[0, 1, 2]);
    let error = converter_core::book_input::parse_book_source_with_cancel(
        std::path::Path::new("scanned.pdf"),
        &source,
        &|| false,
    )
    .unwrap_err();
    let worker = converter_core::worker::WorkerError::from(error);
    assert_eq!(worker.code(), "pdf_ocr_required", "{worker}");
    assert!(worker
        .message_with_code()
        .ends_with("[[error_code_v1]]pdf_ocr_required[[/error_code_v1]]"));
}

fn ingest(text: &str) -> converter_core::epub::Chapter {
    let book = converter_core::ingestion::pdf_text::PdfTextIngestion::from_bytes(
        std::path::Path::new("lines.pdf"),
        &fixture::pdf(false, &[text, "", ""]),
    )
    .unwrap();
    book.chapters.into_iter().next().unwrap()
}

fn ends_text(chapter: &converter_core::epub::Chapter) -> Vec<String> {
    let chars: Vec<char> = chapter.text.chars().collect();
    let mut start = 0;
    chapter
        .paragraph_ends
        .iter()
        .map(|end| {
            let piece: String = chars[start..*end].iter().collect();
            start = *end;
            piece.trim().to_string()
        })
        .filter(|piece| !piece.is_empty())
        .collect()
}

#[test]
fn pdf_visual_line_breaks_are_soft_and_do_not_split_paragraphs() {
    let chapter = ingest(
        "Era uma vez um reino muito distante onde\nviviam pessoas que gostavam de ler e de con-\nversar sobre os livros antigos da biblioteca.\nOutra frase continua aqui no mesmo paragrafo.",
    );
    assert_eq!(
        ends_text(&chapter),
        vec!["Era uma vez um reino muito distante onde viviam pessoas que gostavam de ler e de conversar sobre os livros antigos da biblioteca. Outra frase continua aqui no mesmo paragrafo."]
    );
}

#[test]
fn pdf_keeps_short_sentence_endings_as_paragraph_breaks() {
    let chapter = ingest(
        "Uma linha longa o bastante para ocupar quase toda a largura tipica da pagina inteira.\nOutra linha longa o bastante para ocupar quase toda a largura tipica da pagina inteira.\nFim curto.\nNovo paragrafo comeca aqui e segue ate ocupar a largura tipica da pagina inteira ok.",
    );
    let ends = ends_text(&chapter);
    assert_eq!(ends.len(), 2, "{ends:?}");
    assert!(ends[0].ends_with("Fim curto."), "{ends:?}");
    assert!(ends[1].ends_with("inteira ok."), "{ends:?}");
}

#[test]
fn pdf_blank_line_is_still_a_paragraph_break() {
    let chapter = ingest("Primeiro paragrafo sem ponto\n\nSegundo paragrafo");
    assert_eq!(ends_text(&chapter).len(), 2);
}

fn outline_edit(change: impl Fn(&str, &mut String)) -> Vec<u8> {
    fixture::pdf_with(true, &["First", "Second", "Third"], |objects| {
        for object in objects.iter_mut() {
            if object.contains("/Title (First section)") {
                change("first", object);
            } else if object.contains("/Title (Second section)") {
                change("second", object);
            }
        }
    })
}

#[test]
fn pdf_outline_item_with_a_goto_action_array_resolves() {
    let source = outline_edit(|which, object| {
        if which == "first" {
            *object = object.replace("/Dest [3 0 R /Fit]", "/A << /S /GoTo /D [3 0 R /Fit] >>");
        }
    });
    let session = open_bytes(&source).expect("an /A GoTo array destination must resolve");
    assert_eq!(session.metadata().chapters[0].name, "First section");
}

#[test]
fn pdf_outline_item_without_a_destination_is_skipped_not_fatal() {
    let source = outline_edit(|which, object| {
        if which == "second" {
            let start = object.find("/Dest").unwrap();
            let end = object[start..].find("]").unwrap() + start + 1;
            object.replace_range(start..end, "");
        }
    });
    let session = open_bytes(&source).expect("one bad item must not drop the book");
    assert_eq!(session.metadata().chapters[0].name, "First section");
}

#[test]
fn pdf_outline_items_on_one_page_all_stay_in_the_contents_list() {
    let source = outline_edit(|which, object| {
        if which == "second" {
            *object = object.replace("/Dest [5 0 R /Fit]", "/Dest [3 0 R /Fit]");
        }
    });
    let session = open_bytes(&source).unwrap();
    let toc: Vec<_> = session
        .metadata()
        .toc
        .iter()
        .map(|t| t.title.clone())
        .collect();
    assert_eq!(toc, ["First section", "Second section"]);
}

#[test]
fn pdf_scan_with_a_stray_character_per_page_fails_with_the_ocr_required_code() {
    let pages = ["."; 8];
    let source = fixture::pdf_with(false, &pages, |objects| {
        let image = objects.len() + 1;
        objects.push("<< /Type /XObject /Subtype /Image /Width 1 /Height 1 /ColorSpace /DeviceRGB /BitsPerComponent 8 /Length 3 >>\nstream\nxyz\nendstream".into());
        for position in 0..pages.len() {
            let page = 2 + position * 2;
            objects[page] = objects[page].replace(
                "/Resources <<",
                &format!("/Resources << /XObject << /Im0 {image} 0 R >>"),
            );
            let content = "BT /F1 12 Tf 50 700 Td (.) Tj ET q 100 0 0 100 20 20 cm /Im0 Do Q";
            objects[page + 1] = format!(
                "<< /Length {} >>\nstream\n{content}\nendstream",
                content.len()
            );
        }
    });
    let error = converter_core::book_input::parse_book_source_with_cancel(
        std::path::Path::new("scanned.pdf"),
        &source,
        &|| false,
    )
    .expect_err("a scan with one stray character per page needs OCR, not empty chapters");
    let worker = converter_core::worker::WorkerError::from(error);
    assert_eq!(worker.code(), "pdf_ocr_required", "{worker}");
}

fn ingest_pages(pages: &[&str]) -> converter_core::epub::Book {
    converter_core::ingestion::pdf_text::PdfTextIngestion::from_bytes(
        std::path::Path::new("cleanup.pdf"),
        &fixture::pdf(false, pages),
    )
    .unwrap()
}

#[test]
fn pdf_repeated_running_headers_and_page_numbers_are_removed() {
    let book = ingest_pages(&[
        "Meu Livro Sinistro\nPrimeira pagina com texto proprio e suficiente.\n1",
        "Meu Livro Sinistro\nSegunda pagina com outro texto bem diferente.\n2",
        "Meu Livro Sinistro\nTerceira pagina fala de outra coisa totalmente.\n3",
    ]);
    let all: String = book
        .chapters
        .iter()
        .map(|c| c.text.clone())
        .collect::<Vec<_>>()
        .join("|");
    assert!(!all.contains("Meu Livro Sinistro"), "{all}");
    assert!(
        !all.contains("|1") && !all.ends_with('3') && !all.contains('2'),
        "{all}"
    );
    assert!(
        all.contains("Primeira pagina") && all.contains("Terceira pagina"),
        "{all}"
    );
}

#[test]
fn pdf_text_that_appears_once_is_never_removed_as_a_header() {
    let book = ingest_pages(&[
        "Capitulo Um\nTexto da pagina um.",
        "Outro titulo\nTexto da pagina dois.",
        "Mais um\nTexto tres.",
    ]);
    let all: String = book.chapters.iter().map(|c| c.text.clone()).collect();
    assert!(
        all.contains("Capitulo Um") && all.contains("Outro titulo"),
        "{all}"
    );
}

#[test]
fn pdf_repeated_spaces_are_collapsed() {
    let book = ingest_pages(&["O   oficial  do   fluxo", "x", "y"]);
    let text = &book.chapters[0].text;
    assert!(text.contains("O oficial do fluxo"), "{text:?}");
}

#[test]
fn pdf_without_outline_splits_chapters_at_repeated_heading_lines() {
    let book = ingest_pages(&[
        "Prefacio do autor com texto longo o bastante.",
        "Capitulo 1\nO primeiro capitulo comeca aqui com bastante texto.",
        "Mais texto do primeiro capitulo, continuando a historia.",
        "Capitulo 2\nO segundo capitulo comeca aqui com bastante texto.",
        "CAPITULO III\nO terceiro capitulo comeca aqui com bastante texto.",
    ]);
    let names: Vec<&str> = book.chapters.iter().map(|c| c.name.as_str()).collect();
    assert_eq!(
        names,
        ["Front matter", "Capitulo 1", "Capitulo 2", "CAPITULO III"],
        "{names:?}"
    );
    assert!(book.chapters[1].text.contains("continuando a historia"));
    assert_eq!(book.chapters[1].source_path, "page-2");
}

#[test]
fn pdf_without_outline_gets_an_automatic_contents_list_from_its_chapters() {
    let book = ingest_pages(&[
        "Prefacio do autor com texto longo o bastante.",
        "Capitulo 1\nO primeiro capitulo comeca aqui com bastante texto.",
        "Capitulo 2\nO segundo capitulo comeca aqui com bastante texto.",
    ]);
    let toc: Vec<(&str, &str)> = book
        .toc
        .iter()
        .map(|t| (t.title.as_str(), t.href.as_str()))
        .collect();
    assert_eq!(
        toc,
        [
            ("Front matter", "page-1"),
            ("Capitulo 1", "page-2"),
            ("Capitulo 2", "page-3")
        ]
    );
}

#[test]
fn pdf_short_page_per_chapter_fallback_has_no_automatic_contents_list() {
    let book = ingest_pages(&[
        "Texto corrido da primeira pagina sem nenhum titulo.",
        "Texto corrido da segunda pagina sem nenhum titulo.",
        "Texto corrido da terceira pagina sem nenhum titulo.",
    ]);
    assert!(book.chapters.iter().all(|c| c.name.starts_with("Page ")));
    assert!(book.toc.is_empty());
}

#[test]
fn pdf_table_of_contents_page_never_becomes_chapters() {
    let book = ingest_pages(&[
        "Capitulo 1\nCapitulo 2\nCapitulo 3\nCapitulo 4",
        "Texto corrido da primeira pagina sem nenhum titulo.",
        "Texto corrido da segunda pagina sem nenhum titulo.",
        "Texto corrido da terceira pagina sem nenhum titulo.",
    ]);
    assert!(
        book.chapters.iter().all(|c| c.name.starts_with("Page ")),
        "{:?}",
        book.chapters.iter().map(|c| &c.name).collect::<Vec<_>>()
    );
}

#[test]
fn pdf_single_heading_like_line_keeps_page_chapters() {
    let book = ingest_pages(&[
        "Texto corrido da primeira pagina sem nenhum titulo.",
        "Capitulo 1\nUm unico titulo nao basta para dividir o livro.",
        "Texto corrido da terceira pagina sem nenhum titulo.",
    ]);
    assert!(book.chapters.iter().all(|c| c.name.starts_with("Page ")));
}

#[test]
fn pdf_single_entry_outline_is_treated_like_no_outline() {
    let source = fixture::pdf_with(
        true,
        &[
            "Capa do livro sintetico.",
            "Capitulo 1\nO primeiro capitulo comeca aqui com bastante texto.",
            "Mais texto do primeiro capitulo, continuando a historia.",
            "Capitulo 2\nO segundo capitulo comeca aqui com bastante texto.",
        ],
        |objects| {
            let only = objects
                .iter_mut()
                .find(|o| o.contains("/Title (First section)"))
                .unwrap();
            let next = only.find("/Next ").unwrap();
            let dest = only.find("/Dest ").unwrap();
            only.replace_range(next..dest, "");
            *only = only.replace("First section", "Capa");
        },
    );
    let book = converter_core::ingestion::pdf_text::PdfTextIngestion::from_bytes(
        std::path::Path::new("capa.pdf"),
        &source,
    )
    .unwrap();
    let names: Vec<&str> = book.chapters.iter().map(|c| c.name.as_str()).collect();
    assert_eq!(names, ["Front matter", "Capitulo 1", "Capitulo 2"]);
    assert_eq!(
        book.toc.len(),
        names.len(),
        "the degenerate outline is replaced by the automatic contents list"
    );
}

// Parse audit 2026-11-27: Word PDFs without an outline produced one "Page N" chapter per page.
#[test]
fn long_pdf_without_outline_gets_fixed_size_sections_titled_from_the_first_line() {
    let pages: Vec<String> = (1..=25)
        .map(|n| {
            let word: String = (0..4)
                .map(|k| (b'a' + ((n * 7 + k * 3) % 26) as u8) as char)
                .collect();
            format!("{word}{n}x\nTexto corrido da pagina {word} com frases para narrar.")
        })
        .collect();
    let refs: Vec<&str> = pages.iter().map(String::as_str).collect();
    let book = ingest_pages(&refs);
    let names: Vec<&str> = book.chapters.iter().map(|c| c.name.as_str()).collect();
    assert_eq!(names.len(), 3, "{names:?}");
    assert!(names.iter().all(|n| n.ends_with('x')), "{names:?}");
    assert_eq!(book.chapters[1].source_path, "page-11");
    assert!(book.chapters[1]
        .text
        .contains(&format!("pagina {}", &pages[19][..4])));
}

#[test]
fn oversized_heuristic_chapter_is_split_at_page_boundaries() {
    let body = "Frase de teste para o capitulo gigante. ".repeat(300);
    let mut pages = vec![format!("Capitulo 1\n{body}")];
    pages.extend((0..40).map(|n| format!("{}{n}\n{body}", "p".repeat(n % 7 + 1))));
    pages.push(format!("Capitulo 2\n{body}"));
    let refs: Vec<&str> = pages.iter().map(String::as_str).collect();
    let book = ingest_pages(&refs);
    assert!(
        book.chapters
            .iter()
            .all(|c| c.text.chars().count() < 336_000),
        "{:?}",
        book.chapters
            .iter()
            .map(|c| c.text.chars().count())
            .collect::<Vec<_>>()
    );
    assert!(book.chapters.len() > 2);
}

// Parse audit 2026-11-27 (P3): layout-tool slug lines ("Cap 00 ... .indd 2 04/07/2011") leaked
// into narration when they were not the first or last line of the page.
#[test]
fn pdf_layout_file_slug_lines_are_never_narrated() {
    let pages: Vec<String> = (1..=5)
        .map(|n| {
            format!(
                "Texto proprio {} da pagina com frases.\nCap 00_Livro.indd {n} 04/07/2011 10:2{n}:15\n{n}",
                ["alfa", "beta", "gama", "delta", "epsilon"][n - 1]
            )
        })
        .collect();
    let refs: Vec<&str> = pages.iter().map(String::as_str).collect();
    let book = ingest_pages(&refs);
    assert!(
        book.chapters.iter().all(|c| !c.text.contains(".indd")),
        "{:?}",
        book.chapters.iter().map(|c| &c.text).collect::<Vec<_>>()
    );
}

fn two_entry_outline_book(page_count: usize) -> converter_core::epub::Book {
    // The fixture outline points at pages 1 and 3 whatever the document length.
    let pages: Vec<String> = (0..page_count)
        .map(|n| {
            let body = format!("Texto corrido {} do livro sintetico.", "a".repeat(n + 1));
            match n {
                4 => format!("Capitulo 1\n{body}"),
                14 => format!("Capitulo 2\n{body}"),
                _ => body,
            }
        })
        .collect();
    let refs: Vec<&str> = pages.iter().map(String::as_str).collect();
    converter_core::ingestion::pdf_text::PdfTextIngestion::from_bytes(
        std::path::Path::new("sintetico.pdf"),
        &fixture::pdf(true, &refs),
    )
    .unwrap()
}

#[test]
fn pdf_outline_covering_only_the_first_pages_is_treated_like_no_outline() {
    let book = two_entry_outline_book(30);
    let names: Vec<&str> = book.chapters.iter().map(|c| c.name.as_str()).collect();
    assert_eq!(names, ["Front matter", "Capitulo 1", "Capitulo 2"]);
    assert_eq!(book.toc.len(), names.len());
}

#[test]
fn pdf_outline_reaching_a_tenth_of_the_document_is_kept() {
    let book = two_entry_outline_book(20);
    let names: Vec<&str> = book.chapters.iter().map(|c| c.name.as_str()).collect();
    assert_eq!(names, ["First section", "Second section"]);
}

#[test]
fn pdf_sentences_cut_by_a_page_break_stay_in_one_paragraph() {
    // Outline sections cover pages 1-2 and 3-4, as in the metadata test above.
    let session = open_bytes(&fixture::pdf(
        true,
        &[
            "The river kept rising while the",
            "village slept through the night.",
            "Nobody expected such a libera-",
            "tion from the old routine.",
        ],
    ))
    .unwrap();
    let chapters = &session.metadata().chapters;
    assert_eq!(
        chapters[0].text,
        "The river kept rising while the village slept through the night."
    );
    assert_eq!(
        chapters[1].text,
        "Nobody expected such a liberation from the old routine."
    );
}

#[test]
fn pdf_page_break_after_a_finished_sentence_stays_a_paragraph_break() {
    let session = open_bytes(&fixture::pdf(
        true,
        &[
            "The night ended.",
            "morning came.",
            "A heading",
            "Body text.",
        ],
    ))
    .unwrap();
    let chapters = &session.metadata().chapters;
    assert_eq!(chapters[0].text, "The night ended.\n\nmorning came.");
    assert_eq!(chapters[1].text, "A heading\n\nBody text.");
}

/// PDF-IMAGE-PAGE-BLOCKS-BOOK: no kind of image-only page may reject a book that has text.
fn texts_with_image_page(position: usize, content: &'static str) -> Vec<u8> {
    let texts = [
        "Primeira pagina com texto proprio e suficiente para narrar.",
        "Segunda pagina com outro texto bem diferente do primeiro.",
        "Terceira pagina fala de outra coisa totalmente distinta.",
        "Quarta pagina continua a historia com mais algumas palavras.",
        "Quinta pagina fecha o livro com um ultimo paragrafo longo.",
        "",
    ];
    fixture::pdf_with(false, &texts, |objects| {
        let page = 2 + position * 2;
        objects[page + 1] = format!(
            "<< /Length {} >>\nstream\n{content}\nendstream",
            content.len()
        );
    })
}

fn assert_book_survives(source: Vec<u8>) {
    let session = open_bytes(&source).expect("an image-only page must not reject the book");
    let chapters = &session.metadata().chapters;
    assert!(chapters.iter().any(|c| c.text.contains("Primeira pagina")));
    assert!(chapters.iter().any(|c| c.text.contains("Quinta pagina")));
}

#[test]
fn pdf_inline_image_page_does_not_reject_the_book() {
    assert_book_survives(texts_with_image_page(
        5,
        "q 100 0 0 100 20 20 cm BI /W 2 /H 2 /CS /G /BPC 8 ID \u{1}\u{0}EI\u{ff}\u{fe} EI Q",
    ));
}

#[test]
fn pdf_page_with_unparseable_content_does_not_reject_the_book() {
    assert_book_survives(texts_with_image_page(5, "q 100 0 0 [[[ /Im0 Do ((( Q"));
}

#[test]
fn pdf_page_with_only_a_form_xobject_does_not_reject_the_book() {
    assert_book_survives(texts_with_image_page(5, "/Fm0 Do"));
}

struct FakeOcr;
impl converter_core::ingestion::pdf_text::PageOcr for FakeOcr {
    fn recognize(&self, page_number: u32) -> Option<String> {
        (page_number == 6).then(|| "Texto reconhecido pelo OCR do cliente na sexta pagina.".into())
    }
}

#[test]
fn pdf_image_page_is_read_by_the_client_ocr_hook_and_skipped_without_it() {
    let source = texts_with_image_page(5, "/Fm0 Do");
    let path = std::path::Path::new("book.pdf");
    let with = converter_core::ingestion::pdf_text::PdfTextIngestion::from_bytes_with_ocr(
        path,
        &source,
        &|| false,
        Some(&FakeOcr),
    )
    .unwrap();
    assert!(with
        .chapters
        .iter()
        .any(|c| c.text.contains("reconhecido pelo OCR")));
    assert_eq!(with.skipped_pages, 0);
    let without =
        converter_core::ingestion::pdf_text::PdfTextIngestion::from_bytes(path, &source).unwrap();
    assert!(!without.chapters.iter().any(|c| c.text.contains("OCR")));
    assert_eq!(without.skipped_pages, 1);
}

struct EveryPageOcr(std::cell::RefCell<Vec<u32>>);
impl converter_core::ingestion::pdf_text::PageOcr for EveryPageOcr {
    fn recognize(&self, page_number: u32) -> Option<String> {
        self.0.borrow_mut().push(page_number);
        Some("TEXTO DO OCR QUE NAO DEVE SUBSTITUIR NADA NESTA PAGINA.".into())
    }
}

/// PDF-TEXT-LISTEN-FROM-HERE-16E: a page with a text layer is never sent to the OCR and its
/// own text is never replaced; only the image-only page asks.
#[test]
fn pdf_text_page_is_never_ocr_read_nor_replaced() {
    let source = texts_with_image_page(5, "/Fm0 Do");
    let path = std::path::Path::new("book.pdf");
    let ocr = EveryPageOcr(Default::default());
    let book = converter_core::ingestion::pdf_text::PdfTextIngestion::from_bytes_with_ocr(
        path,
        &source,
        &|| false,
        Some(&ocr),
    )
    .unwrap();
    assert_eq!(*ocr.0.borrow(), vec![6]);
    let all: String = book.chapters.iter().map(|c| c.text.as_str()).collect();
    assert!(all.contains("Primeira pagina"), "{all}");
    assert!(all.contains("Quinta pagina"), "{all}");
    assert_eq!(all.matches("TEXTO DO OCR").count(), 1, "{all}");
}

/// PDF-AUTO-TOC-AND-TITLES: a decorative line is never a chapter title.
#[test]
fn pdf_without_outline_never_titles_a_chapter_with_a_decorative_line() {
    let mut pages: Vec<String> = Vec::new();
    for i in 0..14 {
        pages.push(if i % 10 == 0 {
            format!("✤✤✤\nA Chegada {i}\nTexto da pagina numero {i} com palavras suficientes para narrar.")
        } else {
            format!("Texto da pagina numero {i} com palavras suficientes para narrar.")
        });
    }
    let refs: Vec<&str> = pages.iter().map(String::as_str).collect();
    let book = ingest_pages(&refs);
    for chapter in &book.chapters {
        assert!(
            chapter.name.chars().any(char::is_alphanumeric),
            "decorative title: {:?}",
            chapter.name
        );
    }
    assert!(
        book.chapters[0].name.contains("A Chegada"),
        "{:?}",
        book.chapters[0].name
    );
}

#[test]
fn pdf_without_outline_names_marker_chapters_with_their_real_title() {
    let book = ingest_pages(&[
        "Capitulo 1\nA Chegada\nTexto da primeira pagina com palavras suficientes para narrar.",
        "Mais texto do primeiro capitulo com palavras suficientes para narrar.",
        "Capitulo 2\n✤✤✤\nTexto do segundo capitulo com palavras suficientes para narrar.",
    ]);
    let names: Vec<&str> = book.chapters.iter().map(|c| c.name.as_str()).collect();
    assert_eq!(names, ["Capitulo 1 — A Chegada", "Capitulo 2"]);
}

#[test]
fn pdf_without_outline_splits_chapters_at_titled_markers_on_one_line() {
    let body = "Texto corrido com palavras suficientes para narrar a pagina inteira.";
    let heading = |line: &str| format!("{line}\n{body}");
    let mut pages = vec![body.to_string()];
    for line in [
        "Capitulo 1 - A chegada",
        "Capitulo 2 - O porto antigo",
        // One heading of the sequence lost its leading word.
        "3 - A travessia",
        "Capitulo 4 - Vento norte!",
    ] {
        pages.push(heading(line));
        pages.extend([body.to_string(), body.to_string(), body.to_string()]);
    }
    // A numbered list item out of sequence is prose, not a chapter.
    pages.push(heading("1 - primeiro item da lista"));
    let refs: Vec<&str> = pages.iter().map(String::as_str).collect();
    let book = ingest_pages(&refs);
    let names: Vec<&str> = book.chapters.iter().map(|c| c.name.as_str()).collect();
    assert_eq!(
        names,
        [
            "Front matter",
            "Capitulo 1 - A chegada",
            "Capitulo 2 - O porto antigo",
            "3 - A travessia",
            "Capitulo 4 - Vento norte!"
        ]
    );
    let contents: Vec<&str> = book.toc.iter().map(|item| item.title.as_str()).collect();
    assert_eq!(contents, names);
}

/// PDF-FRONT-MATTER-L10N: the synthetic opening section follows the book language, like the
/// "Capítulo N" names of untitled EPUB chapters.
#[test]
fn pdf_front_matter_is_named_in_the_book_language() {
    let pages = [
        "Prefacio do autor com texto longo o bastante.",
        "Capitulo 1\nO primeiro capitulo comeca aqui com bastante texto.",
        "Mais texto do primeiro capitulo, continuando a historia.",
        "Capitulo 2\nO segundo capitulo comeca aqui com bastante texto.",
    ];
    for (declared, expected) in [
        ("pt-BR", "Páginas iniciais"),
        ("es", "Páginas preliminares"),
        ("fr", "Pages liminaires"),
        ("it", "Pagine iniziali"),
        ("de", "Vorspann"),
        ("en-US", "Front matter"),
    ] {
        for outline in [false, true] {
            let source = fixture::pdf_with(outline, &pages, |objects| {
                for object in objects.iter_mut() {
                    *object = object.replace("/Lang (pt-BR)", &format!("/Lang ({declared})"));
                    // The outline opens after the first page, so the front matter is synthetic.
                    if object.contains("/Title (First section)") {
                        *object = object.replace("/Dest [3 0 R /Fit]", "/Dest [5 0 R /Fit]");
                    }
                }
            });
            let book = converter_core::book_input::parse_book_source_with_cancel(
                std::path::Path::new("front.pdf"),
                &source,
                &|| false,
            )
            .unwrap();
            assert_eq!(
                book.chapters[0].name, expected,
                "{declared} outline={outline}"
            );
        }
    }
}

// `'` and `"` move to the next line and show text; both are common text-showing operators.
#[test]
fn pdf_reads_text_shown_with_the_quote_operators() {
    let source = fixture::pdf_with(false, &["x", "x", "x"], |objects| {
        for (page, content) in [
            (2, "BT /F1 12 Tf 50 700 Td 20 TL (The keeper watched the waves.) ' (A girl measured the island map.) ' ET"),
            (4, "BT /F1 12 Tf 50 700 Td 20 TL 0 0 (The boatman remembered the harbour.) \" ET"),
        ] {
            objects[page + 1] = format!(
                "<< /Length {} >>\nstream\n{content}\nendstream",
                content.len()
            );
        }
    });

    let session = open_bytes(&source).expect("quote operators carry readable text");

    let text: String = session
        .metadata()
        .chapters
        .iter()
        .map(|chapter| chapter.text.as_str())
        .collect::<Vec<_>>()
        .join("\n");
    assert!(text.contains("The keeper watched the waves."), "{text}");
    assert!(text.contains("A girl measured the island map."), "{text}");
    assert!(
        text.contains("The boatman remembered the harbour."),
        "{text}"
    );
}
