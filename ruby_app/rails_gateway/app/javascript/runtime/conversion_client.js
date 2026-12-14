// Browser API and input policy for conversion jobs; Rust owns segment
// planning and audio acceptance. Port of the live half of
// the former React client's BrowserConversionClient.ts (removed in the Rails cutover). Books arrive already inspected
// by the book queue, so there is no upload step: the document never leaves
// this page.

import { isTerminal } from "runtime/job_execution"
import { parseBookChapterRange } from "runtime/chapter_range_picker"

/**
 * @typedef {import("./job_repository.js").ConversionJob} ConversionJob
 * @typedef {import("./job_repository.js").JobRepository} JobRepository
 * @typedef {import("./job_execution.js").JobExecution} JobExecution
 * @typedef {import("./conversion_runtime.js").ConversionRuntime} ConversionRuntime
 * @typedef {import("./tts_preferences.js").TtsPreferences} TtsPreferences
 * @typedef {{bookTitle?: string, bookAuthor?: string, language?: string, chapters: Array<{name: string, text: string}>}} InspectedBook
 * @typedef {object} SubmitRequest
 * @property {InspectedBook} document inspected by Rust (inspect_epub)
 * @property {string} [bookId] source in the browser library, when known
 * @property {string} [chapters] "N" or "N-M", one-based and inclusive
 * @property {string} [language] omitted for "auto"
 * @property {TtsPreferences} [preferences] omitted to use the saved policy
 */

export const CHAPTER_RANGE_FORMAT_ERROR = "Browser chapter selection must be a chapter number or inclusive range, for example 1-2."
export const CHAPTER_RANGE_ERROR = "Invalid chapter range."
export const EDGE_UNAVAILABLE_ERROR = "Edge is unavailable in this browser. Choose a compatible offline audio model without an online secondary voice."

/**
 * Selects the chapters of a 1-based book-numbered inclusive range (including nested like "2.1-2.2").
 * @template T
 * @param {T[]} chapters
 * @param {string | undefined} range
 * @param {{rule?: (request: object) => any}} [options]
 * @returns {T[]}
 */
export function selectChapters(chapters, range, options = {}) {
  if (!range?.trim()) return chapters
  const parsed = parseBookChapterRange(chapters, range, options)
  if (parsed.error || parsed.start === null || parsed.end === null || parsed.end >= chapters.length) {
    const validSyntax = /^\d+(?:\.\d+)*(?:\s*(?:-|\.\.|–|—)\s*\d+(?:\.\d+)*)?$/.test(range.trim())
    throw new Error(validSyntax ? CHAPTER_RANGE_ERROR : CHAPTER_RANGE_FORMAT_ERROR)
  }
  return chapters.slice(parsed.start, parsed.end + 1)
}

/**
 * Cheap change marker of a live snapshot: every scalar field, the length of each
 * list and each chapter's status and download. The execution mutates the
 * snapshot in place, so only a changed marker is worth a clone.
 * @param {any} snapshot
 */
export function snapshotRevision(snapshot) {
  const parts = []
  for (const key in snapshot) {
    const value = snapshot[key]
    if (Array.isArray(value)) parts.push(key, value.length)
    else if (value === null || typeof value !== "object") parts.push(key, value)
  }
  for (const chapter of snapshot.chapterProgress ?? []) parts.push(chapter.status, chapter.downloadUrl, chapter.error)
  return JSON.stringify(parts)
}

export class ConversionClient {
  /**
   * @param {{runtime: ConversionRuntime, repository: JobRepository, execution: JobExecution, loadPreferences: () => TtsPreferences, languageVoice?: (preferences: TtsPreferences, language?: string) => Promise<TtsPreferences>, chapterRangeRule?: () => Promise<((request: object) => any) | null>, randomId?: () => string}} dependencies
   */
  constructor({ runtime, repository, execution, loadPreferences, passageVoices = async (_document, preferences) => preferences, languageVoice = async (preferences) => { const { languages: _languages, ...base } = preferences; return base }, chapterRangeRule = async () => null, randomId = () => crypto.randomUUID() }) {
    this.runtime = runtime
    this.repository = repository
    this.execution = execution
    this.loadPreferences = loadPreferences
    this.languageVoice = languageVoice
    this.passageVoices = passageVoices
    this.chapterRangeRule = chapterRangeRule
    this.randomId = randomId
  }

