use std::env;
use std::ffi::{c_char, c_void, CStr, CString};
use std::mem;
use std::path::{Path, PathBuf};
use std::ptr;
use std::sync::{Mutex, OnceLock};

mod abbreviation;
mod clause;
mod speech_text;

pub use abbreviation::continues_after_full_stop;

#[cfg(test)]
mod prosody_tests;

const PIPER_ESPEAKNG_DATA_DIRECTORY: &str = "PIPER_ESPEAKNG_DATA_DIRECTORY";
const ESPEAKNG_DATA_DIR_NAME: &str = "espeak-ng-data";

#[derive(Debug, Clone)]
pub struct ESpeakError(pub String);

impl std::error::Error for ESpeakError {}

impl std::fmt::Display for ESpeakError {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        write!(f, "eSpeak-ng error: {}", self.0)
    }
}

pub type ESpeakResult<T> = Result<T, ESpeakError>;

static ESPEAK_INIT: OnceLock<ESpeakResult<()>> = OnceLock::new();
// Voice selection, decoder state and the returned C buffer are process-global.
static PHONEMIZATION: Mutex<()> = Mutex::new(());
static ESPEAK_DATA_DIRECTORY: OnceLock<PathBuf> = OnceLock::new();

/// Configure the bundle directory containing `espeak-ng-data` before synthesis.
pub fn set_espeak_data_directory(directory: impl AsRef<Path>) -> ESpeakResult<()> {
    let directory = directory.as_ref().to_path_buf();
    if !directory
        .join(ESPEAKNG_DATA_DIR_NAME)
        .join("phontab")
        .is_file()
    {
        return Err(ESpeakError(format!(
            "eSpeak-ng data is missing from {}",
            directory.display()
        )));
    }
    if let Some(current) = ESPEAK_DATA_DIRECTORY.get() {
        return if current == &directory {
            Ok(())
        } else {
            Err(ESpeakError(
                "eSpeak-ng data directory is already configured".into(),
            ))
        };
    }
    ESPEAK_DATA_DIRECTORY.set(directory).map_err(|_| {
        ESpeakError("eSpeak-ng was initialized before its data directory was configured".into())
    })
}

fn init_espeak() -> ESpeakResult<()> {
    let data_dir = locate_espeak_data();
    // Keep the CString alive until after Initialize returns.
    let path_cstr = data_dir
        .as_ref()
        .and_then(|p| CString::new(p.to_string_lossy().as_ref()).ok());
    let path_ptr = path_cstr.as_ref().map_or(ptr::null(), |c| c.as_ptr());

    let resolved_data_directory = || unsafe {
        let mut resolved: *const c_char = ptr::null();
        espeak_rs_sys::espeak_Info(&mut resolved);
        if resolved.is_null() {
            None
        } else {
            Some(CStr::from_ptr(resolved).to_string_lossy().into_owned())
        }
    };
    let (sample_rate, resolved_before_initialize, resolved_after_initialize) = unsafe {
        espeak_rs_sys::espeak_ng_InitializePath(path_ptr);
        let before = resolved_data_directory();
        let sample_rate = espeak_rs_sys::espeak_Initialize(
            espeak_rs_sys::espeak_AUDIO_OUTPUT_AUDIO_OUTPUT_RETRIEVAL,
            0,
            path_ptr,
            espeak_rs_sys::espeakINITIALIZE_DONT_EXIT as i32,
        );
        (sample_rate, before, resolved_data_directory())
    };

    if sample_rate <= 0 {
        let configured = data_dir.as_ref().map(|path| {
            format!(
                "{} (data={}, phontab={})",
                path.display(),
                path.join(ESPEAKNG_DATA_DIR_NAME).is_dir(),
                path.join(ESPEAKNG_DATA_DIR_NAME).join("phontab").is_file()
            )
        });
        Err(ESpeakError(format!(
            "Failed to initialize eSpeak-ng (code {sample_rate}, configured={configured:?}, resolved_before={resolved_before_initialize:?}, resolved_after={resolved_after_initialize:?}). \
            Try setting `{PIPER_ESPEAKNG_DATA_DIRECTORY}` to the directory containing `{ESPEAKNG_DATA_DIR_NAME}`."
        )))
    } else {
        Ok(())
    }
}

fn locate_espeak_data() -> Option<PathBuf> {
    // 1. An explicit app-bundle path takes precedence over inherited process state.
    if let Some(dir) = ESPEAK_DATA_DIRECTORY.get() {
        return Some(dir.clone());
    }
    // 2. Environment variable
    if let Ok(dir) = env::var(PIPER_ESPEAKNG_DATA_DIRECTORY) {
        let p = PathBuf::from(dir);
        if p.join(ESPEAKNG_DATA_DIR_NAME).exists() {
            return Some(p);
        }
    }
    // 3. Current working directory
    if let Ok(cwd) = env::current_dir() {
        if cwd.join(ESPEAKNG_DATA_DIR_NAME).exists() {
            return Some(cwd);
        }
    }
    // 4. Directory of the current executable
    if let Ok(exe) = env::current_exe() {
        if let Some(dir) = exe.parent() {
            if dir.join(ESPEAKNG_DATA_DIR_NAME).exists() {
                return Some(dir.to_path_buf());
            }
        }
    }
    None
}

