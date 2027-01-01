import XCTest
@testable import EpubToMp3

/// Rust owns the search (`converter-core` `public_books`); these helpers feed it without the network.
enum PublicBooksFixture {
    static let catalogFile = "pg_catalog.csv.gz"
    static let brasiliana = #"{"provider":"brasiliana","id":4828,"title":"Dom Casmurro","authors":["Machado de Assis"],"languages":["pt"],"files":[{"format":"pdf","url":"https://digital.bbm.usp.br/bitstream/bbm/4828/1/002038_COMPLETO.pdf"}],"source":"https://digital.bbm.usp.br/handle/bbm/4828"}"#
    static let camara = #"{"provider":"camara","id":28739,"title":"Dom Casmurro","authors":["Machado de Assis"],"languages":["pt"],"files":[{"format":"epub","url":"https://bd-rest.camara.leg.br/server/api/core/bitstreams/2b30f5a5-5e5f-49fd-9db7-f4a6c31c457f/content"},{"format":"pdf","url":"https://bd-rest.camara.leg.br/server/api/core/bitstreams/8835c1ee-9566-4465-bc91-ce7003a6d4de/content"}],"source":"https://livraria.camara.leg.br/produto/dom-casmurro/"}"#

    /// The small catalog the Rust tests use, in the layout of Project Gutenberg's own file.
    static var recordedCatalog: URL {
        URL(fileURLWithPath: #filePath)
            .appendingPathComponent("../../../../crates/converter-core/tests/fixtures/\(catalogFile)").standardized
    }

    /// Rust's real search over the recorded catalog only, fresh in its own cache folder.
    static func search() throws -> @Sendable (Data) throws -> Data {
        let manager = FileManager.default
        let directory = manager.temporaryDirectory.appendingPathComponent("public-books-\(UUID())", isDirectory: true)
        try manager.createDirectory(at: directory, withIntermediateDirectories: true)
        try manager.copyItem(at: recordedCatalog, to: directory.appendingPathComponent(catalogFile))
        return { request in
            var fields = try XCTUnwrap(JSONSerialization.jsonObject(with: request) as? [String: Any])
            fields["cacheDir"] = directory.path
            fields["catalogOnly"] = true
            return try ConverterFFIAdapter.shared.publicBooksJSON(
                request: JSONSerialization.data(withJSONObject: fields))
        }
    }

    static func wikisource(epub: String) -> String {
        #"{"provider":"wikisource","id":5988,"title":"Memórias Póstumas de Brás Cubas","authors":[],"languages":["pt"],"files":[{"format":"epub","url":"\#(epub)"}],"source":"https://pt.wikisource.org/wiki/Mem%C3%B3rias_P%C3%B3stumas_de_Br%C3%A1s_Cubas"}"#
    }

    static func gutenberg(_ number: Int, title: String, epub: String? = nil, pdf: String? = nil) -> String {
        let epubURL = epub ?? "https://www.gutenberg.org/ebooks/\(number).epub3.images"
        var files = [#"{"format":"epub","url":"\#(epubURL)"}"#]
        if let pdf { files.append(#"{"format":"pdf","url":"\#(pdf)"}"#) }
        return #"{"provider":"gutenberg","id":\#(number),"title":"\#(title)","authors":["Machado de Assis"],"languages":["pt"],"files":[\#(files.joined(separator: ","))],"source":"https://www.gutenberg.org/ebooks/\#(number)"}"#
    }

    /// One answer in Rust's reply format.
    static func reply(_ state: String, _ books: [String], hasMore: Bool = false) -> Data {
        Data(#"{"state":"\#(state)","books":[\#(books.joined(separator: ","))],"hasMore":\#(hasMore)}"#.utf8)
    }

    /// What Rust answers while Project Gutenberg's catalog cannot be fetched.
    static func unavailable(_ books: [String]) -> @Sendable (Data) throws -> Data {
        { _ in reply("catalogUnavailable", books) }
    }
}

/// Fails every request, so a test proves that nothing depends on the network.
private final class OfflineProtocol: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
    }
    override func stopLoading() {}
}

private final class Requests: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [[String: Any]] = []

    var all: [[String: Any]] {
        lock.lock()
        defer { lock.unlock() }
        return stored
    }

    func add(_ request: Data) {
        let fields = (try? JSONSerialization.jsonObject(with: request)) as? [String: Any] ?? [:]
        lock.lock()
        defer { lock.unlock() }
        stored.append(fields)
    }
}

final class PublicDomainCatalogTests: XCTestCase {
    /// PUBLIC-DOMAIN-SEARCH-BROKEN-20261230: the search stopped working when a third-party
    /// index stopped answering. With Project Gutenberg's own catalog file in the cache folder,
    /// a book outside the short verified list is found without any network.
    func testSearchFindsACatalogBookWithoutTheNetwork() async throws {
        let manager = FileManager.default
        let cache = manager.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("PublicBooks", isDirectory: true)
        let recorded = URL(fileURLWithPath: #filePath)
            .appendingPathComponent("../../../../crates/converter-core/tests/fixtures/pg_catalog.csv.gz").standardized
        let file = cache.appendingPathComponent("pg_catalog.csv.gz")
        let kept = cache.appendingPathComponent("kept-\(UUID())")
        try manager.createDirectory(at: cache, withIntermediateDirectories: true)
        let hadCatalog = (try? manager.moveItem(at: file, to: kept)) != nil
        defer {
            try? manager.removeItem(at: file)
            if hadCatalog { try? manager.moveItem(at: kept, to: file) }
        }
        try manager.copyItem(at: recorded, to: file)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [OfflineProtocol.self]
        let catalog = PublicDomainCatalog(session: URLSession(configuration: configuration))

        let page = try await catalog.search(query: "tom sawyer", language: .english, page: 1)
        XCTAssertEqual(page.editions.map(\.id), [.init(provider: .gutenberg, number: 74)])
        XCTAssertFalse(page.gutenbergUnavailable)
    }

    func testSearchAsksRustWithTheQueryLanguagePageAndCacheFolder() async throws {
        let requests = Requests()
        let catalog = PublicDomainCatalog(searchReply: { request in
            requests.add(request)
            return PublicBooksFixture.reply("noResults", [])
        })
        let page = try await catalog.search(query: "Machado & Assis +", language: .portuguese, page: 2)
        XCTAssertTrue(page.editions.isEmpty)
        let request = try XCTUnwrap(requests.all.first)
        XCTAssertEqual(requests.all.count, 1)
        XCTAssertEqual(request["query"] as? String, "Machado & Assis +")
        XCTAssertEqual(request["language"] as? String, "pt")
        XCTAssertEqual(request["page"] as? Int, 2)
        XCTAssertEqual(request["cacheDir"] as? String, PublicDomainCatalog.cacheDirectory.path)
        _ = try await catalog.search(query: "x", language: .all, page: 1)
        XCTAssertEqual(requests.all.last?["language"] as? String, "all")
    }

    func testOnlyEditionsFromKnownProvidersWithSupportedTrustedFilesAreListed() throws {
        let other = PublicBooksFixture.gutenberg(3, title: "Other provider")
            .replacingOccurrences(of: #""provider":"gutenberg""#, with: #""provider":"elsewhere""#)
        let unsupported = PublicBooksFixture.gutenberg(5, title: "Unsupported edition")
            .replacingOccurrences(of: #""format":"epub""#, with: #""format":"txt""#)
        let reply = PublicBooksFixture.reply("results", [
            PublicBooksFixture.gutenberg(55752, title: "Dom Casmurro",
                                         pdf: "https://www.gutenberg.org/cache/epub/55752/edition.pdf"),
            PublicBooksFixture.gutenberg(2, title: "PDF edition", epub: "https://gutenberg.example/edition.epub",
                                         pdf: "https://www.gutenberg.org/cache/epub/2/edition.pdf"),
            other, unsupported,
            PublicBooksFixture.gutenberg(6, title: "Plain HTTP", epub: "http://www.gutenberg.org/ebooks/6.epub3.images"),
        ], hasMore: true)
        let page = try PublicDomainCatalog.page(from: reply)
        XCTAssertTrue(page.hasMore)
        XCTAssertFalse(page.gutenbergUnavailable)
        XCTAssertEqual(page.editions.map(\.id.number), [55752, 2])
        XCTAssertEqual(page.editions.map { $0.files.map { $0.format } }, [[.epub, .pdf], [.pdf]])
        XCTAssertEqual(page.editions.first?.source.absoluteString, "https://www.gutenberg.org/ebooks/55752")
        XCTAssertEqual(page.editions.first?.languages, ["pt"])
    }

    private static let wikisourceEPUB =
        "https://ws-export.wmcloud.org/?format=epub&lang=pt&page=Mem%C3%B3rias_P%C3%B3stumas_de_Br%C3%A1s_Cubas"

    func testAWikisourceWorkIsListedAndDownloadsItsGeneratedEPUB() async throws {
        let reply = PublicBooksFixture.reply("results", [PublicBooksFixture.wikisource(epub: Self.wikisourceEPUB)])
        var requests: [URLRequest] = []
        let catalog = PublicDomainCatalog(searchReply: { _ in reply }, downloadFile: { request, provider in
            XCTAssertEqual(provider, .wikisource)
            requests.append(request)
            let url = try XCTUnwrap(request.url)
            let response = try XCTUnwrap(HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil))
            return (try EpubFixture.create(rights: "Creative Commons BY-SA 3.0"), response)
        })
        let page = try await catalog.search(query: "memórias póstumas", language: .portuguese, page: 1)
        let edition = try XCTUnwrap(page.editions.first)
        XCTAssertEqual(edition.id, .init(provider: .wikisource, number: 5988))
        XCTAssertEqual(edition.files.map(\.format), [.epub])
        XCTAssertEqual(edition.attribution,
                       "Wikisource · \(L10n.string("discovery.rights.wikisource"))")
        XCTAssertNotEqual(L10n.string("discovery.rights.wikisource"), "discovery.rights.wikisource")

        let file = try await catalog.download(edition)
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        XCTAssertEqual(file.lastPathComponent, "Memórias Póstumas de Brás Cubas - Wikisource 5988.epub")
        XCTAssertEqual(requests.map { $0.url?.absoluteString }, [Self.wikisourceEPUB])
        // Written on demand, so it may take longer than a stored file, but still ends.
        XCTAssertEqual(requests.first?.timeoutInterval, 120)
        XCTAssertEqual(requests.first?.value(forHTTPHeaderField: "User-Agent"), "PublicBookSearch/1.0")
    }

    func testAWikisourceDownloadFromAnotherHostIsRefused() async throws {
        for other in ["https://ws-export.wmcloud.org.example.com/?format=epub", "http://ws-export.wmcloud.org/?format=epub",
                      "https://pt.wikisource.org/wiki/Iracema", "https://www.gutenberg.org/ebooks/1.epub3.images"] {
            let reply = PublicBooksFixture.reply("results", [PublicBooksFixture.wikisource(epub: other)])
            XCTAssertTrue(try PublicDomainCatalog.page(from: reply).editions.isEmpty, other)
        }

        let reply = PublicBooksFixture.reply("results", [PublicBooksFixture.wikisource(epub: Self.wikisourceEPUB)])
        let edition = try XCTUnwrap(try PublicDomainCatalog.page(from: reply).editions.first)
        let catalog = PublicDomainCatalog(downloadFile: { _, _ in
            let redirected = try XCTUnwrap(URL(string: "https://www.gutenberg.org/ebooks/1.epub3.images"))
            let response = try XCTUnwrap(HTTPURLResponse(url: redirected, statusCode: 200, httpVersion: nil, headerFields: nil))
            return (try EpubFixture.create(), response)
        })
        do {
            let file = try await catalog.download(edition)
            try? FileManager.default.removeItem(at: file.deletingLastPathComponent())
            XCTFail("An EPUB from another host must be rejected")
        } catch {
            XCTAssertFalse(error is CancellationError)
        }
    }

    func testAFailedOrUnreadableAnswerNeverBecomesAnEmptySuccessfulResult() {
        XCTAssertThrowsError(try PublicDomainCatalog.page(from: Data("<html>Unavailable</html>".utf8)))
        XCTAssertThrowsError(try PublicDomainCatalog.page(from: PublicBooksFixture.reply("failed", [])))
        XCTAssertNoThrow(try PublicDomainCatalog.page(from: PublicBooksFixture.reply("noResults", [])))
    }

    func testBrazilianEditionsLeadTheFirstPageWithAccentInsensitiveTitleAndAuthorMatching() async throws {
        let catalog = PublicDomainCatalog(searchReply: try PublicBooksFixture.search())

        let first = try await catalog.search(query: "Cásmurro MÁCHADO", language: .portuguese, page: 1)
        XCTAssertEqual(first.editions.map(\.id.provider), [.brasiliana, .camara, .gutenberg])
        XCTAssertEqual(first.editions.last?.id.number, 55752)
        XCTAssertFalse(first.hasMore)
        XCTAssertFalse(first.gutenbergUnavailable)
        XCTAssertEqual(first.editions.first?.source.absoluteString, "https://digital.bbm.usp.br/handle/bbm/4828")
        XCTAssertEqual(first.editions.first?.files.map(\.format), [.pdf])

        let author = try await catalog.search(query: "Assis", language: .all, page: 1)
        XCTAssertEqual(author.editions.first?.id.provider, .brasiliana)
        let second = try await catalog.search(query: "Casmurro", language: .all, page: 2)
        XCTAssertTrue(second.editions.isEmpty)
        let english = try await catalog.search(query: "Casmurro", language: .english, page: 1)
        XCTAssertTrue(english.editions.isEmpty)
        let unrelated = try await catalog.search(query: "Papéis", language: .portuguese, page: 1)
        XCTAssertFalse(unrelated.gutenbergUnavailable)
        XCTAssertEqual(unrelated.editions.map(\.title), ["Papeis Avulsos"])
        XCTAssertEqual(unrelated.editions.first?.files.first?.url.host, "www.gutenberg.org")
    }

    @MainActor
    func testBrazilianPDFCanBeImportedWhenTheCatalogIsUnavailable() async throws {
        let catalog = PublicDomainCatalog(searchReply: PublicBooksFixture.unavailable(
            [PublicBooksFixture.brasiliana, PublicBooksFixture.camara]), downloadFile: { request, provider in
            XCTAssertEqual(provider, .brasiliana)
            let url = try XCTUnwrap(request.url)
            XCTAssertEqual(url.absoluteString, "https://digital.bbm.usp.br/bitstream/bbm/4828/1/002038_COMPLETO.pdf")
            let response = try XCTUnwrap(HTTPURLResponse(
                url: url, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "application/octet-stream"]))
            let fixture = try PdfFixture.createSinglePage(title: "Dom Casmurro", author: "Machado de Assis")
            return (fixture, response)
        })
        let result = try await catalog.search(query: "Casmurro", language: .all, page: 1)
        let edition = try XCTUnwrap(result.editions.first { $0.id.provider == .brasiliana })
        XCTAssertEqual(result.editions.count, 2)
        XCTAssertFalse(result.hasMore)
        XCTAssertTrue(result.gutenbergUnavailable)

        let manager = FileManager.default
        let root = manager.temporaryDirectory.appendingPathComponent("discovery-library-\(UUID())")
        let suite = "library.discovery.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer {
            try? manager.removeItem(at: root)
            defaults.removePersistentDomain(forName: suite)
        }
        let store = LibraryStore(defaults: defaults, importDirectory: root)
        let file = try await catalog.download(edition)
        defer { try? manager.removeItem(at: file.deletingLastPathComponent()) }
        let book = try await store.importBookAsync(from: file)
        XCTAssertEqual(book.fileType, .pdf)
        XCTAssertEqual(store.books.map(\.id), [book.id])
    }

    func testBrazilianDownloadRejectsRedirectToOtherProviderEvenWithValidPDF() async throws {
        let catalog = PublicDomainCatalog(searchReply: PublicBooksFixture.unavailable(
            [PublicBooksFixture.brasiliana, PublicBooksFixture.camara]), downloadFile: { _, _ in
            let redirect = try XCTUnwrap(URL(string: "https://www.gutenberg.org/ebook.pdf"))
            let response = try XCTUnwrap(HTTPURLResponse(url: redirect, statusCode: 200,
                                                         httpVersion: nil, headerFields: ["Content-Type": "application/pdf"]))
            let fixture = try PdfFixture.createSinglePage(title: "Dom Casmurro", author: "Machado de Assis")
            return (fixture, response)
        })
        let result = try await catalog.search(query: "Casmurro", language: .all, page: 1)
        let edition = try XCTUnwrap(result.editions.first { $0.id.provider == .brasiliana })
        do {
            let file = try await catalog.download(edition)
            try? FileManager.default.removeItem(at: file.deletingLastPathComponent())
            XCTFail("A PDF from another provider must be rejected")
        } catch {
            XCTAssertFalse(error is CancellationError)
        }
    }

    @MainActor
    func testCamaraPrefersEPUBAndUsesPDFWhenEPUBResponseHasAnUnreviewedDestination() async throws {
        let epubURL = "https://bd-rest.camara.leg.br/server/api/core/bitstreams/2b30f5a5-5e5f-49fd-9db7-f4a6c31c457f/content"
        let pdfURL = "https://bd-rest.camara.leg.br/server/api/core/bitstreams/8835c1ee-9566-4465-bc91-ce7003a6d4de/content"
        let files = FileManager.default
        let root = files.temporaryDirectory.appendingPathComponent("camara-library-\(UUID())")
        let suite = "library.discovery.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer {
            try? files.removeItem(at: root)
            defaults.removePersistentDomain(forName: suite)
        }
        let store = LibraryStore(defaults: defaults, importDirectory: root)
        for redirected in [false, true] {
            var requested: [String] = []
            let catalog = PublicDomainCatalog(searchReply: try PublicBooksFixture.search(), downloadFile: { request, provider in
                XCTAssertEqual(provider, .camara)
                let url = try XCTUnwrap(request.url)
                requested.append(url.absoluteString)
                let isEPUB = url.absoluteString == epubURL
                // The PDF bitstream is curated, but it is not an approved destination for the EPUB.
                let target = isEPUB && redirected ? try XCTUnwrap(URL(string: pdfURL)) : url
                let response = try XCTUnwrap(HTTPURLResponse(
                    url: target, statusCode: 200, httpVersion: nil, headerFields: nil))
                let fixture = isEPUB ? try EpubFixture.create() : try PdfFixture.createSinglePage()
                return (fixture, response)
            })
            let result = try await catalog.search(query: "Cásmurro", language: .portuguese, page: 1)
            let edition = try XCTUnwrap(result.editions.first { $0.id.provider == .camara })
            let file = try await catalog.download(edition)
            defer { try? files.removeItem(at: file.deletingLastPathComponent()) }
            let book = try await store.importBookAsync(from: file)
            XCTAssertEqual(book.fileType, redirected ? .pdf : .epub)
            XCTAssertEqual(requested, redirected ? [epubURL, pdfURL] : [epubURL])
        }
    }

    func testCamaraRejectsUncuratedBitstreamBeforeSendingARequest() async throws {
        let url = try XCTUnwrap(URL(string: "https://bd-rest.camara.leg.br/server/api/core/bitstreams/other/content"))
        let edition = PublicDomainCatalog.Edition(
            id: .init(provider: .camara, number: 28739), title: "Dom Casmurro",
            authors: ["Machado de Assis"], languages: ["pt"], files: [(.epub, url)], source: url)
        let catalog = PublicDomainCatalog(downloadFile: { _, _ in
            XCTFail("Only the curated Câmara bitstream may be requested")
            throw URLError(.unsupportedURL)
        })
        do {
            let file = try await catalog.download(edition)
            try? FileManager.default.removeItem(at: file.deletingLastPathComponent())
            XCTFail("An uncurated bitstream must be rejected")
        } catch {
            XCTAssertFalse(error is CancellationError)
        }
    }

    func testCancelledSearchDoesNotReturnResults() async {
        let answer = DispatchSemaphore(value: 0)
        let catalog = PublicDomainCatalog(searchReply: { _ in
            answer.wait()
            return PublicBooksFixture.reply("results", [PublicBooksFixture.brasiliana])
        })
        let pending = Task { try await catalog.search(query: "Casmurro", language: .all, page: 1) }
        pending.cancel()
        answer.signal()
        do {
            _ = try await pending.value
            XCTFail("A cancelled search must throw")
        } catch {
            XCTAssertTrue(error is CancellationError)
        }
    }

    // MARK: - Untrusted files

    /// Project Gutenberg also hosts books that are still under copyright and says so in the EPUB.
    func testCopyrightedGutenbergEPUBIsNotImported() async throws {
        let manager = FileManager.default
        for (rights, accepted) in [("Copyrighted. Read the copyright notice inside this book for details.", false),
                                   ("Public domain in the USA.", true)] {
            let catalog = PublicDomainCatalog(downloadFile: { request, _ in
                let file = try EpubFixture.create(rights: rights)
                return (file, try XCTUnwrap(HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)))
            })
            let edition = PublicDomainCatalog.Edition(
                id: .init(provider: .gutenberg, number: 55752), title: "Dom Casmurro", authors: [], languages: ["pt"],
                files: [(.epub, URL(string: "https://www.gutenberg.org/ebooks/55752.epub3.images")!)],
                source: URL(string: "https://www.gutenberg.org/ebooks/55752")!)
            do {
                let file = try await catalog.download(edition)
                try? manager.removeItem(at: file.deletingLastPathComponent())
                XCTAssertTrue(accepted, rights)
            } catch {
                XCTAssertFalse(accepted, rights)
            }
        }
    }