  /** @param {SubmitRequest} request @returns {Promise<{jobId: string}>} */
  async submit(request) {
    const bookLanguage = request.language || request.document?.language
    let preferences = structuredClone(request.preferences ?? await this.languageVoice(this.loadPreferences(), bookLanguage))
    // A system or Edge primary, or an online secondary, is rejected rather than switched (P-25).
    if (preferences.primary.engine === "system" || preferences.primary.engine === "edge" || preferences.secondary?.engine === "edge")
      throw new Error(EDGE_UNAVAILABLE_ERROR)
    await this.runtime.validateSelection(preferences.primary)
    // Rust's narration plan: each other language of the book has its own voice.
    if (request.document) preferences = await this.passageVoices(request.document, preferences)
    preferences = await this.runtime.capturePreferences(preferences)
    await this.repository.ensureRestored()
    if (!request.document) throw new Error("Select an EPUB in this browser session.")
    // Same normalisation as the React upload: positional index, UTF-16 length, keeping Rust bookIndex for range parsing.
    const all = request.document.chapters.map((chapter, index) => ({ ...chapter, bookIndex: chapter.index, index, charCount: chapter.text.length }))
    const rule = request.chapters?.trim() ? await this.chapterRangeRule().catch(() => null) : null
    const chapters = selectChapters(all, request.chapters, { rule })
    if (!chapters.some((chapter) => chapter.text.trim())) throw new Error("Selected chapters contain no readable text.")
    const jobId = this.randomId()
    const document = { ...request.document, chapters, jobId }
    const language = request.language || request.document.language || "pt-BR"
    /** @type {ConversionJob} */
    const job = {
      document,
      bookId: request.bookId,
      preferences,
      language,
      audio: new Map(),
      chunks: new Map(),
      done: Promise.resolve(),
      snapshot: {
        jobId,
        state: "queued",
        bookTitle: document.bookTitle,
        bookAuthor: document.bookAuthor,
        chaptersTotal: chapters.length,
        chaptersCompleted: 0,
        progressPercent: 0,
        engine: preferences.primary.engine,
        voice: preferences.primary.model_id ?? preferences.primary.voice ?? undefined,
        outputs: [],
        chapterProgress: chapters.map((chapter) => ({ index: chapter.index, name: chapter.name, chars: chapter.charCount, status: "pending" })),
      },
    }
    await this.repository.commitNew(job)
    this.execution.enqueue(job)
    return { jobId }
  }

  /** @param {string} jobId */
  async fetch(jobId) {
    await this.repository.ensureRestored()
    return structuredClone(this.repository.get(jobId).snapshot)
  }

  /**
   * @param {string} jobId
   * @param {{signal?: AbortSignal, intervalMs?: number, onSnapshot?: (snapshot: any) => void}} [options]
   */
  async poll(jobId, options = {}) {
    let revision
    for (;;) {
      if (options.signal?.aborted) throw new DOMException("Aborted", "AbortError")
      await this.repository.ensureRestored()
      const live = this.repository.get(jobId).snapshot
      const current = snapshotRevision(live)
      // Unchanged ticks neither clone the snapshot nor reach the page.
      if (current !== revision) {
        revision = current
        options.onSnapshot?.(structuredClone(live))
      }
      if (isTerminal(live.state)) return structuredClone(live)
      await new Promise((resolve) => setTimeout(resolve, options.intervalMs ?? 100))
    }
  }

