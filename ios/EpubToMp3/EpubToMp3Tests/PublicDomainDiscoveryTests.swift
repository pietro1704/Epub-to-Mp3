import XCTest
@testable import EpubToMp3

final class PublicDomainDiscoveryTests: XCTestCase {
    @MainActor
    func testGutenbergServiceUnavailableKeepsEditionAndRetryImportsReadableEPUB() async throws {
        let downloadURL = try XCTUnwrap(URL(string: "https://www.gutenberg.org/ebooks/57001.epub3.images"))
        let mirrorURL = try XCTUnwrap(URL(string: "https://gutenberg.pglaf.org/cache/epub/57001/pg57001-images-3.epub"))
        let found = PublicBooksFixture.reply("results", [
            PublicBooksFixture.gutenberg(57001, title: "Papeis Avulsos", epub: downloadURL.absoluteString),
        ])

        let files = FileManager.default
        let root = files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let suite = "library.discovery.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer {
            try? files.removeItem(at: root)
            defaults.removePersistentDomain(forName: suite)
        }
        try files.createDirectory(at: root, withIntermediateDirectories: true)
        let mirrorHTML = root.appendingPathComponent("mirror-unavailable")
        let originalHTML = root.appendingPathComponent("original-unavailable")
        let epub = root.appendingPathComponent("downloaded-epub")
        let fixture = try EpubFixture.create()
        defer { try? files.removeItem(at: fixture) }
        let expectedBytes = try Data(contentsOf: fixture)
        try expectedBytes.write(to: epub)
        let serviceUnavailable = Data("<html><title>503 Service Unavailable</title></html>".utf8)
        try serviceUnavailable.write(to: mirrorHTML)
        try serviceUnavailable.write(to: originalHTML)

        var downloadRequests: [URL] = []
        let catalog = PublicDomainCatalog(searchReply: { _ in found }, downloadFile: { request, provider in
            XCTAssertEqual(provider, .gutenberg)
            let url = try XCTUnwrap(request.url)
            downloadRequests.append(url)
            let failed = downloadRequests.count <= 2
            let response = try XCTUnwrap(HTTPURLResponse(
                url: url, statusCode: failed ? 503 : 200, httpVersion: nil,
                headerFields: ["Content-Type": failed ? "text/html" : "application/epub+zip"]
            ))
            guard failed else { return (epub, response) }
            return (url == mirrorURL ? mirrorHTML : originalHTML, response)
        })
        let store = LibraryStore(defaults: defaults, importDirectory: root.appendingPathComponent("Library"))
        var importedFiles: [URL] = []
        let discovery = PublicDomainDiscovery(catalog: catalog) { file in
            importedFiles.append(file)
            return try await store.importBookAsync(from: file)
        }

        await waitForIdle(discovery, after: "Gutenberg search") {
            discovery.search("Papeis Avulsos", language: .portuguese)
        }
        let edition = try XCTUnwrap(discovery.editions.first)
        XCTAssertEqual(edition.id, .init(provider: .gutenberg, number: 57001))
        XCTAssertEqual(edition.title, "Papeis Avulsos")

        await waitForIdle(discovery, after: "Gutenberg 503") {
            discovery.download(edition)
        }
        XCTAssertEqual(downloadRequests, [mirrorURL, downloadURL])
        XCTAssertEqual(discovery.editions.map(\.id), [edition.id])
        XCTAssertEqual(discovery.message, L10n.string("discovery.downloadFailed"))
        XCTAssertNil(discovery.importedBook)
        XCTAssertTrue(importedFiles.isEmpty)
        XCTAssertTrue(store.books.isEmpty)
        XCTAssertFalse(files.fileExists(atPath: mirrorHTML.path))
        XCTAssertFalse(files.fileExists(atPath: originalHTML.path))

