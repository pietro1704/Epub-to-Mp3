import Foundation

/// Library metadata of an EPUB, read by converter-core. `parseOPFPath` also serves the
/// fallback parser.
enum EpubMetadataReader {

    struct Payload {
        var title: String?
        var author: String?
        var language: String?
        var cover: Data?

        init(title: String? = nil, author: String? = nil, language: String? = nil, cover: Data? = nil) {
            self.title = title
            self.author = author
            self.language = language
            self.cover = cover
        }
    }

    /// Rust reads the package document and the cover. A book it cannot read has no metadata.
    static func readMetadata(from url: URL) throws -> Payload {
        guard let json = reader.libraryMetadataJSON(at: url),
              let metadata = try? JSONDecoder().decode(Metadata.self, from: json) else { return Payload() }
        return Payload(title: metadata.title, author: metadata.author, language: metadata.language,
                       cover: metadata.coverBase64.flatMap { Data(base64Encoded: $0) })
    }

    private static let reader = ConverterFFIAdapter.shared

    private struct Metadata: Decodable {
        let title: String?
        let author: String?
        let language: String?
        let coverBase64: String?
    }

    // MARK: - Container

    /// Pull `<rootfile full-path="...">` from `META-INF/container.xml`.
    static func parseOPFPath(in data: Data) -> String? {
        guard let str = String(data: data, encoding: .utf8) else { return nil }
        // Lazy regex (no XMLParser dance for this single attribute).
        guard let range = str.range(of: #"full-path\s*=\s*"([^"]+)""#,
                                    options: .regularExpression) else { return nil }
        let raw = String(str[range])
        // Strip the attribute name + quotes.
        if let quoteStart = raw.firstIndex(of: "\""),
           let quoteEnd = raw.lastIndex(of: "\""),
           quoteStart < quoteEnd {
            return String(raw[raw.index(after: quoteStart)..<quoteEnd])
        }
        return nil
    }
}
