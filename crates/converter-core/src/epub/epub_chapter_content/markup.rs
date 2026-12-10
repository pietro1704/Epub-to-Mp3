//! Element classification and inline references shared by the projections.
use crate::epub::epub_package::local_name;
use quick_xml::events::Event;
use quick_xml::Reader;

pub(in crate::epub) fn first_heading(html: &str) -> Option<String> {
    let mut reader = Reader::from_str(html);
    let mut heading = false;
    let mut text = String::new();
    loop {
        match reader.read_event().ok()? {
            Event::Start(event) if is_heading(event.name().as_ref()) => heading = true,
            Event::Text(event) if heading => {
                text.push_str(&String::from_utf8_lossy(event.as_ref()))
            }
            Event::CData(event) if heading => {
                text.push_str(&String::from_utf8_lossy(event.as_ref()))
            }
            Event::GeneralRef(event) if heading => push_reference(&mut text, &event),
            Event::End(event) if heading && is_heading(event.name().as_ref()) => {
                let value = text.split_whitespace().collect::<Vec<_>>().join(" ");
                return (!value.is_empty()).then_some(value);
            }
            Event::Eof => return None,
            _ => {}
        }
    }
}

pub(super) fn is_heading(name: &[u8]) -> bool {
    let name = local_name(name);
    name.len() == 2 && name[0].eq_ignore_ascii_case(&b'h') && (b'1'..=b'6').contains(&name[1])
}
/// Append the character an XML reference stands for: the five predefined entities,
/// numeric references and `&nbsp;`. Any other name becomes a space so the words
/// around it are never joined.
pub(in crate::epub) fn push_reference(
    out: &mut String,
    reference: &quick_xml::events::BytesRef<'_>,
) {
    if let Ok(Some(character)) = reference.resolve_char_ref() {
        out.push(character);
        return;
    }
    let name = String::from_utf8_lossy(reference.as_ref());
    out.push_str(quick_xml::escape::resolve_predefined_entity(&name).unwrap_or(" "));
}

/// Elements that separate words without ending a paragraph.
pub(super) fn is_word_separator(name: &[u8]) -> bool {
    matches!(
        name,
        b"body" | b"caption" | b"figcaption" | b"img" | b"option"
    )
}

/// "1", "[3]", "*": the text of a footnote marker, as opposed to ordinal letters ("1º").
pub(in crate::epub) fn is_note_label(text: &str) -> bool {
    let text = text.trim();
    !text.is_empty()
        && text
            .chars()
            .all(|c| c.is_ascii_digit() || "[](),*†‡§".contains(c))
}

pub(super) fn attribute(
    event: &quick_xml::events::BytesStart<'_>,
    wanted: &[u8],
) -> Option<String> {
    event
        .attributes()
        .with_checks(false)
        .flatten()
        .find(|attribute| local_name(attribute.key.as_ref()) == wanted)
        .map(|attribute| String::from_utf8_lossy(&attribute.value).into_owned())
}

pub(super) fn is_block_element(name: &[u8]) -> bool {
    matches!(
        name,
        b"address"
            | b"article"
            | b"aside"
            | b"blockquote"
            | b"br"
            | b"div"
            | b"dl"
            | b"dt"
            | b"dd"
            | b"figure"
            | b"footer"
            | b"h1"
            | b"h2"
            | b"h3"
            | b"h4"
            | b"h5"
            | b"h6"
            | b"header"
            | b"hr"
            | b"li"
            | b"main"
            | b"nav"
            | b"ol"
            | b"p"
            | b"pre"
            | b"section"
            | b"table"
            | b"td"
            | b"th"
            | b"tr"
            | b"ul"
    )
}