        let retryEdition = try XCTUnwrap(discovery.editions.first)
        await waitForIdle(discovery, after: "successful retry and library import") {
            discovery.download(retryEdition)
        }
        XCTAssertEqual(downloadRequests, [mirrorURL, downloadURL, mirrorURL])
        XCTAssertEqual(discovery.message, L10n.string("discovery.imported"))
        XCTAssertEqual(importedFiles.count, 1)
        let staged = try XCTUnwrap(importedFiles.first)
        XCTAssertFalse(files.fileExists(atPath: staged.path))

        let book = try XCTUnwrap(discovery.importedBook)
        XCTAssertEqual(book.fileType, .epub)
        XCTAssertEqual(book.title, EpubFixture.title)
        XCTAssertEqual(store.books.map(\.id), [book.id])
        let opened = try await store.openBookFileAsync(id: book.id)
        XCTAssertEqual(try Data(contentsOf: opened), expectedBytes)
    }

    @MainActor
    func testUnavailableCatalogKeepsBothBrazilianEditionsWithDistinctSources() async {
        let catalog = PublicDomainCatalog(searchReply: PublicBooksFixture.unavailable(
            [PublicBooksFixture.brasiliana, PublicBooksFixture.camara]), downloadFile: { _, _ in
            XCTFail("Search must not download a book")
            throw URLError(.unsupportedURL)
        })
        let discovery = PublicDomainDiscovery(catalog: catalog) { _ in
            XCTFail("Search must not import a book")
            throw URLError(.unsupportedURL)
        }

        await waitForIdle(discovery, after: "search with the catalog unavailable") {
            discovery.search("Casmurro", language: .portuguese)
        }
        XCTAssertEqual(discovery.message, L10n.string("discovery.gutenbergUnavailable"))
        XCTAssertEqual(discovery.editions.map(\.id), [
            .init(provider: .brasiliana, number: 4828), .init(provider: .camara, number: 28739),
        ])
        XCTAssertEqual(discovery.editions.map(\.title), ["Dom Casmurro", "Dom Casmurro"])
        XCTAssertEqual(discovery.editions.map { $0.source.absoluteString }, [
            "https://digital.bbm.usp.br/handle/bbm/4828",
            "https://livraria.camara.leg.br/produto/dom-casmurro/",
        ])
        XCTAssertEqual(discovery.editions.map(\.attribution), [
            "\(L10n.string("discovery.provider.brasiliana")) · \(L10n.string("discovery.rights.brasiliana"))",
            "\(L10n.string("discovery.provider.camara")) · \(L10n.string("discovery.rights.camara"))",
        ])
        XCTAssertFalse(discovery.hasMore)
    }

    /// PUBLIC-DOMAIN-SEARCH-BROKEN-20261230: whatever the answer, the search ends and says so.
    @MainActor
    func testEverySearchOutcomeLeavesSearchingWithItsOwnMessage() async {
        let outcomes: [(reply: Data, message: String, editions: Int)] = [
            (PublicBooksFixture.reply("results", [PublicBooksFixture.brasiliana]), "", 1),
            (PublicBooksFixture.reply("noResults", []), L10n.string("discovery.noResults"), 0),
            (PublicBooksFixture.reply("catalogUnavailable", [PublicBooksFixture.camara]),
             L10n.string("discovery.gutenbergUnavailable"), 1),
            (PublicBooksFixture.reply("failed", []), L10n.string("discovery.searchFailed"), 0),
            (Data("<html>Unavailable</html>".utf8), L10n.string("discovery.searchFailed"), 0),
        ]
        for outcome in outcomes {
            let discovery = PublicDomainDiscovery(catalog: PublicDomainCatalog(searchReply: { _ in outcome.reply })) { _ in
                throw URLError(.unsupportedURL)
            }
            var shownWhileSearching: [String] = []
            await waitForIdle(discovery, after: "search") {
                discovery.search("Casmurro", language: .all)
                shownWhileSearching.append(discovery.message)
            }
            XCTAssertEqual(shownWhileSearching, [L10n.string("discovery.searching")])
            XCTAssertEqual(discovery.activity, .idle)
            XCTAssertEqual(discovery.message, outcome.message)
            XCTAssertEqual(discovery.editions.count, outcome.editions)
        }
    }

    @MainActor
    private func waitForIdle(_ discovery: PublicDomainDiscovery, after operation: String, start: () -> Void) async {
        let settled = expectation(description: "Discovery returns to idle after \(operation)")
        discovery.onChange = { [weak discovery] in
            guard let discovery, discovery.activity == .idle else { return }
            discovery.onChange = nil
            settled.fulfill()
        }
        defer { discovery.onChange = nil }
        start()
        await fulfillment(of: [settled], timeout: 5)
    }
}

