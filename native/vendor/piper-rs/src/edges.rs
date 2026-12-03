//! Silent edges of one inference. The voice pads every utterance with about 260 ms of digital
//! silence before the speech and a decaying tail of about 300 ms after it. When a sentence is
//! synthesized in several pieces those paddings would stack on the pause that is inserted
//! between the pieces, so the inner edges are cut back to one frame.

/// Frames whose RMS is below this are silent (about -55 dBFS, under the voice's own tail).
pub(crate) const SILENT_RMS: f32 = 0.0018;

/// Cuts leading (`lead`) and trailing (`tail`) silent frames of `hop` samples from `samples`,
/// keeping one frame of each edge, and removes the same frames from `durations` (frames per
/// input id; empty when the voice reports none), front to back and back to front. A piece
/// without speech is left as it is.
pub(crate) fn trim_edges(
    samples: &mut Vec<f32>,
    durations: &mut [f32],
    hop: usize,
    lead: bool,
    tail: bool,
) {
    let frames = samples.len().checked_div(hop).unwrap_or(0);
    let silent = |frame: usize| {
        let frame = &samples[frame * hop..(frame + 1) * hop];
        let energy = frame.iter().map(|x| x * x).sum::<f32>() / hop as f32;
        energy.sqrt() < SILENT_RMS
    };
    let Some(first) = (0..frames).find(|&frame| !silent(frame)) else {
        return;
    };
    let last = (0..frames)
        .rfind(|&frame| !silent(frame))
        .unwrap_or(first);
    let cut_lead = if lead { first.saturating_sub(1) } else { 0 };
    let after_speech = samples.len() - (last + 1) * hop;
    let cut_tail = if tail {
        (after_speech / hop).saturating_sub(1)
    } else {
        0
    };
    samples.truncate(samples.len() - cut_tail * hop);
    samples.drain(..cut_lead * hop);
    take_frames(durations.iter_mut(), cut_lead);
    take_frames(durations.iter_mut().rev(), cut_tail);
}

/// Removes `frames` from the entries in iteration order, emptying one before the next.
fn take_frames<'a>(entries: impl Iterator<Item = &'a mut f32>, mut frames: usize) {
    for entry in entries {
        if frames == 0 {
            break;
        }
        let taken = (*entry as usize).min(frames);
        *entry -= taken as f32;
        frames -= taken;
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    /// 10 silent frames, 3 of speech and 8 silent ones, `hop` = 4 samples.
    fn piece() -> (Vec<f32>, Vec<f32>) {
        let mut samples = vec![0.0; 40];
        samples.extend([0.5; 12]);
        samples.extend(vec![0.0; 32]);
        let durations = vec![10.0, 0.0, 1.0, 0.0, 1.0, 0.0, 1.0, 0.0, 0.0, 0.0, 8.0];
        (samples, durations)
    }

    fn total(durations: &[f32]) -> usize {
        durations.iter().map(|frames| *frames as usize).sum()
    }

    #[test]
    fn inner_edges_keep_one_silent_frame_and_durations_follow() {
        let (mut samples, mut durations) = piece();
        trim_edges(&mut samples, &mut durations, 4, true, true);
        assert_eq!(samples.len(), (1 + 3 + 1) * 4);
        assert_eq!(&samples[..4], &[0.0; 4]);
        assert_eq!(&samples[4..16], &[0.5; 12]);
        assert_eq!(total(&durations), samples.len() / 4);
        assert_eq!(durations[0], 1.0);
        assert_eq!(*durations.last().unwrap(), 1.0);
    }

    #[test]
    fn only_the_requested_edge_is_cut() {
        let (mut samples, mut durations) = piece();
        trim_edges(&mut samples, &mut durations, 4, false, true);
        assert_eq!(samples.len(), (10 + 3 + 1) * 4);
        assert_eq!(total(&durations), samples.len() / 4);
        let (mut samples, mut durations) = piece();
        trim_edges(&mut samples, &mut durations, 4, true, false);
        assert_eq!(samples.len(), (1 + 3 + 8) * 4);
        assert_eq!(total(&durations), samples.len() / 4);
    }

    #[test]
    fn trimmed_frames_come_from_several_entries_when_one_is_too_short() {
        let mut samples = vec![0.0; 24];
        samples.extend([0.5; 4]);
        let mut durations = vec![2.0, 3.0, 1.0, 1.0];
        trim_edges(&mut samples, &mut durations, 4, true, false);
        assert_eq!(samples.len(), (1 + 1) * 4);
        assert_eq!(durations, [0.0, 0.0, 1.0, 1.0]);
    }

    #[test]
    fn quiet_speech_above_the_floor_and_silent_pieces_are_kept() {
        let mut quiet = vec![0.0; 8];
        quiet.extend(vec![0.01; 8]);
        quiet.extend(vec![0.0; 8]);
        trim_edges(&mut quiet, &mut [], 4, true, true);
        assert_eq!(quiet.len(), 16);
        let mut silent = vec![0.0; 40];
        trim_edges(&mut silent, &mut [], 4, true, true);
        assert_eq!(silent.len(), 40);
    }

    #[test]
    fn a_decaying_tail_is_cut_where_it_falls_under_the_floor() {
        let mut samples = vec![0.3; 8];
        samples.extend([0.05; 4]);
        samples.extend([0.001; 12]);
        trim_edges(&mut samples, &mut [], 4, false, true);
        assert_eq!(samples.len(), 12 + 4);
    }
}
