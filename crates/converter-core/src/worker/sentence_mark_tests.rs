use super::*;
use crate::tts_preferences::{TtsPreferences, TtsSelection};
use crate::tts_session::*;

const RATE: u32 = 22_050;
const SPOKEN: &str = "Um dia claro. Outro dia calmo.";

/// Two tones around one second of digital silence (which compaction shortens), plus the
/// `pmrk` chunk a runtime writes: where the second sentence starts in text and in this WAV.
fn two_sentence_wav(text: &str) -> Vec<u8> {
    let tone = |samples: &mut Vec<i16>| {
        samples.extend((0..RATE / 2).map(|i| {
            ((i as f32 * 440.0 * std::f32::consts::TAU / RATE as f32).sin() * 12_000.0) as i16
        }))
    };
    let mut samples = Vec::new();
    tone(&mut samples);
    samples.extend(std::iter::repeat_n(0, RATE as usize));
    tone(&mut samples);
    let pcm: Vec<u8> = samples.iter().flat_map(|s| s.to_le_bytes()).collect();
    let second = text.chars().position(|c| c == '.').unwrap() + 2;
    let mut marks = format!(r#"[{{"textOffset":{second},"audioStart":1.5}}]"#).into_bytes();
    let marks_len = marks.len();
    marks.resize(marks_len + marks_len % 2, 0);
    let mut wav = b"RIFF".to_vec();
    wav.extend((36 + pcm.len() as u32 + 8 + marks.len() as u32).to_le_bytes());
    wav.extend(b"WAVEfmt \x10\0\0\0\x01\0\x01\0");
    wav.extend(RATE.to_le_bytes());
    wav.extend((RATE * 2).to_le_bytes());
    wav.extend(b"\x02\0\x10\0data");
    wav.extend((pcm.len() as u32).to_le_bytes());
    wav.extend(pcm);
    wav.extend(b"pmrk");
    wav.extend((marks_len as u32).to_le_bytes());
    wav.extend(marks);
    wav
}

struct MarkProvider;
struct MarkSession(ResolvedIdentity);

impl TtsProvider for MarkProvider {
    fn descriptor(&self) -> ProviderDescriptor {
        ProviderDescriptor {
            provider: "mark-contract".into(),
            runtime: "marked-wav".into(),
            revision: "1".into(),
            targets: vec!["test".into()],
            capabilities: TtsCapabilities {
                audio_formats: vec![AudioFormat::WavPcm16],
                languages: vec!["pt".into()],
                voices: vec![],
                voice_selection: false,
                configurable_options: vec![],
                max_text_chars: 96,
                cancellation: CancellationCapability::AfterCall,
                streaming: false,
                audio_bytes: true,
                online: false,
            },
        }
    }
    fn prepare(
        &self,
        selection: &SessionSelection,
        _: &str,
    ) -> Result<Box<dyn TtsSession>, TtsFailure> {
        Ok(Box::new(MarkSession(ResolvedIdentity {
            selection: selection.clone(),
            runtime_revision: "1".into(),
            artifacts: Default::default(),
            reusable: true,
        })))
    }
}
impl TtsSession for MarkSession {
    fn identity(&self) -> &ResolvedIdentity {
        &self.0
    }
    fn synthesize(
        &mut self,
        text: &str,
        context: &SynthesisContext<'_>,
        sink: &mut AudioSink,
    ) -> Result<(), TtsFailure> {
        context.check()?;
        sink.write(&two_sentence_wav(text))
    }
}

/// Where the second tone starts in the decoded stream, as a player times it.
fn second_onset_seconds(mp3: &[u8]) -> f64 {
    let mut decoder = rusty_mp3::Mp3Decoder::new();
    decoder.push(mp3);
    decoder.flush();
    let (mut samples, mut rate) = (Vec::new(), 0);
    while let Ok(frame) = decoder.next_frame() {
        rate = frame.sample_rate;
        samples.extend(frame.samples.iter().map(|s| f64::from(*s).abs()));
    }
    let peak = samples.iter().cloned().fold(0.0, f64::max);
    let loud = |at: &usize| samples[*at] > peak * 0.25;
    let after_pause = (rate as usize * 7 / 10..samples.len()).find(loud).unwrap();
    after_pause as f64 / f64::from(rate)
}

#[test]
fn streamed_sentence_marks_follow_the_encoded_audio_even_from_the_cache() {
    let root = tempfile::tempdir().unwrap();
    let chunks = Arc::new(Mutex::new(Vec::new()));
    let captured = chunks.clone();
    let config = AppConfig::from_paths(crate::paths::resolve_paths_from(
        Vec::<(String, String)>::new(),
        root.path().to_path_buf(),
    ));
    let mut registry = TtsRegistry::default();
    registry.register(Arc::new(MarkProvider)).unwrap();
    let worker = ConversionWorker::new(config)
        .unwrap()
        .with_tts_registry(registry)
        .with_streaming_chunks(Arc::new(move |_, _, bytes| {
            captured.lock().unwrap().push(bytes.to_vec());
            true
        }));
    *worker.source_identity.lock().unwrap() = Some("marked-book".into());
    let preferences = TtsPreferences {
        footnote_narration: Default::default(),
        silence_trim: Default::default(),
        punctuation_narration: Default::default(),
        language_voices: Default::default(),
        primary: TtsSelection {
            engine: "mark-contract".into(),
            model_id: None,
            voice: None,
            session: Some(SessionSelection {
                version: CONTRACT_VERSION,
                provider: "mark-contract".into(),
                runtime: "marked-wav".into(),
                model_id: None,
                model_revision: None,
                voice: None,
                options: Default::default(),
            }),
        },
        secondary: None,
        allow_online_fallback: false,
        policy_version: None,
    };
    for attempt in ["first.mp3", "cached.mp3"] {
        worker
            .synthesize_preferences_at_generation(
                &preference_test_request(),
                &preferences,
                SPOKEN,
                &root.path().join(attempt),
                0,
                Some("pt-BR"),
                &std::sync::atomic::AtomicBool::new(false),
                &Mutex::new(Vec::new()),
                1,
                None,
                &[],
                &[],
                None,
                None,
            )
            .unwrap();
    }
    let chunks = chunks.lock().unwrap();
    assert_eq!(chunks.len(), 2);
    for chunk in chunks.iter() {
        let anchor: serde_json::Value =
            serde_json::from_str(&crate::chunk_anchor_json(chunk).unwrap()).unwrap();
        assert_eq!(anchor["marks"][0]["sourceOffset"], 14, "{anchor}");
        let marked = anchor["marks"][0]["audioStart"].as_f64().unwrap();
        let heard = second_onset_seconds(chunk);
        assert!(
            (marked - heard).abs() < 0.03,
            "marked {marked}, heard {heard}"
        );
    }
}