/// Rust's search over the recorded catalog, then the download and import of what it lists.
final class PublicDomainRecordedCatalogTests: XCTestCase {
    @MainActor
    func testRecordedSearchInEachLanguageDownloadsAndImportsItsFirstBook() async throws {
        let cases = [("pt", "Machado de Assis"), ("en", "Mark Twain"), ("es", "Cervantes"),
                     ("fr", "Victor Hugo"), ("de", "Goethe")]
        let manager = FileManager.default
        let epub = try EpubFixture.create()
        defer { try? manager.removeItem(at: epub) }
        let search = try PublicBooksFixture.search()

        for (language, query) in cases {
            var requested: [URL] = []
            let catalog = PublicDomainCatalog(searchReply: search, downloadFile: { request, _ in
                let url = try XCTUnwrap(request.url)
                requested.append(url)
                let file = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
                try manager.copyItem(at: epub, to: file)
                return (file, try XCTUnwrap(HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)))
            })
            let page = try await catalog.search(query: query, language: language == "pt" ? .portuguese : .all, page: 1)
            let listed = page.editions.filter { $0.id.provider == .gutenberg }
            XCTAssertFalse(page.gutenbergUnavailable, language)
            XCTAssertTrue(listed.allSatisfy { $0.languages.contains(language) }, language)
            let edition = try XCTUnwrap(listed.first, language)

            let file = try await catalog.download(edition)
            defer { try? manager.removeItem(at: file.deletingLastPathComponent()) }
            // The verified mirror of a reviewed edition comes before the catalog's own file.
            XCTAssertEqual(requested.count, 1, language)
            XCTAssertEqual(requested.first?.scheme, "https", language)

            let root = manager.temporaryDirectory.appendingPathComponent("recorded-library-\(UUID())")
            let suite = "library.discovery.\(UUID())"
            let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
            defer {
                try? manager.removeItem(at: root)
                defaults.removePersistentDomain(forName: suite)
            }
            let store = LibraryStore(defaults: defaults, importDirectory: root)
            let book = try await store.importBookAsync(from: file)
            XCTAssertEqual(store.books.map(\.id), [book.id], language)
        }
    }

    /// Opt-in: run with `TEST_RUNNER_PUBLIC_DOMAIN_LIVE_TESTS=1`.
    func testLiveSearchAndDownloadOfBrazilianAmericanAndFrenchBooks() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["PUBLIC_DOMAIN_LIVE_TESTS"] == "1",
                          "Set PUBLIC_DOMAIN_LIVE_TESTS=1 to reach the real catalog")
        let catalog = PublicDomainCatalog()
        let cases: [(String, PublicDomainCatalog.Language, String)] = [
            ("Machado de Assis", .portuguese, "pt"), ("Mark Twain", .english, "en"), ("Victor Hugo", .all, "fr"),
        ]
        for (query, filter, language) in cases {
            let page = try await catalog.search(query: query, language: filter, page: 1)
            XCTAssertFalse(page.gutenbergUnavailable, language)
            let edition = try XCTUnwrap(page.editions.first {
                $0.id.provider == .gutenberg && $0.languages.contains(language)
            }, language)
            let file = try await catalog.download(edition)
            defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
            XCTAssertEqual(file.pathExtension, "epub", language)
        }
    }
}
