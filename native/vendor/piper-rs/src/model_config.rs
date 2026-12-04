//! Piper JSON configuration, independent of ONNX session initialization.
use serde::Deserialize;
use std::collections::HashMap;

#[derive(Deserialize)]
pub struct AudioConfig {
    pub sample_rate: u32,
}

#[derive(Deserialize)]
pub struct ESpeakConfig {
    pub voice: String,
}

#[derive(Deserialize, Clone)]
pub struct InferenceConfig {
    pub noise_scale: f32,
    pub length_scale: f32,
    pub noise_w: f32,
}

#[derive(Deserialize)]
#[serde(try_from = "ModelConfigFields")]
pub struct ModelConfig {
    pub audio: AudioConfig,
    pub espeak: ESpeakConfig,
    pub inference: InferenceConfig,
    pub num_speakers: u32,
    pub speaker_id_map: HashMap<String, i64>,
    /// Single-codepoint phonemes.
    pub phoneme_id_map: HashMap<char, Vec<i64>>,
    /// Multi-codepoint phonemes (Piper 1.5 diphthongs such as `aɪ`), keyed by codepoints.
    pub multi_phoneme_id_map: HashMap<Vec<char>, Vec<i64>>,
    /// Adjacent codepoints merged into one phoneme before lookup, longest match first.
    /// Empty for voices without `vowel_clusters`, which keep per-codepoint lookup.
    pub vowel_clusters: Vec<Vec<char>>,
}

// Piper's single-speaker exports may omit the optional name-to-ID mapping.
// Preserve the required mapping for multi-speaker exports and reject malformed
// present values through serde rather than silently discarding voice identity.
#[derive(Deserialize)]
struct ModelConfigFields {
    audio: AudioConfig,
    espeak: ESpeakConfig,
    inference: InferenceConfig,
    num_speakers: u32,
    speaker_id_map: Option<HashMap<String, i64>>,
    phoneme_id_map: HashMap<String, Vec<i64>>,
    #[serde(default)]
    vowel_clusters: Option<Vec<Vec<String>>>,
}

impl TryFrom<ModelConfigFields> for ModelConfig {
    type Error = &'static str;

    fn try_from(fields: ModelConfigFields) -> Result<Self, Self::Error> {
        let speaker_id_map = match fields.speaker_id_map {
            Some(mapping) => mapping,
            None if fields.num_speakers == 1 => HashMap::new(),
            None => return Err("Multi-speaker models require speaker_id_map"),
        };
        let mut phoneme_id_map = HashMap::new();
        let mut multi_phoneme_id_map = HashMap::new();
        for (key, ids) in fields.phoneme_id_map {
            let codepoints: Vec<char> = key.chars().collect();
            match codepoints.as_slice() {
                [] => return Err("phoneme_id_map keys must not be empty"),
                [single] => {
                    phoneme_id_map.insert(*single, ids);
                }
                _ => {
                    multi_phoneme_id_map.insert(codepoints, ids);
                }
            }
        }
        // Like Piper 1.5: a cluster is the concatenation of its parts, and only
        // clusters of two or more codepoints merge anything.
        let mut vowel_clusters: Vec<Vec<char>> = fields
            .vowel_clusters
            .unwrap_or_default()
            .into_iter()
            .map(|parts| parts.concat().chars().collect::<Vec<char>>())
            .filter(|cluster| cluster.len() >= 2)
            .collect();
        vowel_clusters.sort_by(|a, b| b.len().cmp(&a.len()));
        Ok(Self {
            audio: fields.audio,
            espeak: fields.espeak,
            inference: fields.inference,
            num_speakers: fields.num_speakers,
            speaker_id_map,
            phoneme_id_map,
            multi_phoneme_id_map,
            vowel_clusters,
        })
    }
}

/// Id of a token that only plans a pause: the ellipsis, which the voice has no phoneme for.
/// Pause planning reads it; inference never sees it.
pub const PAUSE_ONLY: i64 = -1;
const ELLIPSIS: char = '…';

