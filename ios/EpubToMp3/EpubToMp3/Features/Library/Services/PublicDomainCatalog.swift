import Foundation

struct PublicDomainCatalog {
    enum Language: String, CaseIterable {
        case all, portuguese = "pt", english = "en"

        var label: String { L10n.string("discovery.language.\(rawValue)") }
    }

    enum Format: String, CaseIterable {
        case epub, pdf

        var mediaType: String { self == .epub ? "application/epub+zip" : "application/pdf" }
        var signature: Data { self == .epub ? Data([0x50, 0x4B, 0x03, 0x04]) : Data("%PDF-".utf8) }
    }

    enum Provider: String {
        case gutenberg, brasiliana, camara, wikisource

        var label: String { L10n.string("discovery.provider.\(rawValue)") }
        var rights: String { L10n.string("discovery.rights.\(rawValue)") }

        var filenameLabel: String {
            switch self {
            case .gutenberg: return "Gutenberg"
            case .brasiliana: return "BBM-USP"
            case .camara: return "Camara"
            case .wikisource: return "Wikisource"
            }
        }

        func downloadRequest(for url: URL) -> URLRequest {
            guard self == .wikisource else { return URLRequest(url: url, timeoutInterval: 30) }
            // The site writes the EPUB while the request waits, and asks programs to name themselves.
            var request = URLRequest(url: url, timeoutInterval: 120)
            request.setValue("PublicBookSearch/1.0", forHTTPHeaderField: "User-Agent")
            return request
        }

        func acceptsDownload(from url: URL) -> Bool {
            guard url.scheme == "https", url.user == nil, url.password == nil, url.port == nil else {
                return false
            }
            switch self {
            case .gutenberg: return ["gutenberg.org", "www.gutenberg.org"].contains(url.host ?? "")
            case .brasiliana: return url.host == "digital.bbm.usp.br"
            case .camara: return false // Validated against the exact curated file below.
            case .wikisource: return url.host == "ws-export.wmcloud.org"
            }
        }
    }

    struct Edition: Identifiable {
        struct ID: Hashable {
            let provider: Provider
            let number: Int
        }

        let id: ID
        let title: String
        let authors: [String]
        let languages: [String]
        let files: [(format: Format, url: URL)]
        let source: URL

        var attribution: String { "\(id.provider.label) · \(id.provider.rights)" }

        var detail: String {
            let languageNames = languages.map { Locale.current.localizedString(forLanguageCode: $0) ?? $0 }
            return [authors.joined(separator: ", "), languageNames.joined(separator: ", "),
                    files.map { $0.format.rawValue.uppercased() }.joined(separator: " / ")]
                .filter { !$0.isEmpty }.joined(separator: " · ")
        }
    }

    struct Page {
        let editions: [Edition]
        let hasMore: Bool
        let gutenbergUnavailable: Bool
    }

    /// One `converter_public_books_json_v1` answer.
    private struct Reply: Decodable {
        struct Book: Decodable {
            struct File: Decodable {
                let format: String
                let url: String
            }

            let provider: String
            let id: Int
            let title: String
            let authors: [String]
            let languages: [String]
            let files: [File]
            let source: String
        }

        let state: String
        let books: [Book]
        let hasMore: Bool
    }

    private enum Failure: Error { case response, file }

    static let brazilianCatalog = URL(string: "https://meclivros.mec.gov.br/search")!
    // The publisher offers free downloads of this edition with its own editorial material.
    private static let camaraEdition = Edition(
        id: Edition.ID(provider: .camara, number: 28739), title: "Dom Casmurro",
        authors: ["Machado de Assis"], languages: ["pt"],
        files: [
            (.epub, URL(string: "https://bd-rest.camara.leg.br/server/api/core/bitstreams/2b30f5a5-5e5f-49fd-9db7-f4a6c31c457f/content")!),
            (.pdf, URL(string: "https://bd-rest.camara.leg.br/server/api/core/bitstreams/8835c1ee-9566-4465-bc91-ce7003a6d4de/content")!),
        ],
        source: URL(string: "https://livraria.camara.leg.br/produto/dom-casmurro/")!)
    // Each EPUB's metadata identifies the edition and its public-domain status in the US.
    // Rust lists these while the catalog is unreachable; here they name the verified mirror files.
    private static let reviewedGutenbergEditions = [
        reviewedEdition(57001, title: "Papeis Avulsos", author: "Machado de Assis", language: "pt",
                        epub: "https://gutenberg.pglaf.org/cache/epub/57001/pg57001-images-3.epub"),
        reviewedEdition(11, title: "Alice's Adventures in Wonderland", author: "Lewis Carroll", language: "en",
                        epub: "https://gutenberg.pglaf.org/cache/epub/11/pg11-images-3.epub"),
        reviewedEdition(1342, title: "Pride and Prejudice", author: "Jane Austen", language: "en",
                        epub: "https://gutenberg.pglaf.org/cache/epub/1342/pg1342.epub"),
        reviewedEdition(76, title: "Adventures of Huckleberry Finn", author: "Mark Twain", language: "en",
                        epub: "https://gutenberg.pglaf.org/cache/epub/76/pg76.epub"),
    ]