/// Strip inline language-switch markers of the form `(xx)` that espeak inserts
/// when the text contains words from a different language than the active voice.
fn strip_lang_switches(s: &str) -> String {
    let mut out = String::with_capacity(s.len());
    let mut depth: usize = 0;
    for c in s.chars() {
        match c {
            '(' => depth += 1,
            ')' => depth = depth.saturating_sub(1),
            _ if depth == 0 => out.push(c),
            _ => {}
        }
    }
    out
}

/// Convert `text` to IPA phonemes using the given espeak-ng voice/language.
///
/// eSpeak returns IPA and clause metadata separately. Restore Piper's punctuation
/// tokens from that metadata and emit one `String` per sentence.
///
/// Inline language-switch markers (`(en)`, `(ar)`, …) are always stripped.
pub fn text_to_phonemes(
    text: &str,
    language: &str,
    phoneme_separator: Option<char>,
) -> ESpeakResult<Vec<String>> {
    let _transaction = PHONEMIZATION
        .lock()
        .map_err(|_| ESpeakError("Phonemization state is poisoned".into()))?;
    // Ensure the library is initialised exactly once.
    ESPEAK_INIT
        .get_or_init(init_espeak)
        .as_ref()
        .map_err(|e| e.clone())?;

    let lang_cstr = CString::new(language)
        .map_err(|_| ESpeakError("Language name contains a null byte".into()))?;
    let set_voice = unsafe { espeak_rs_sys::espeak_SetVoiceByName(lang_cstr.as_ptr()) };
    if set_voice != espeak_rs_sys::espeak_ERROR_EE_OK {
        return Err(ESpeakError(format!("Failed to set voice: `{language}`")));
    }

    let phoneme_mode = match phoneme_separator {
        Some(c) => ((c as u32) << 8) | espeak_rs_sys::espeakINITIALIZE_PHONEME_IPA,
        None => espeak_rs_sys::espeakINITIALIZE_PHONEME_IPA,
    } as i32;

    let text = speech_text::for_speech(text);
    let mut sentences: Vec<String> = Vec::new();
    let mut current = String::new();

    for line in text.lines() {
        let text_cstr =
            CString::new(line).map_err(|_| ESpeakError("Text contains a null byte".into()))?;

        // espeak advances this pointer clause by clause, setting it to null when done.
        let base = text_cstr.as_ptr();
        let mut text_ptr: *const c_char = base;
        let mut clause_start = 0;

        while !text_ptr.is_null() {
            let mut terminator = 0;
            let clause = unsafe {
                let res = espeak_rs_sys::espeak_TextToPhonemesWithTerminator(
                    &mut text_ptr as *mut *const c_char as *mut *const c_void,
                    espeak_rs_sys::espeakCHARS_UTF8 as i32,
                    phoneme_mode,
                    &mut terminator,
                );
                if res.is_null() {
                    return Err(ESpeakError("Failed to translate clause".into()));
                }
                CStr::from_ptr(res).to_string_lossy().into_owned()
            };

            let clause = strip_lang_switches(&clause);
            if clause.is_empty() {
                continue;
            }

            current.push_str(&clause);

            let clause_end = if text_ptr.is_null() {
                line.len()
            } else {
                (text_ptr as usize).saturating_sub(base as usize)
            };
            let source = line.get(clause_start..clause_end).unwrap_or_default();
            let rest = line.get(clause_end..).unwrap_or_default();
            clause_start = clause_end;
            // "Sr." before a name is a full stop eSpeak reports as a sentence end. The clause
            // starts one character late (eSpeak reads ahead), so the word before the full stop
            // is read from the whole line, not from this clause alone.
            if terminator & 0x000f_ffff == clause::PERIOD
                && abbreviation::continues_after_full_stop(
                    line.get(..clause_end).unwrap_or(source),
                    rest,
                )
            {
                current.push(' ');
                continue;
            }

            if clause::append_terminator(&mut current, terminator) {
                sentences.push(mem::take(&mut current));
            } else if !current.ends_with(' ') {
                // A clause eSpeak cut itself (full buffer) carries no punctuation, but its
                // last word must not fuse with the first word of the next clause.
                current.push(' ');
            }
        }

        // Flush any trailing content that didn't end with sentence punctuation.
        if !current.is_empty() {
            sentences.push(mem::take(&mut current).trim_end().to_owned());
        }
    }

    Ok(sentences)
}

// ==============================

#[cfg(test)]
mod tests {
    use super::*;

    const TEXT_ALICE: &str =
        "Who are you? said the Caterpillar. Replied Alice , rather shyly, I hardly know, sir!";

    #[test]
    fn test_basic_en() -> ESpeakResult<()> {
        let phonemes = text_to_phonemes("test", "en-US", None)?.join("");
        assert_eq!(phonemes, "tˈɛst");
        Ok(())
    }