    func testDownloadedFileAboveTheCapIsRejectedAndNothingIsStaged() async throws {
        let fixture = try EpubFixture.create()
        let manager = FileManager.default
        defer { try? manager.removeItem(at: fixture) }
        let size = try XCTUnwrap(manager.attributesOfItem(atPath: fixture.path)[.size] as? NSNumber).intValue
        func catalog(maximumDownloadBytes: Int) -> PublicDomainCatalog {
            PublicDomainCatalog(downloadFile: { request, _ in
                let file = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
                try manager.copyItem(at: fixture, to: file)
                return (file, try XCTUnwrap(HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)))
            }, maximumDownloadBytes: maximumDownloadBytes)
        }
        do {
            _ = try await catalog(maximumDownloadBytes: size - 1).download(testEdition())
            XCTFail("A file above the cap must be rejected")
        } catch {}
        let accepted = try await catalog(maximumDownloadBytes: size).download(testEdition())
        defer { try? manager.removeItem(at: accepted.deletingLastPathComponent()) }
        XCTAssertEqual(accepted.pathExtension, "epub")
    }

    func testHTTP200WithAnHTMLBodyIsNotImportedAsABook() async throws {
        let manager = FileManager.default
        let catalog = PublicDomainCatalog(downloadFile: { request, _ in
            let file = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try Data("<html><body>Service unavailable</body></html>".utf8).write(to: file)
            return (file, try XCTUnwrap(HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)))
        })
        do {
            _ = try await catalog.download(testEdition())
            XCTFail("An HTML page is not an EPUB")
        } catch {}
    }

    func testEPUBDownloadUsesTheLibraryIdentityAndKeepsOneBookOnRetry() async throws {
        let fixture = try EpubFixture.create()
        let manager = FileManager.default
        let root = manager.temporaryDirectory.appendingPathComponent("discovery-library-\(UUID())")
        defer {
            try? manager.removeItem(at: fixture)
            try? manager.removeItem(at: root)
        }
        let suite = "library.discovery.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = LibraryStore(defaults: defaults, importDirectory: root)
        var requested: [URL] = []
        let catalog = PublicDomainCatalog(downloadFile: { request, _ in
            let url = try XCTUnwrap(request.url)
            requested.append(url)
            let file = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try manager.copyItem(at: fixture, to: file)
            return (file, try XCTUnwrap(HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)))
        })
        let edition = testEdition()
        let firstFile = try await catalog.download(edition)
        defer { try? manager.removeItem(at: firstFile.deletingLastPathComponent()) }
        let first = try await store.importBookAsync(from: firstFile)
        let secondFile = try await catalog.download(edition)
        defer { try? manager.removeItem(at: secondFile.deletingLastPathComponent()) }
        let second = try await store.importBookAsync(from: secondFile)
        XCTAssertEqual(first.fileType, .epub)
        XCTAssertEqual(second.id, first.id)
        XCTAssertEqual(store.books.map(\.id), [first.id])
        XCTAssertEqual(requested, [edition.files[0].url, edition.files[0].url])
    }

    func testReviewedEditionOfferedWhileTheCatalogIsUnavailableDownloadsItsVerifiedEPUB() async throws {
        let mirror = "https://gutenberg.pglaf.org/cache/epub/57001/pg57001-images-3.epub"
        var requested: [String] = []
        let catalog = PublicDomainCatalog(searchReply: PublicBooksFixture.unavailable(
            [PublicBooksFixture.gutenberg(57001, title: "Papeis Avulsos", epub: mirror)]), downloadFile: { request, provider in
            XCTAssertEqual(provider, .gutenberg)
            let url = try XCTUnwrap(request.url)
            requested.append(url.absoluteString)
            let response = try XCTUnwrap(HTTPURLResponse(
                url: url, statusCode: 200, httpVersion: nil, headerFields: nil))
            return (try EpubFixture.create(), response)
        })
        let page = try await catalog.search(query: "Papéis", language: .portuguese, page: 1)
        XCTAssertTrue(page.gutenbergUnavailable)
        XCTAssertFalse(page.hasMore)
        XCTAssertEqual(page.editions.map(\.id), [.init(provider: .gutenberg, number: 57001)])
        XCTAssertEqual(page.editions.first?.source.absoluteString, "https://www.gutenberg.org/ebooks/57001")
        XCTAssertEqual(page.editions.first?.files.map(\.format), [.epub])
        let file = try await catalog.download(XCTUnwrap(page.editions.first))
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        XCTAssertEqual(file.pathExtension, "epub")
        XCTAssertEqual(requested, [mirror])
    }

    func testVerifiedGutenbergMirrorIsTriedBeforeOfficialEPUBWithOneFormatLabel() async throws {
        let routes = [
            57001: "https://gutenberg.pglaf.org/cache/epub/57001/pg57001-images-3.epub",
            11: "https://gutenberg.pglaf.org/cache/epub/11/pg11-images-3.epub",
            1342: "https://gutenberg.pglaf.org/cache/epub/1342/pg1342.epub",
            76: "https://gutenberg.pglaf.org/cache/epub/76/pg76.epub",
        ]
        for (number, mirror) in routes {
            let original = "https://www.gutenberg.org/ebooks/\(number).epub3.images"
            let page = try PublicDomainCatalog.page(from: PublicBooksFixture.reply("results", [
                PublicBooksFixture.gutenberg(number, title: "Edition", epub: original,
                                             pdf: "https://www.gutenberg.org/cache/epub/\(number)/edition.pdf"),
            ]))
            let edition = try XCTUnwrap(page.editions.first)
            XCTAssertEqual(edition.files.map(\.format), [.epub, .pdf])
            XCTAssertEqual(edition.detail.components(separatedBy: "EPUB").count, 2)
            XCTAssertEqual(edition.source.absoluteString, "https://www.gutenberg.org/ebooks/\(number)")
            XCTAssertEqual(edition.id.provider, .gutenberg)

            for mirrorAvailable in [true, false] {
                var requested: [String] = []
                let catalog = PublicDomainCatalog(downloadFile: { request, provider in
                    XCTAssertEqual(provider, .gutenberg)
                    let url = try XCTUnwrap(request.url)
                    requested.append(url.absoluteString)
                    if url.absoluteString == mirror && !mirrorAvailable {
                        throw URLError(.cannotConnectToHost)
                    }
                    let response = try XCTUnwrap(HTTPURLResponse(
                        url: url, statusCode: 200, httpVersion: nil, headerFields: nil))
                    return (try EpubFixture.create(), response)
                })
                let file = try await catalog.download(edition)
                defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
                XCTAssertEqual(file.pathExtension, "epub")
                XCTAssertEqual(requested, mirrorAvailable ? [mirror] : [mirror, original])
            }
        }
    }

    func testMirrorResponseRejectsUnreviewedDestinationsBeforeTryingOfficialFiles() async throws {
        let edition = testEdition(number: 11)
        let mirror = "https://gutenberg.pglaf.org/cache/epub/11/pg11-images-3.epub"
        let rejectedURLs = [
            "https://gutenberg.pglaf.org/cache/epub/11/unreviewed.epub",
            "https://gutenberg.pglaf.org/cache/epub/76/pg76.epub",
            "https://gutenberg.pglaf.org.example/cache/epub/11/pg11-images-3.epub",
            "http://gutenberg.pglaf.org/cache/epub/11/pg11-images-3.epub",
            "https://gutenberg.pglaf.org:444/cache/epub/11/pg11-images-3.epub",
            edition.files[0].url.absoluteString,
        ]
        for rejectedURL in rejectedURLs {
            var requested: [String] = []
            let catalog = PublicDomainCatalog(downloadFile: { request, _ in
                let url = try XCTUnwrap(request.url)
                requested.append(url.absoluteString)
                if url.absoluteString == mirror {
                    let response = try XCTUnwrap(HTTPURLResponse(
                        url: XCTUnwrap(URL(string: rejectedURL)), statusCode: 200, httpVersion: nil, headerFields: nil))
                    return (try EpubFixture.create(), response)
                }
                if url == edition.files[0].url {
                    throw URLError(.cannotConnectToHost)
                }
                let response = try XCTUnwrap(HTTPURLResponse(
                    url: url, statusCode: 200, httpVersion: nil, headerFields: nil))
                return (try PdfFixture.createSinglePage(title: edition.title, author: "Test"), response)
            })
            let file = try await catalog.download(edition)
            defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
            XCTAssertEqual(file.pathExtension, "pdf", rejectedURL)
            XCTAssertEqual(requested, [mirror] + edition.files.map { $0.url.absoluteString }, rejectedURL)
        }
    }

    func testMirrorCancellationDoesNotTryOfficialFiles() async {
        var requested: [String] = []
        let catalog = PublicDomainCatalog(downloadFile: { request, _ in
            requested.append(try XCTUnwrap(request.url).absoluteString)
            throw URLError(.cancelled)
        })

        do {
            _ = try await catalog.download(testEdition(number: 76))
            XCTFail("A cancelled mirror download must throw")
        } catch {
            XCTAssertTrue(error is CancellationError)
            XCTAssertEqual(requested, ["https://gutenberg.pglaf.org/cache/epub/76/pg76.epub"])
        }
    }

    func testInvalidEPUBFallsBackToPDF() async throws {
        let edition = testEdition()
        var requested: [URL] = []
        let catalog = PublicDomainCatalog(downloadFile: { request, _ in
            let url = try XCTUnwrap(request.url)
            requested.append(url)
            let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            if url == edition.files[0].url {
                try Data("<html>Maintenance</html>".utf8).write(to: file)
            } else {
                let fixture = try PdfFixture.createSinglePage(title: edition.title, author: "Machado de Assis")
                try FileManager.default.moveItem(at: fixture, to: file)
            }
            return (file, try XCTUnwrap(HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)))
        })

        let file = try await catalog.download(edition)
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        XCTAssertEqual(file.pathExtension, "pdf")
        XCTAssertEqual(requested, edition.files.map { $0.url })
    }

    func testCancelledDownloadStopsBeforePDFAndCanBeRetried() async throws {
        let edition = testEdition()
        var requested: [URL] = []
        let started = expectation(description: "download requested")
        let catalog = PublicDomainCatalog(downloadFile: { request, _ in
            let url = try XCTUnwrap(request.url)
            requested.append(url)
            if requested.count == 1 {
                started.fulfill()
                try await Task.sleep(nanoseconds: 3_000_000_000)
            }
            throw URLError(.cannotConnectToHost)
        })

        let pending = Task { try await catalog.download(edition) }
        await fulfillment(of: [started], timeout: 3)
        pending.cancel()
        do {
            _ = try await pending.value
            XCTFail("A cancelled download must throw")
        } catch is CancellationError {
            XCTAssertEqual(requested, [edition.files[0].url])
        }
        do {
            _ = try await catalog.download(edition)
            XCTFail("A server failure must throw")
        } catch {
            XCTAssertEqual(requested, [edition.files[0].url] + edition.files.map { $0.url })
        }
    }

    func testDownloadCancellationErrorDoesNotAttemptPDF() async {
        let edition = testEdition()
        var requested: [URL] = []
        let catalog = PublicDomainCatalog(downloadFile: { request, _ in
            requested.append(try XCTUnwrap(request.url))
            throw CancellationError()
        })

        do {
            _ = try await catalog.download(edition)
            XCTFail("A cancelled download must throw")
        } catch {
            XCTAssertTrue(error is CancellationError)
            XCTAssertEqual(requested, [edition.files[0].url])
        }
    }

    private func testEdition(number: Int = 55752) -> PublicDomainCatalog.Edition {
        PublicDomainCatalog.Edition(id: .init(provider: .gutenberg, number: number),
                                    title: "Dom Casmurro", authors: ["Machado de Assis"],
                                    languages: ["pt"], files: [
            (.epub, URL(string: "https://www.gutenberg.org/ebooks/\(number).epub3.images")!),
            (.pdf, URL(string: "https://www.gutenberg.org/cache/epub/\(number)/edition.pdf")!),
        ], source: URL(string: "https://www.gutenberg.org/ebooks/\(number)")!)
    }
}
