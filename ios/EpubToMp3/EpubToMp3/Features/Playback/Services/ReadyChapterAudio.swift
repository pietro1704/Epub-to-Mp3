import Foundation

/// The finished chapter files, in a row from the requested chapter, that already hold the audio a
/// listening request asks for. Listening plays them as they are and synthesizes only what follows.
@MainActor
struct ReadyChapterAudio {
    let chapters: [JobSnapshot.Chapter]
    /// The first chapter left to synthesize; nil when the ready files reach the end of the book.
    let next: Int?
    /// The job the requested chapter comes from.
    let source: JobSnapshot
    private let bookID: String

    var indices: Set<Int> { Set(chapters.map(\.index)) }

    /// Where `ratio` of the requested chapter starts in its finished file.
    func seconds(ratio: Double) -> TimeInterval? {
        chapters.first.flatMap {
            ReaderPlaybackSeek.seconds(chapter: $0.index, ratio: ratio, snapshot: source, bookID: bookID)
        }
    }

    /// The ready files as a finished job, for a book with nothing left to synthesize.
    var finishedSnapshot: JobSnapshot {
        var snapshot = source
        snapshot.chapterProgress = chapters
        return snapshot
    }

    /// `loaded` is the job the player holds for this book; the others are the book's jobs on disk.
    static func find(from chapter: Int, bookID: String, loaded: JobSnapshot?,
                     options: ConversionOptions, preferences: TtsPreferences?) async -> ReadyChapterAudio? {
        guard let preferences,
              let requested = try? JSONEncoder().encode(JobOptionsRecord.effective(options, bookID: bookID))
        else { return nil }
        return await find(from: chapter, bookID: bookID, loaded: loaded,
                          requested: requested, preferences: preferences)
    }

    /// The same search for the audio a job's recorded options describe.
    static func find(from chapter: Int, bookID: String, recordedBy jobID: String) async -> ReadyChapterAudio? {
        guard let requested = JobOptionsRecord.read(jobID: jobID),
              let preferences = (try? JSONDecoder().decode(ConversionOptions.self, from: requested))?.ttsPreferences
        else { return nil }
        return await find(from: chapter, bookID: bookID, loaded: nil,
                          requested: requested, preferences: preferences)
    }

    private static func find(from chapter: Int, bookID: String, loaded: JobSnapshot?,
                             requested: Data, preferences: TtsPreferences) async -> ReadyChapterAudio? {
        let jobIDs = await RustConversionOutputStore.shared.jobIDs(bookID: bookID)
        let found = await Task.detached(priority: .userInitiated) { () -> (jobs: [JobSnapshot], narratable: [Int]) in
            let jobs = [loaded].compactMap { $0 }
                + jobIDs.compactMap { RustConversionCoordinator.persistedSnapshot(jobID: $0) }
            let narratable = LocalFulltextCache.read(bookId: bookID)?.chapters
                .filter { $0.zeroBasedEpubIndex >= chapter && $0.text.contains { !$0.isWhitespace } }
                .map(\.zeroBasedEpubIndex).sorted() ?? []
            return (jobs, narratable)
        }.value
        guard found.narratable.first == chapter else { return nil }
        let usable = found.jobs.filter { job in
            job.chapterIndexBase != 1 && job.isNarrated(accordingTo: preferences)
                && JobOptionsRecord.read(jobID: job.jobId)
                    .map { JobOptionsRecord.sameAudio($0, requested) } == true
        }
        var chapters: [JobSnapshot.Chapter] = []
        var source: JobSnapshot?
        for index in found.narratable {
            let match = usable.lazy.compactMap { job -> (JobSnapshot, JobSnapshot.Chapter)? in
                guard let ready = job.playableChapters.first(where: { $0.index == index }),
                      ready.isCompleted, (ready.textOffset ?? 0) == 0, fileURL(of: ready) != nil else { return nil }
                return (job, ready)
            }.first
            guard let match else { break }
            source = source ?? match.0
            chapters.append(match.1)
        }
        guard let source else { return nil }
        return ReadyChapterAudio(chapters: chapters,
                                 next: found.narratable.dropFirst(chapters.count).first,
                                 source: source, bookID: bookID)
    }

    static func fileURL(of chapter: JobSnapshot.Chapter) -> URL? {
        guard let path = chapter.downloadUrl,
              let url = path.hasPrefix("/") ? URL(fileURLWithPath: path) : URL(string: path),
              url.isFileURL, FileManager.default.isReadableFile(atPath: url.path) else { return nil }
        return url
    }
}