    #[test]
    fn test_it_splits_sentences() -> ESpeakResult<()> {
        let phonemes = text_to_phonemes(TEXT_ALICE, "en-US", None)?;
        assert_eq!(phonemes.len(), 3);
        Ok(())
    }

    #[test]
    fn test_it_adds_phoneme_separator() -> ESpeakResult<()> {
        let phonemes = text_to_phonemes("test", "en-US", Some('_'))?.join("");
        assert_eq!(phonemes, "t_ˈɛ_s_t");
        Ok(())
    }

    #[test]
    fn test_it_preserves_clause_breakers() -> ESpeakResult<()> {
        let phonemes = text_to_phonemes(TEXT_ALICE, "en-US", None)?.join("");
        for c in ['.', ',', '?', '!'] {
            assert!(phonemes.contains(c), "Clause breaker `{c}` not preserved");
        }
        Ok(())
    }

    #[test]
    fn test_arabic() -> ESpeakResult<()> {
        let phonemes = text_to_phonemes("مَرْحَبَاً بِكَ أَيُّهَا الْرَّجُلْ", "ar", None)?.join("");
        assert!(!phonemes.is_empty());
        assert!(phonemes.contains('ħ'));
        assert!(phonemes.contains('ʒ'));
        Ok(())
    }

    #[test]
    fn test_lang_switch_markers_stripped() -> ESpeakResult<()> {
        // Mixed-language text: espeak inserts (en)/(ar) markers; we always strip them.
        let phonemes = text_to_phonemes("Hello معناها مرحباً", "ar", None)?.join("");
        assert!(!phonemes.contains("(en)"));
        assert!(!phonemes.contains("(ar)"));
        Ok(())
    }

    /// Piper 1.5 voices (for example the retrained pt_BR-faber-medium) learned the
    /// phonemes of eSpeak NG 724808c. The expected strings are piper-tts 1.5.0 and
    /// 1.8.0 `EspeakPhonemizer().phonemize("pt-br", ...)` output, joined per sentence.
    #[test]
    fn test_pt_br_matches_piper_15_phonemizer() -> ESpeakResult<()> {
        let phonemes =
            text_to_phonemes("Há maior mal do que a deificação do prazer?", "pt-br", None)?
                .join("");
        assert_eq!(
            phonemes,
            "a ma\u{26a}\u{2b2}\u{2c8}\u{254}\u{27e} m\u{2c8}a\u{28a} d\u{28a} k\u{26a}\u{2b2} a \
             d\u{2cc}e\u{26a}fikas\u{2c8}\u{250}\u{303}\u{28a}\u{303} d\u{28a} p\u{27e}az\u{2c8}e\u{27e}?"
        );

        let phonemes =
            text_to_phonemes("Mal, papel, gentil, cidade, tarde.", "pt-br", None)?.join("");
        for word in [
            "m\u{2c8}a\u{28a}",
            "pap\u{2c8}\u{25b}\u{28a}",
            "t\u{283}\u{2c8}i\u{28a}",
            "t\u{2c8}a\u{27e}d\u{292}\u{26a}",
        ] {
            assert!(
                phonemes.contains(word),
                "`{word}` missing from {phonemes:?}"
            );
        }
        Ok(())
    }

    /// eSpeak reads one character past each clause, so after a comma or an earlier
    /// sentence the abbreviation itself is split between two clauses ("D" | "r. P").
    #[test]
    fn abbreviation_after_a_comma_or_a_sentence_does_not_end_the_sentence() -> ESpeakResult<()> {
        let one = text_to_phonemes("Ontem, Dr. Pedro chegou.", "pt-br", None)?;
        assert_eq!(one.len(), 1, "{one:?}");
        let two = text_to_phonemes("Dra. Ana saiu. Prof. Lima ficou.", "pt-br", None)?;
        assert_eq!(two.len(), 2, "{two:?}");
        Ok(())
    }

    #[test]
    fn dividers_ornaments_and_clock_times_are_not_spelled_out() -> ESpeakResult<()> {
        let said = |text: &str| text_to_phonemes(text, "pt-br", None).map(|s| s.join("|"));
        for divider in ["\u{2724}\u{2724}\u{2724}", "* * *", "***", "\u{2766}"] {
            assert_eq!(
                said(&format!("Ele saiu.\n{divider}\nElla voltou."))?,
                said("Ele saiu.\nElla voltou.")?,
                "{divider}"
            );
        }
        assert_eq!(
            said("Fim \u{2724}\u{2724} Come\u{e7}o.")?,
            said("Fim Come\u{e7}o.")?
        );
        assert_eq!(
            said("Saiu \u{e0}s 10h30.")?,
            said("Saiu \u{e0}s 10 horas e 30.")?
        );
        assert_eq!(said("Voltou \u{e0}s 1h.")?, said("Voltou \u{e0}s 1 hora.")?);
        Ok(())
    }

    #[test]
    fn test_line_splitting() -> ESpeakResult<()> {
        let phonemes = text_to_phonemes("Hello\nThere\nAnd\nWelcome", "en-US", None)?;
        assert_eq!(phonemes.len(), 4);
        Ok(())
    }
}
