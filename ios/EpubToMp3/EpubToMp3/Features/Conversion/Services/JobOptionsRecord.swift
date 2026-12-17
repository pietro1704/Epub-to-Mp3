import Foundation

/// What a job was asked to synthesize, kept beside its audio and removed with it.
enum JobOptionsRecord {
    private static let filename = "requested-options.json"

    /// The options conversion receives for `bookID`: the request plus the book's stored choices.
    static func effective(_ requested: ConversionOptions?, bookID: String) throws -> ConversionOptions {
        let corrected = try BookLanguageCorrections().applying(to: requested ?? ConversionOptions(), bookID: bookID)
        var options = BookPunctuation().applying(to: corrected, bookID: bookID)
        if options.pronunciation == nil {
            let dictionary = BookPronunciationStore().load(bookID: bookID)
            if !dictionary.rules.isEmpty { options.pronunciation = dictionary }
        }
        return options
    }

    static func write(_ options: ConversionOptions, jobID: String,
                      root: URL = RustConversionOutputStore.defaultRoot) {
        let directory = root.appendingPathComponent(jobID, isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? JSONEncoder().encode(options).write(to: directory.appendingPathComponent(filename), options: .atomic)
    }

    /// Nil for a job made before the record existed.
    static func read(jobID: String, root: URL = RustConversionOutputStore.defaultRoot) -> Data? {
        try? Data(contentsOf: root.appendingPathComponent(jobID, isDirectory: true).appendingPathComponent(filename))
    }
}