    private static func gutenbergSource(for number: Int) -> URL {
        URL(string: "https://www.gutenberg.org/ebooks/\(number)")!
    }

    private static func reviewedEdition(_ number: Int, title: String, author: String, language: String,
                                        epub: String) -> Edition {
        Edition(id: Edition.ID(provider: .gutenberg, number: number), title: title,
                authors: [author], languages: [language], files: [(.epub, URL(string: epub)!)],
                source: gutenbergSource(for: number))
    }

    private typealias DownloadDestination = @Sendable (URL) -> Bool

    private struct DownloadLocation {
        let url: URL
        let format: Format
        let acceptsDestination: DownloadDestination

        static func exact(_ url: URL, format: Format) -> DownloadLocation {
            DownloadLocation(url: url, format: format, acceptsDestination: {
                $0.absoluteString == url.absoluteString
            })
        }
    }

    /// The largest curated edition is under 10 MB, so this cap is generous and only stops abuse.
    /// It is checked once the file has arrived: it bounds what stays on disk, not the transfer itself.
    static let defaultMaximumDownloadBytes = 200 * 1024 * 1024

    /// Where Rust keeps Project Gutenberg's catalog file between searches.
    static var cacheDirectory: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("PublicBooks", isDirectory: true)
    }

    /// Request JSON in, reply JSON out; blocks on the network while the cached catalog is missing or old.
    private let searchReply: (Data) throws -> Data
    private let downloadFile: (DownloadLocation, Provider) async throws -> (URL, URLResponse)
    private let maximumDownloadBytes: Int

    init(session: URLSession = .shared,
         searchReply: ((Data) throws -> Data)? = nil,
         downloadFile: ((URLRequest, Provider) async throws -> (URL, URLResponse))? = nil,
         maximumDownloadBytes: Int = PublicDomainCatalog.defaultMaximumDownloadBytes) {
        self.maximumDownloadBytes = maximumDownloadBytes
        self.searchReply = searchReply ?? { try ConverterFFIAdapter.shared.publicBooksJSON(request: $0) }
        self.downloadFile = { location, provider in
            let request = provider.downloadRequest(for: location.url)
            if let downloadFile { return try await downloadFile(request, provider) }
            let redirects = DownloadRedirects(acceptsDestination: location.acceptsDestination)
            return try await session.download(for: request, delegate: redirects)
        }
    }

    /// Matching, paging and the catalog are Rust's (`public_books`), the same on every client.
    func search(query: String, language: Language, page: Int) async throws -> Page {
        let request = try JSONSerialization.data(withJSONObject: [
            "query": query, "language": language.rawValue, "page": page,
            "cacheDir": Self.cacheDirectory.path,
        ])
        let searchReply = self.searchReply
        let reply: Data = try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(with: Result { try searchReply(request) })
            }
        }
        try Task.checkCancellation()
        return try Self.page(from: reply)
    }

    static func page(from reply: Data) throws -> Page {
        let reply = try JSONDecoder().decode(Reply.self, from: reply)
        guard reply.state != "failed" else { throw Failure.response }
        return Page(editions: reply.books.compactMap(edition), hasMore: reply.hasMore,
                    gutenbergUnavailable: reply.state == "catalogUnavailable")
    }

    /// Only the files `download` would accept are listed.
    private static func edition(_ book: Reply.Book) -> Edition? {
        guard let provider = Provider(rawValue: book.provider), book.id > 0, !book.title.isEmpty,
              let source = URL(string: book.source), source.scheme == "https" else { return nil }
        let files: [(format: Format, url: URL)] = book.files.compactMap { file in
            guard let format = Format(rawValue: file.format), let url = URL(string: file.url) else { return nil }
            return (format, url)
        }
        let listed = Edition(id: Edition.ID(provider: provider, number: book.id), title: book.title,
                             authors: book.authors, languages: book.languages, files: files, source: source)
        let accepted = Set(downloadLocations(for: listed).map(\.format))
        let downloadable = files.filter { accepted.contains($0.format) }
        guard !downloadable.isEmpty else { return nil }
        return Edition(id: listed.id, title: listed.title, authors: listed.authors, languages: listed.languages,
                       files: downloadable, source: source)
    }

    private static func downloadLocations(for edition: Edition) -> [DownloadLocation] {
        let provider = edition.id.provider
        if provider == .camara {
            guard edition.id == camaraEdition.id else { return [] }
            return camaraEdition.files.compactMap { file in
                let location = DownloadLocation.exact(file.url, format: file.format)
                guard edition.files.contains(where: {
                    $0.format == file.format && location.acceptsDestination($0.url)
                }) else { return nil }
                return location
            }
        }
        let reviewedEdition = reviewedGutenbergEditions.first { $0.id == edition.id }
        return edition.files.flatMap { file -> [DownloadLocation] in
            let original = DownloadLocation(url: file.url, format: file.format, acceptsDestination: {
                provider.acceptsDownload(from: $0)
            })
            let isTrustedOriginal = original.acceptsDestination(file.url)
            guard file.format == .epub, let mirror = reviewedEdition?.files.first?.url else {
                return isTrustedOriginal ? [original] : []
            }
            let mirrorLocation = DownloadLocation.exact(mirror, format: .epub)
            if mirrorLocation.acceptsDestination(file.url) { return [mirrorLocation] }
            return isTrustedOriginal ? [mirrorLocation, original] : []
        }
    }

    func download(_ edition: Edition) async throws -> URL {
        try Task.checkCancellation()
        for location in Self.downloadLocations(for: edition) {
            try Task.checkCancellation()
            do {
                let (temporaryFile, response) = try await downloadFile(location, edition.id.provider)
                defer { try? FileManager.default.removeItem(at: temporaryFile) }
                try Task.checkCancellation()
                guard Self.success(response), let url = response.url, location.acceptsDestination(url) else {
                    throw Failure.response
                }
                return try Self.stage(temporaryFile, edition: edition, format: location.format,
                                      maximumBytes: maximumDownloadBytes)
            } catch {
                try Task.checkCancellation()
                if error is CancellationError || (error as? URLError)?.code == .cancelled { throw CancellationError() }
            }
        }
        throw Failure.file
    }

    private static func stage(_ file: URL, edition: Edition, format: Format, maximumBytes: Int) throws -> URL {
        let size = (try FileManager.default.attributesOfItem(atPath: file.path)[.size] as? NSNumber)?.intValue ?? Int.max
        guard size <= maximumBytes else { throw Failure.file }
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        guard try handle.read(upToCount: format.signature.count) == format.signature else { throw Failure.file }
        if format == .epub {
            // Rust's acceptance policy, which also refuses the copyrighted books Gutenberg hosts.
            let request = try JSONSerialization.data(withJSONObject: ["path": file.path])
            let reply = try ConverterFFIAdapter.shared.epubDownloadCheckJSON(request: request)
            let verdict = try JSONSerialization.jsonObject(with: reply) as? [String: Any]
            guard verdict?["ok"] as? Bool == true else { throw Failure.file }
        }
        let manager = FileManager.default
        let directory = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let title = edition.title.components(separatedBy: CharacterSet.controlCharacters.union(
            CharacterSet(charactersIn: "/\\:"))).joined(separator: " ")
        let truncatedTitle = String(decoding: title.utf8.prefix(120), as: UTF8.self)
        let provider = edition.id.provider.filenameLabel
        let filename = "\(truncatedTitle) - \(provider) \(edition.id.number)"
        let url = directory.appendingPathComponent(filename).appendingPathExtension(format.rawValue)
        try manager.createDirectory(at: directory, withIntermediateDirectories: false)
        do {
            try manager.moveItem(at: file, to: url)
            return url
        } catch {
            try? manager.removeItem(at: directory)
            throw error
        }
    }

    private static func success(_ response: URLResponse) -> Bool {
        guard let response = response as? HTTPURLResponse else { return false }
        return (200..<300).contains(response.statusCode)
    }

    private final class DownloadRedirects: NSObject, URLSessionTaskDelegate {
        let acceptsDestination: DownloadDestination

        init(acceptsDestination: @escaping DownloadDestination) {
            self.acceptsDestination = acceptsDestination
        }

        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(request.url.map(acceptsDestination) == true ? request : nil)
        }
    }
}

extension ConverterFFIAdapter {
    private typealias JSONCall = @convention(c) (UnsafePointer<CChar>?) -> UnsafeMutablePointer<CChar>?

    /// Public-domain book search; blocks on the network while the cached catalog is missing or old.
    func publicBooksJSON(request: Data) throws -> Data {
        let symbol = handle.flatMap { dlsym($0, "converter_public_books_json_v1") }.map {
            unsafeBitCast($0, to: JSONCall.self)
        }
        return try callJSON(symbol, request: request)
    }

    /// Whether a downloaded EPUB may enter the library: `{path}` in, `{ok, reason?}` out.
    func epubDownloadCheckJSON(request: Data) throws -> Data {
        let symbol = handle.flatMap { dlsym($0, "converter_epub_download_check_json_v1") }.map {
            unsafeBitCast($0, to: JSONCall.self)
        }
        return try callJSON(symbol, request: request)
    }
}
