import Foundation

/// Which books stay out of the device backup. converter-core decides what is stored
/// (`converter_library_book_backup_exclusion_json_v1`); Swift stores the returned metadata in the same
/// library entry and sets the file attribute. Generated audio and speech models never enter the backup.
struct BookBackupExclusion {
    typealias Call = (Data) throws -> Data

    static let embedded: Call = {
        let adapter = ConverterFFIAdapter.shared
        return { try adapter.libraryBookBackupExclusionJSON(request: $0) }
    }()

    let call: Call

    init(call: @escaping Call = BookBackupExclusion.embedded) { self.call = call }

    /// The entry after choosing whether the book is kept out of the backup (nil only reads the stored choice).
    func updated(_ book: BookEntity, excludedFromBackup: Bool?) throws -> BookEntity {
        struct Request: Encodable { let metadata: BookEntity; let excludedFromBackup: Bool? }
        struct Response: Decodable { let metadata: BookEntity }
        let answer = try JSONDecoder().decode(
            Response.self, from: call(JSONEncoder().encode(Request(metadata: book, excludedFromBackup: excludedFromBackup))))
        return answer.metadata
    }

    /// Sets the file attribute on a book's file and returns the entry to store in the library.
    func apply(_ excluded: Bool, to book: BookEntity, file: URL) throws -> BookEntity {
        let result = try updated(book, excludedFromBackup: excluded)
        try Self.setExcluded(result.excludedFromBackup == true, at: file)
        return result
    }

    /// The library menu item toggles: "Don't include in the iCloud backup" / "Include in the iCloud backup".
    static func menuTitleKey(isExcluded: Bool) -> String {
        isExcluded ? "library.includeInBackup" : "library.excludeFromBackup"
    }

    static func setExcluded(_ excluded: Bool, at url: URL) throws {
        var values = URLResourceValues()
        values.isExcludedFromBackup = excluded
        var mutable = url
        try mutable.setResourceValues(values)
    }

    static func isExcluded(_ url: URL) -> Bool {
        var fresh = url
        fresh.removeAllCachedResourceValues()
        return (try? fresh.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup) == true
    }

    /// Creates each heavy folder if needed and keeps it (and so everything below it) out of the backup.
    static func excludeHeavyStorage(_ directories: [URL], fileManager: FileManager = .default) throws {
        for directory in directories {
            try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
            try setExcluded(true, at: directory)
        }
    }

    /// Generated audio, speech models and prepared chapters: rebuilt or re-downloaded, never backed up.
    static func heavyDirectories() -> [URL] {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return [LocalAudioArtifactStore.defaultRoot(),
                RustConversionOutputStore.defaultRoot,
                AudiobookDownloadStorage.audiobooksRootLocation(),
                LocalSpeechModelReadiness.ttsModelsRoot(),
                support.appendingPathComponent("EpubToMp3/PreparedReaderChapters-v1", isDirectory: true)]
            .compactMap { $0 }
    }
}
