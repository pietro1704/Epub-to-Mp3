use super::*;

const SPEECH_DEADLINE: std::time::Duration = std::time::Duration::from_secs(30);

/// An adapter can only report that it was told to stop, so a hung voice looks cancelled.
fn speech_error(message: String, elapsed: std::time::Duration) -> WorkerError {
    WorkerError::PlatformTts(if elapsed >= SPEECH_DEADLINE {
        "System speech deadline exceeded".into()
    } else {
        message
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_hung_system_voice_is_reported_as_a_deadline_not_a_cancellation() {
        let hung = speech_error("System speech cancelled.".into(), SPEECH_DEADLINE);
        assert!(hung
            .to_string()
            .ends_with("System speech deadline exceeded"));
        let early = speech_error("System speech cancelled.".into(), Default::default());
        assert!(early.to_string().ends_with("System speech cancelled."));
    }
}

pub(super) struct SystemProvider(pub(super) ProviderConfiguration);
impl TtsProvider for SystemProvider {
    fn descriptor(&self) -> ProviderDescriptor {
        self.0.descriptor.clone()
    }
    fn validate_selection(
        &self,
        selection: &SessionSelection,
        language: &str,
    ) -> Result<(), TtsFailure> {
        self.0.selection(selection, language).map(|_| ())
    }
    fn prepare(
        &self,
        selection: &SessionSelection,
        language: &str,
    ) -> Result<Box<dyn TtsSession>, TtsFailure> {
        self.0.selection(selection, language)?;
        Ok(Box::new(SystemSession(self.0.session(
            selection.clone(),
            Default::default(),
            false,
        )?)))
    }
}
struct SystemSession(SessionContext);
impl TtsSession for SystemSession {
    fn identity(&self) -> &ResolvedIdentity {
        &self.0.identity
    }
    fn synthesize(
        &mut self,
        text: &str,
        context: &SynthesisContext<'_>,
        sink: &mut AudioSink,
    ) -> Result<(), TtsFailure> {
        publish_audio(context, sink, || self.synthesize_audio(text, context))
    }
}
impl SystemSession {
    fn synthesize_audio(
        &self,
        segment: &str,
        context: &SynthesisContext<'_>,
    ) -> Result<Vec<u8>, WorkerError> {
        self.0.check(context)?;
        let shared = &self.0.provider;
        let staging = tempfile::tempdir_in(&shared.staging)?;
        let wav = staging.path().join("segment.wav");
        let adapter = shared
            .platform_tts
            .as_ref()
            .ok_or_else(|| WorkerError::PlatformTts("No installed system speech adapter".into()))?;
        let _guard = loop {
            self.0.check(context)?;
            match shared.platform_gate.try_lock() {
                Ok(guard) => break guard,
                Err(std::sync::TryLockError::Poisoned(_)) => {
                    return Err(WorkerError::PlatformTts(
                        "system speech lock poisoned".into(),
                    ))
                }
                Err(std::sync::TryLockError::WouldBlock) => {
                    std::thread::sleep(std::time::Duration::from_millis(25))
                }
            }
        };
        let started = std::time::Instant::now();
        let deadline = SPEECH_DEADLINE;
        let cancelled = || {
            shared.cancel.is_cancelled() || (context.replaced)() || started.elapsed() >= deadline
        };
        adapter
            .synthesize_wav(segment, context.language, &wav, &cancelled)
            .map_err(|message| speech_error(message, started.elapsed()))?;
        if started.elapsed() >= deadline {
            return Err(speech_error(String::new(), started.elapsed()));
        }
        read_native_audio(&wav)
    }
}