/// `(first codepoint, id)` of each phoneme the voice knows, plus a [`PAUSE_ONLY`] ellipsis, in input order. With
/// `vowel_clusters`, adjacent codepoints forming a cluster become one phoneme
/// (longest match first, as in Piper 1.5); unknown phonemes are skipped.
pub fn phoneme_tokens(config: &ModelConfig, phonemes: &str) -> Vec<(char, i64)> {
    let single = |ch: &char| {
        config
            .phoneme_id_map
            .get(ch)
            .and_then(|v| v.first())
            .copied()
            .or_else(|| (*ch == ELLIPSIS).then_some(PAUSE_ONLY))
    };
    if config.vowel_clusters.is_empty() {
        return phonemes
            .chars()
            .filter_map(|ch| single(&ch).map(|id| (ch, id)))
            .collect();
    }
    let codepoints: Vec<char> = phonemes.chars().collect();
    let mut tokens = Vec::with_capacity(codepoints.len());
    let mut i = 0;
    while i < codepoints.len() {
        let rest = &codepoints[i..];
        // Clusters are sorted longest first, so the first match is the longest.
        if let Some(cluster) = config.vowel_clusters.iter().find(|c| rest.starts_with(c)) {
            if let Some(id) = config
                .multi_phoneme_id_map
                .get(cluster)
                .and_then(|v| v.first())
            {
                tokens.push((cluster[0], *id));
            }
            i += cluster.len();
        } else {
            if let Some(id) = single(&codepoints[i]) {
                tokens.push((codepoints[i], id));
            }
            i += 1;
        }
    }
    tokens
}

#[cfg(test)]
mod tests {
    use super::*;

    fn fixture() -> serde_json::Value {
        serde_json::from_str(include_str!("config_fixtures/pt_BR-cadu-medium.json")).unwrap()
    }

    #[test]
    fn piper_single_speaker_configs_without_named_speakers_load() {
        for source in [
            include_str!("config_fixtures/pt_BR-cadu-medium.json"),
            include_str!("config_fixtures/pt_BR-jeff-medium.json"),
        ] {
            let parsed: ModelConfig = serde_json::from_str(source).unwrap();
            assert_eq!(parsed.num_speakers, 1);
            assert_eq!(parsed.audio.sample_rate, 22050);
            assert_eq!(parsed.espeak.voice, "pt-br");
            assert!(parsed.speaker_id_map.is_empty());
            assert!(!parsed.phoneme_id_map.is_empty());
        }
        let mut source = fixture();
        source["speaker_id_map"] = serde_json::Value::Null;
        let parsed: ModelConfig = serde_json::from_value(source).unwrap();
        assert!(parsed.speaker_id_map.is_empty());
    }

    #[test]
    fn piper_15_configs_keep_multi_codepoint_phonemes_and_vowel_clusters() {
        let parsed: ModelConfig = serde_json::from_str(include_str!(
            "config_fixtures/pt_BR-faber-medium-piper-1.5.json"
        ))
        .unwrap();
        assert_eq!(parsed.phoneme_id_map[&'a'], vec![14]);
        assert_eq!(parsed.multi_phoneme_id_map[&vec!['a', 'ɪ']], vec![161]);
        assert_eq!(parsed.multi_phoneme_id_map.len(), 5);
        assert_eq!(parsed.vowel_clusters.len(), 5);
        assert!(parsed
            .vowel_clusters
            .iter()
            .all(|cluster| cluster.len() == 2));
        for source in [
            include_str!("config_fixtures/pt_BR-cadu-medium.json"),
            include_str!("config_fixtures/pt_BR-jeff-medium.json"),
        ] {
            let parsed: ModelConfig = serde_json::from_str(source).unwrap();
            assert!(parsed.vowel_clusters.is_empty());
            assert!(parsed.multi_phoneme_id_map.is_empty());
        }
    }

    #[test]
    fn piper_single_speaker_empty_or_named_map_preserves_existing_exports() {
        let mut source = fixture();
        for mapping in [serde_json::json!({}), serde_json::json!({"Faber": 0})] {
            source["speaker_id_map"] = mapping.clone();
            let parsed: ModelConfig = serde_json::from_value(source.clone()).unwrap();
            assert_eq!(
                serde_json::to_value(parsed.speaker_id_map).unwrap(),
                mapping
            );
        }
        source["speaker_id_map"] = serde_json::json!({"Faber": "not an ID"});
        assert!(serde_json::from_value::<ModelConfig>(source).is_err());
    }

