use ndarray::{Array1, Array2};
use ort::session::Session;
use ort::value::Tensor;

use crate::PiperError;
use crate::PiperResult;

pub const BOS: char = '^';
pub const EOS: char = '$';
pub const PAD: char = '_';

pub use crate::model_config::{phoneme_tokens, ModelConfig, PAUSE_ONLY};

/// How `ids_for_tokens` opens a piece: the leading space tokens it drops, and whether it puts one
/// space (and its PAD) after BOS. The voice swallows the onset of a short unstressed word that
/// opens an utterance ("na sua cinta" is heard as "a sua cinta", "no" as "o", "da" as "a"); one
/// space between BOS and the first phoneme keeps it. A second space makes the voice add a
/// syllable, so a piece that already opens with a space keeps just that one.
pub fn lead_shape(config: &ModelConfig, tokens: &[(char, i64)]) -> (usize, bool) {
    let Some(space) = config.phoneme_id_map.get(&' ').and_then(|v| v.first()).copied() else {
        return (0, false);
    };
    let dropped = tokens.iter().take_while(|(_, id)| *id == space).count();
    (dropped, dropped < tokens.len())
}

/// BOS, the lead space (see `lead_shape`), then each remaining token's id and PAD, then EOS.
pub fn ids_for_tokens(config: &ModelConfig, tokens: &[(char, i64)]) -> Vec<i64> {
    let map = &config.phoneme_id_map;
    let pad_id = *map.get(&PAD).and_then(|v| v.first()).unwrap_or(&0);
    let bos_id = *map.get(&BOS).and_then(|v| v.first()).unwrap_or(&0);
    let eos_id = *map.get(&EOS).and_then(|v| v.first()).unwrap_or(&0);

    let (dropped, lead) = lead_shape(config, tokens);
    let mut ids = Vec::with_capacity((tokens.len() + 2) * 2);
    ids.push(bos_id);
    if lead {
        ids.push(*map[&' '].first().unwrap_or(&0));
        ids.push(pad_id);
    }
    for (_, id) in tokens.iter().skip(dropped).filter(|(_, id)| *id != PAUSE_ONLY) {
        ids.push(*id);
        ids.push(pad_id);
    }
    ids.push(eos_id);
    ids
}

pub fn infer(
    session: &mut Session,
    config: &ModelConfig,
    ids: Vec<i64>,
    noise_scale: f32,
    length_scale: f32,
    noise_w: f32,
    speaker_id: i64,
    cancelled: &(dyn Fn() -> bool + Sync),
) -> PiperResult<(Vec<f32>, Option<Vec<f32>>)> {
    let input_len = ids.len();
    let input = Array2::<i64>::from_shape_vec((1, input_len), ids).unwrap();
    let input_lengths = Array1::<i64>::from_iter([input_len as i64]);
    let scales = Array1::<f32>::from_iter([noise_scale, length_scale, noise_w]);

    let input_t = Tensor::<i64>::from_array((
        [1, input_len],
        input.into_raw_vec_and_offset().0.into_boxed_slice(),
    ))
    .unwrap();
    let lengths_t = Tensor::<i64>::from_array((
        [1],
        input_lengths.into_raw_vec_and_offset().0.into_boxed_slice(),
    ))
    .unwrap();
    let scales_t =
        Tensor::<f32>::from_array(([3], scales.into_raw_vec_and_offset().0.into_boxed_slice()))
            .unwrap();

    let options = ort::session::run_options::RunOptions::new()
        .map_err(|error| PiperError::InferenceError(error.to_string()))?;
    // The monitor is joined on every path. Dropping the sender also releases it
    // if inference panics; no synthesis or cancellation thread is detached.
    let outputs = std::thread::scope(|scope| {
        let (finished, completion) = std::sync::mpsc::channel::<()>();
        let options = &options;
        let monitor = scope.spawn(move || loop {
            if cancelled() {
                return options.terminate();
            }
            match completion.recv_timeout(std::time::Duration::from_millis(10)) {
                Err(std::sync::mpsc::RecvTimeoutError::Timeout) => continue,
                _ => return Ok(()),
            }
        });
        let result = if config.num_speakers > 1 {
            let sid = Array1::<i64>::from_iter([speaker_id]);
            let sid_t = Tensor::<i64>::from_array((
                [1],
                sid.into_raw_vec_and_offset().0.into_boxed_slice(),
            ))
            .unwrap();
            session.run_with_options(ort::inputs![input_t, lengths_t, scales_t, sid_t], options)
        } else {
            session.run_with_options(ort::inputs![input_t, lengths_t, scales_t], options)
        };
        drop(finished);
        monitor
            .join()
            .map_err(|_| PiperError::InferenceError("Cancellation monitor panicked".into()))?
            .map_err(|error| {
                PiperError::InferenceError(format!("Cannot interrupt inference: {error}"))
            })?;
        result.map_err(|error| PiperError::InferenceError(format!("Inference failed: {error}")))
    })?;

    let (_, audio) = outputs[0]
        .try_extract_tensor::<f32>()
        .map_err(|e| PiperError::InferenceError(format!("Failed to extract output: {}", e)))?;

    // The second output exists only when the duration node was exposed at load.
    let durations = (outputs.len() > 1)
        .then(|| outputs[1].try_extract_tensor::<f32>().ok())
        .flatten()
        .map(|(_, frames)| frames.to_vec());

    Ok((audio.to_vec(), durations))
}

#[cfg(test)]
mod tests {
    use super::*;

    const PIPER_15: &str = include_str!("config_fixtures/pt_BR-faber-medium-piper-1.5.json");

    fn config() -> ModelConfig {
        serde_json::from_str(PIPER_15).unwrap()
    }

    fn ids(phonemes: &str) -> Vec<i64> {
        let config = config();
        ids_for_tokens(&config, &phoneme_tokens(&config, phonemes))
    }

    #[test]
    fn every_piece_starts_with_one_space_so_the_voice_keeps_a_short_first_word() {
        // BOS, space (3), PAD, then each phoneme and PAD, then EOS.
        assert_eq!(ids("pˈaɪ"), [1, 3, 0, 28, 0, 120, 0, 161, 0, 2]);
        // A piece that already opens with a space keeps just that one.
        assert_eq!(ids(" pˈaɪ"), ids("pˈaɪ"));
        assert_eq!(ids("  pˈaɪ"), ids("pˈaɪ"));
    }

    #[test]
    fn lead_shape_reports_what_the_alignment_must_skip() {
        let config = config();
        let tokens = phoneme_tokens(&config, "  pa");
        assert_eq!(lead_shape(&config, &tokens), (2, true));
        assert_eq!(lead_shape(&config, &[]), (0, false));
    }
}
