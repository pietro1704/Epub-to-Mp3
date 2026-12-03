//! Text that eSpeak would read out loud although a listener should not hear it.
//!
//! Applied to the text handed to the phonemizer only; the reader's text and the sentence
//! marks keep the original characters.
//!
//! - Ornaments (dingbats, geometric shapes, emoji ...) and lines made only of rule or
//!   asterisk characters are scene-break decoration: eSpeak spells every glyph ("simbolo
//!   dois sete dois quatro", "asterisco"), which turns one divider into half a minute of
//!   noise inside one unbroken synthesis piece.
//! - Pt-BR clock times such as "10h30": eSpeak spells the letter ("dez aga trinta").
use std::borrow::Cow;

fn is_ornament(c: char) -> bool {
    matches!(c as u32,
        0x2042 | 0x2055 | 0x203B // asterism, flower punctuation mark, reference mark
        | 0x2500..=0x259F // box drawing, block elements
        | 0x25A0..=0x25FF // geometric shapes
        | 0x2600..=0x27BF // miscellaneous symbols, dingbats
        | 0x2B00..=0x2BFF // miscellaneous symbols and arrows
        | 0x1F300..=0x1FAFF // pictographs and emoji
        | 0xFE0F // emoji variation selector
    )
}

fn is_rule_character(c: char) -> bool {
    c.is_whitespace()
        || is_ornament(c)
        || matches!(
            c,
            '*' | '-' | '_' | '=' | '~' | '\u{b7}' | '\u{2022}' | '\u{2013}' | '\u{2014}'
        )
}

fn is_divider_line(line: &str) -> bool {
    !line.trim().is_empty() && line.chars().all(is_rule_character)
}

/// "10h30" -> "10 horas e 30", "1h" -> "1 hora". Anything else is left alone.
fn clock_times(line: &str) -> Cow<'_, str> {
    if !line.contains('h') {
        return Cow::Borrowed(line);
    }
    let chars: Vec<char> = line.chars().collect();
    let number = |from: usize, to: usize| -> u32 {
        chars[from..to]
            .iter()
            .collect::<String>()
            .parse()
            .unwrap_or(u32::MAX)
    };
    let mut out = String::with_capacity(line.len() + 16);
    let mut changed = false;
    let mut i = 0;
    while i < chars.len() {
        if chars[i].is_ascii_digit() && (i == 0 || !chars[i - 1].is_alphanumeric()) {
            let digits = chars[i..].iter().take_while(|c| c.is_ascii_digit()).count();
            let after = i + digits;
            if digits <= 2 && chars.get(after) == Some(&'h') {
                let hours = number(i, after);
                let minutes_at = after + 1;
                let minute_digits = chars[minutes_at..]
                    .iter()
                    .take_while(|c| c.is_ascii_digit())
                    .count();
                if minute_digits == 0 || minute_digits == 2 {
                    let end = minutes_at + minute_digits;
                    let minutes = if minute_digits == 2 {
                        number(minutes_at, end)
                    } else {
                        0
                    };
                    if hours <= 24
                        && minutes <= 59
                        && !chars.get(end).is_some_and(|c| c.is_alphanumeric())
                    {
                        let unit = if hours == 1 { "hora" } else { "horas" };
                        out.push_str(&format!("{hours} {unit}"));
                        if minutes > 0 {
                            out.push_str(&format!(" e {minutes}"));
                        }
                        changed = true;
                        i = end;
                        continue;
                    }
                }
            }
        }
        out.push(chars[i]);
        i += 1;
    }
    if changed {
        Cow::Owned(out)
    } else {
        Cow::Borrowed(line)
    }
}

/// The text eSpeak should read: ornaments and divider lines become blanks, clock times words.
pub(crate) fn for_speech(text: &str) -> Cow<'_, str> {
    if !text.chars().any(|c| is_ornament(c) || c == '*' || c == 'h') {
        return Cow::Borrowed(text);
    }
    let lines: Vec<String> = text
        .split('\n')
        .map(|line| {
            if is_divider_line(line) {
                return String::new();
            }
            let line: String = line
                .chars()
                .map(|c| if is_ornament(c) { ' ' } else { c })
                .collect();
            clock_times(&line).into_owned()
        })
        .collect();
    Cow::Owned(lines.join("\n"))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn dividers_and_ornaments_are_blanked_and_clock_times_become_words() {
        assert_eq!(
            for_speech("A\n\u{2724}\u{2724}\u{2724} \u{2724}\nB"),
            "A\n\nB"
        );
        assert_eq!(for_speech("A\n* * *\nB"), "A\n\nB");
        assert_eq!(for_speech("Fim \u{2724} Come\u{e7}o"), "Fim   Come\u{e7}o");
        assert_eq!(
            for_speech("as 10h30 e 1h e 7h05."),
            "as 10 horas e 30 e 1 hora e 7 horas e 5."
        );
        for untouched in [
            "Ele viu 5 * 3 vezes.",
            "o hotel as 25h",
            "10hz",
            "a10h",
            "10h300",
        ] {
            assert_eq!(for_speech(untouched), untouched);
        }
    }
}