    #[test]
    fn piper_named_speakers_preserve_voice_identity_and_reject_malformed_maps() {
        let mut source = fixture();
        source["num_speakers"] = serde_json::json!(2);
        source["speaker_id_map"] = serde_json::json!({"first": 0, "second": 1});
        let parsed: ModelConfig = serde_json::from_value(source.clone()).unwrap();
        assert_eq!(parsed.speaker_id_map["first"], 0);
        assert_eq!(parsed.speaker_id_map["second"], 1);
        for invalid in [
            serde_json::Value::Null,
            serde_json::json!([]),
            serde_json::json!({"first": "wrong"}),
        ] {
            source["speaker_id_map"] = invalid;
            assert!(serde_json::from_value::<ModelConfig>(source.clone()).is_err());
        }
        source.as_object_mut().unwrap().remove("speaker_id_map");
        assert!(serde_json::from_value::<ModelConfig>(source).is_err());
    }

    /// BOS, then each phoneme and PAD, then EOS: the ids `model::phonemes_to_ids` builds.
    fn ids(config: &ModelConfig, phonemes: &str) -> Vec<i64> {
        let mut ids = vec![1];
        for (_, id) in phoneme_tokens(config, phonemes) {
            ids.extend([id, 0]);
        }
        ids.push(2);
        ids
    }

    const PIPER_15: &str = include_str!("config_fixtures/pt_BR-faber-medium-piper-1.5.json");

    fn config(source: serde_json::Value) -> ModelConfig {
        serde_json::from_value(source).unwrap()
    }

    #[test]
    fn piper_15_voices_merge_vowel_clusters_into_their_own_ids() {
        let source: serde_json::Value = serde_json::from_str(PIPER_15).unwrap();
        // "pai": BOS, p, ˈ, aɪ (161, not a=14 then ɪ=74), EOS; PAD (0) after each phoneme.
        assert_eq!(
            ids(&config(source.clone()), "pˈaɪ"),
            [1, 28, 0, 120, 0, 161, 0, 2]
        );
        // "lei": e then ɪ also merges; an unknown codepoint is still skipped.
        assert_eq!(ids(&config(source.clone()), "eɪ\u{2603}"), [1, 164, 0, 2]);
        // Without vowel_clusters a voice keeps per-codepoint lookup.
        let mut plain = source;
        plain.as_object_mut().unwrap().remove("vowel_clusters");
        assert_eq!(
            ids(&config(plain), "pˈaɪ"),
            [1, 28, 0, 120, 0, 14, 0, 74, 0, 2]
        );
    }

    #[test]
    fn longest_vowel_cluster_wins_and_tokens_keep_their_first_codepoint() {
        let mut source: serde_json::Value = serde_json::from_str(PIPER_15).unwrap();
        source["phoneme_id_map"]["aɪə"] = serde_json::json!([200]);
        source["vowel_clusters"] = serde_json::json!([["a", "ɪ"], ["a", "ɪ", "ə"]]);
        let voice = config(source);
        assert_eq!(ids(&voice, "aɪə"), [1, 200, 0, 2]);
        assert_eq!(
            phoneme_tokens(&voice, "aɪ.aɪə"),
            [('a', 161), ('.', 10), ('a', 200)]
        );
    }

    #[test]
    fn every_piece_starts_with_one_space_so_the_voice_keeps_a_short_first_word() {
        let source: serde_json::Value = serde_json::from_str(PIPER_15).unwrap();
        let config = config(source);
        // Without a lead the voice swallows the onset of an unstressed "na"/"no"/"da" that
        // opens a piece, so "na sua cinta" is heard as "a sua cinta". BOS, space (3), PAD.
        let lead = |phonemes: &str| {
            crate::model::ids_for_tokens(&config, &phoneme_tokens(&config, phonemes))
        };
        assert_eq!(lead("pˈaɪ"), [1, 3, 0, 28, 0, 120, 0, 161, 0, 2]);
        // A piece that already opens with a space keeps just that one.
        assert_eq!(lead(" pˈaɪ"), lead("pˈaɪ"));
    }

    #[test]
    fn the_ellipsis_is_a_pause_only_token_the_voice_never_hears() {
        let source: serde_json::Value = serde_json::from_str(PIPER_15).unwrap();
        let config = config(source);
        let tokens = phoneme_tokens(&config, "p…p");
        assert_eq!(tokens.iter().map(|(c, _)| *c).collect::<String>(), "p…p");
        assert_eq!(tokens[1].1, PAUSE_ONLY);
    }
}
