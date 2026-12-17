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

    /// converter-core decides whether audio made with `made` is what `requested` asks for.
    static func sameAudio(_ made: Data, _ requested: Data) -> Bool {
        struct Reply: Decodable { let sameAudio: Bool? }
        let pair = ["a": String(decoding: made, as: UTF8.self), "b": String(decoding: requested, as: UTF8.self)]
        guard let request = try? JSONSerialization.data(withJSONObject: ["events": [Any](), "sameAudio": pair]),
              let reply = try? ConverterFFIAdapter.shared.chapterDownloadsJSON(request: request) else { return false }
        return (try? JSONDecoder().decode(Reply.self, from: reply))?.sameAudio == true
    }

    /// True when `jobID` recorded options whose audio is not what `requested` asks for.
    static func differs(jobID: String?, from requested: ConversionOptions, bookID: String) -> Bool {
        guard let jobID, let made = read(jobID: jobID) else { return false }
        guard let wanted = try? JSONEncoder().encode(effective(requested, bookID: bookID)) else { return true }
        return !sameAudio(made, wanted)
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