  /**
   * Browser speech is offered only after a provider failure under a policy
   * that allows the system voice (P-36).
   * @param {string} jobId
   * @returns {Promise<{language: string, voice: string | null, speechText?: (text: string) => string} | null>}
   */
  async getNativePlaybackPolicy(jobId) {
    await this.repository.ensureRestored()
    const job = this.repository.get(jobId)
    if (job.snapshot.state !== "failed" || job.snapshot.errorCategory !== "tts_provider" ||
      (job.preferences.policy_version !== 2 && job.preferences.secondary?.engine !== "system"))
      return null
    const speechText = await this.runtime.prepareNativePlayback?.(job.language, job.preferences)
    return {
      language: job.language,
      voice: job.preferences.secondary?.engine === "system" ? job.preferences.secondary.voice ?? null : null,
      ...(speechText ? { speechText } : {}),
    }
  }

  /** @param {string} jobId */
  async getJobFullText(jobId) {
    await this.repository.ensureRestored()
    return structuredClone(this.repository.get(jobId).document)
  }

  /** @param {string} jobId @param {number} index */
  async getChapterManifest(jobId, index) {
    await this.repository.ensureRestored()
    return structuredClone(this.repository.get(jobId).chunks.get(index) ?? null)
  }

  async getRecentJobs() {
    await this.repository.ensureRestored()
    return [ ...this.repository.all() ].map((job) => ({
      jobId: job.snapshot.jobId,
      ...(job.bookId ? { bookId: job.bookId } : {}),
      state: job.snapshot.state,
      bookTitle: job.snapshot.bookTitle ?? "",
      fileName: "",
      savedAt: job.snapshot.completedAt ?? job.snapshot.startedAt,
      hasOutputs: Boolean(job.snapshot.outputs?.length),
      outputs: structuredClone(job.snapshot.outputs),
    }))
  }

  async getResumableJobs() {
    await this.repository.ensureRestored()
    return [ ...this.repository.all() ]
      .filter((job) => [ "interrupted", "failed", "cancelled" ].includes(job.snapshot.state))
      .map((job) => ({
        jobId: job.snapshot.jobId,
        state: job.snapshot.state,
        bookTitle: job.snapshot.bookTitle ?? "",
        fileName: "",
        savedAt: job.snapshot.startedAt ?? new Date().toISOString(),
        chaptersCompleted: job.audio.size,
        chaptersTotal: job.document.chapters.length,
        engine: job.preferences.primary.engine,
        voice: job.preferences.primary.model_id ?? job.preferences.primary.voice ?? undefined,
        language: job.language,
      }))
  }

  /** @param {string} jobId */
  cancel(jobId) { return this.execution.cancel(jobId) }

  /** @param {string} jobId @param {number} chapter @param {number} [textOffset] */
  listenFrom(jobId, chapter, textOffset = 0) { return this.execution.listenFrom(jobId, chapter, textOffset) }

  /** @param {string} jobId @param {number} chapter @param {number} remaining @param {number} rate */
  playbackFeedback(jobId, chapter, remaining, rate) { return this.execution.playbackFeedback(jobId, chapter, remaining, rate) }

  /** @param {string} jobId */
  resume(jobId) { return this.execution.resume(jobId) }

  /**
   * A removal from Storage must stay idle and pass the workspace guard; regular
   * removal can still cancel the job before deleting it.
   * @param {string} jobId
   * @param {(job: ConversionJob) => boolean} [canRemove]
   */
  async removeJob(jobId, canRemove) {
    if (canRemove) await this.repository.ensureRestored()
    else await this.cancel(jobId)
    const job = this.repository.find(jobId)
    if (!job) return { status: "removed" }
    const busy = () => job.removing || !isTerminal(job.snapshot.state) || !canRemove?.(job)
    if (canRemove && busy()) return { status: "busy" }
    await job.done.catch(() => undefined)
    if (canRemove && busy()) return { status: "busy" }
    job.removing = true
    try {
      await this.repository.remove(job)
    } catch (error) {
      job.removing = false
      throw error
    }
    return { status: "removed" }
  }
}
