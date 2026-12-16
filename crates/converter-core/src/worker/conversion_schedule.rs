use super::chapter_execution::ChapterExecutionContext;
use super::{
    chapter_audio_receipt_path, chapter_selection_matches, refresh_chapter_audio_receipt, sanitize,
    ChapterAudioReceipt, ConversionRequest, ConversionWorker, OutputManifest, WorkerError,
};
use crate::{audio, cache};
use std::{
    fs, io,
    sync::{atomic::AtomicUsize, Mutex},
};

impl ConversionWorker {
    pub(super) fn run_inner(
        &self,
        request: &ConversionRequest,
    ) -> Result<OutputManifest, WorkerError> {
        let preferences = request.tts_preferences.as_ref().ok_or_else(|| {
            WorkerError::Unsupported(
                "Conversion execution requires captured TTS preferences".into(),
            )
        })?;
        self.fallback_chapters
            .lock()
            .expect("fallback chapter lock")
            .clear();
        *self.segment_policy.lock().expect("segment policy lock") =
            self.initial_segment_policy.clone();
        if !request.input.is_file() {
            return Err(WorkerError::Io(io::Error::new(
                io::ErrorKind::NotFound,
                request.input.display().to_string(),
            )));
        }
        let ext = request
            .input
            .extension()
            .and_then(|x| x.to_str())
            .unwrap_or("")
            .to_ascii_lowercase();
        if ext != "epub" && ext != "pdf" {
            return Err(WorkerError::Unsupported(ext));
        }
        // One parse and one streamed hash per request: the session that listed the book
        // hands its parse over, and the source bytes are never held in memory.
        let source = self.book_source_for(request)?;
        let book_key = source.sha256()?.to_owned();
        self.validate_source_identity(&book_key)?;
        *self.source_identity.lock().expect("source identity lock") = Some(book_key.clone());
        let book = source.book();
        let source_chapters_total = book.chapters.len();
        let cache_dir = self.config.paths.cache_dir.join(&book_key);
        let output_dir = self.config.paths.output_dir.join(&request.job_id);
        fs::create_dir_all(&cache_dir)?;
        fs::create_dir_all(&output_dir)?;
        cache::atomic_write_json(
            super::persisted_request_path(&self.config.paths.jobs_dir, &request.job_id),
            request,
        )?;
        self.record_job_source(&request.job_id, &book_key)?;
        let chapters: Vec<_> = book
            .chapters
            .iter()
            .enumerate()
            // Keep physical page ordinals stable, but do not synthesize blank PDF pages.
            .filter(|(_, chapter)| ext != "pdf" || !chapter.text.trim().is_empty())
            .filter(|(position, chapter)| {
                request
                    .chapter_indices
                    .as_ref()
                    .map(|wanted| {
                        wanted.iter().any(|value| {
                            chapter_selection_matches(value, &chapter.index, *position)
                        })
                    })
                    .unwrap_or(true)
            })
            .map(|(source_index, chapter)| (source_index, chapter))
            .collect();
        // Readable chapters outside the selection stay available to a streaming listener who
        // goes back: nothing is generated for them until one is requested.
        let deferred: Vec<_> = if self.control.is_some() && request.chapter_indices.is_some() {
            book.chapters
                .iter()
                .enumerate()
                .filter(|(_, chapter)| ext != "pdf" || !chapter.text.trim().is_empty())
                .filter(|(position, _)| !chapters.iter().any(|(index, _)| index == position))
                .filter(|(_, chapter)| !chapter.text.trim().is_empty())
                .collect()
        } else {
            Vec::new()
        };
        let total = chapters.len();
        *self.render_progress.lock().expect("render progress lock") =
            super::render_progress::RenderProgress::new(
                chapters
                    .iter()
                    .map(|(index, chapter)| (*index, chapter.text.chars().count())),
            );
        let source_text_chars: usize = chapters
            .iter()
            .map(|(_, chapter)| chapter.text.chars().count())
            .sum();
        if total == 0 || source_text_chars == 0 {
            return Err(WorkerError::NoReadableText);
        }
        if let Some(control) = &self.control {
            control
                .attach_with_deferred(
                    &chapters.iter().map(|(index, _)| *index).collect::<Vec<_>>(),
                    &deferred.iter().map(|(index, _)| *index).collect::<Vec<_>>(),
                )
                .map_err(WorkerError::Control)?;
        }
        let language_analysis = super::language_analysis_cache::load_or_analyze(
            &cache_dir,
            &book_key,
            request.chapter_per_file,
            book,
            &|| self.cancel.is_cancelled(),
        )
        .map_err(|_| WorkerError::Cancelled)?;
        // The whole book is read once and classified (cached by book identity): a monolingual book
        // is narrated in its main language whatever quotations it contains.
        let language_profile = crate::language::profile::load_or_compute(
            &cache_dir.join("language-profile-v1.json"),
            &book_key,
            book.chapters.iter().map(|chapter| chapter.text.as_str()),
            book.language.as_deref(),
            &|| self.cancel.is_cancelled(),
        )
        .map_err(|_| WorkerError::Cancelled)?;
        // One decision (user correction, else the profile's primary language, else the sampled consensus): the
        // 32-sample result alone no longer stops a book whose whole-text profile found its language.
        let language_decision = crate::language::decision::decide(
            request.language.as_deref(),
            Some(&language_profile),
            Some(&language_analysis),
            book.language.as_deref(),
        );
        if language_decision.blocks_job(
            !self.language_overrides.is_empty(),
            language_analysis.languages.len(),
        ) {
            let evidence = language_decision.uncertain_evidence(&language_analysis);
            return Err(WorkerError::Unsupported(format!(
                "Book language remains inconclusive after expanded sampling [[book_language_uncertain_v1]]{evidence}[[/book_language_uncertain_v1]]"
            )));
        }
        let detected_language = language_decision.language.as_deref();
        let results = Mutex::new(Vec::with_capacity(total));
        let completed = AtomicUsize::new(0);
        let recovery_jobs = self.recovery_candidates(&request.job_id, &book_key);
        let cover_art = if cfg!(target_os = "android") {
            None
        } else {
            book.cover
                .clone()
                .map(audio::CoverArt::prepare)
                .transpose()?
        };
        let chapter_context = ChapterExecutionContext {
            recovery_jobs: &recovery_jobs,
            request: request,
            book,
            cover: cover_art.as_ref(),
            cache_dir: &cache_dir,
            output_dir: &output_dir,
            book_key: &book_key,
            language_profile: &language_profile,
            detected_language: detected_language,
            total: total,
            results: &results,
            completed: &completed,
            preferences,
        };
        let process_chapter = |position, source_index, chapter| {
            self.process_chapter(&chapter_context, position, source_index, chapter)
        };
        let mut extra_text_chars = 0usize;
        if let Some(control) = &self.control {
            struct ReleaseHold<'a>(&'a crate::conversion_control::ConversionControl);
            impl Drop for ReleaseHold<'_> {
                fn drop(&mut self) {
                    self.0.release_foreground();
                }
            }
            let _release = ReleaseHold(control);
            while let Some(source_index) = control.take().map_err(WorkerError::Control)? {
                let Some((position, (_, chapter))) = chapters
                    .iter()
                    .enumerate()
                    .find(|(_, (candidate, _))| *candidate == source_index)
                else {
                    // Requested by the listener from outside the selection.
                    let Some((_, chapter)) = deferred
                        .iter()
                        .find(|(candidate, _)| *candidate == source_index)
                    else {
                        continue;
                    };
                    self.render_progress
                        .lock()
                        .expect("render progress lock")
                        .add_chapter(source_index, chapter.text.chars().count());
                    extra_text_chars += chapter.text.chars().count();
                    process_chapter(chapters.len() + source_index, source_index, chapter)?;
                    continue;
                };
                process_chapter(position, source_index, chapter)?;
            }
        } else {
            // Typed voice policy and its prepared sessions advance in source order.
            for (position, (source_index, chapter)) in chapters.iter().enumerate() {
                process_chapter(position, *source_index, chapter)?;
            }
        }
        if self.cancel.is_cancelled() || self.jobs.is_cancellation_requested(&request.job_id)? {
            return Err(WorkerError::Cancelled);
        }
        let mut results = results.into_inner().unwrap();
        // Book order: a chapter the listener asked for later keeps its place in the manifest.
        results.sort_by_key(|item| item.3.source_index);
        let files: Vec<_> = results
            .iter()
            .map(|(_, path, name, _)| (path.clone(), name.clone()))
            .collect();
        let manifest: Vec<_> = results
            .iter()
            .map(|(_, _, _, metadata)| metadata.clone())
            .collect();
        let output_text_chars: usize = manifest
            .iter()
            .map(|chapter| chapter.text_chars + chapter.text_offset)
            .sum();
        if output_text_chars != source_text_chars + extra_text_chars {
            return Err(WorkerError::TextCoverage {
                source_chars: source_text_chars + extra_text_chars,
                output_chars: output_text_chars,
            });
        }
        let cover = if cfg!(target_os = "android") {
            None
        } else {
            book.cover
                .as_ref()
                .map(|cover| {
                    let extension = match book.cover_mime.as_deref() {
                        Some("image/png") => "png",
                        Some("image/webp") => "webp",
                        _ => "jpg",
                    };
                    let name = format!("cover.{extension}");
                    let path = output_dir.join(&name);
                    std::fs::write(&path, cover).ok()?;
                    Some(name)
                })
                .flatten()
        };
        if let (Some(art), Some(_)) = (&cover_art, &cover) {
            // Chapters synthesized by this job already carry the cover. Only audio
            // reused from earlier jobs or caches may lack it.
            for (_, path, _, _) in &results {
                if !art.is_embedded_in(path) {
                    audio::embed_cover_art(path, art)?;
                    refresh_chapter_audio_receipt(path)?;
                }
            }
        }
        let output_name = if self.execution_options.archive {
            let archive = output_dir.join(format!("{}.zip", sanitize(&book.title)));
            let archive_files = files
                .iter()
                .cloned()
                .chain(
                    cover
                        .as_ref()
                        .map(|name| (output_dir.join(name), name.clone())),
                )
                .collect::<Vec<_>>();
            audio::create_archive(&archive, &archive_files)?;
            archive.file_name().unwrap().to_string_lossy().to_string()
        } else {
            String::new()
        };
        let mut used_selections = Vec::new();
        let mut synthesis_sessions = Vec::new();
        let mut fallback_used = false;
        for (path, _) in &files {
            if let Ok(receipt) =
                cache::read_json::<ChapterAudioReceipt>(chapter_audio_receipt_path(path))
            {
                fallback_used |= receipt.fallback_used;
                for identity in receipt.synthesis_sessions {
                    if !synthesis_sessions.contains(&identity) {
                        synthesis_sessions.push(identity);
                    }
                }
                for selection in receipt.used_selections {
                    if !used_selections.contains(&selection) {
                        used_selections.push(selection);
                    }
                }
            }
        }
        let policy = self
            .segment_policy
            .lock()
            .expect("segment policy lock")
            .clone();
        let result = OutputManifest {
            source_sha256: Some(book_key),
            source_chapters_total: Some(source_chapters_total),
            tts_preferences: request.tts_preferences.clone(),
            used_selections,
            synthesis_sessions,
            fallback_used,
            // Typed jobs must publish zero explicitly so persisted clients clear
            // an earlier failure counter. Only historical metadata is absent.
            tts_policy_state: Some(policy),

            job_id: request.job_id.clone(),
            title: book.title.clone(),
            author: book.author.clone(),
            chapters: manifest,
            archive: output_name,
            cover,
        };
        cache::atomic_write_json(output_dir.join("manifest.json"), &result)?;
        Ok(result)
    }
}
