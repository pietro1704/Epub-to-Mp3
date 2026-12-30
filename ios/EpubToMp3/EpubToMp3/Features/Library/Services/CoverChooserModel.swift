import Foundation

/// The "Change cover" sheet of iPhone, iPad and Mac. Rust plans, searches, ranks and
/// validates; nothing changes until `apply` or `restoreOriginal`.
@MainActor
final class CoverChooserModel {
    private(set) var query = ""
    private(set) var candidates: [CoverCandidate] = []
    private(set) var recommendedID: String?
    private(set) var selectedID: String?
    /// Small previews by candidate id.
    private(set) var thumbnails: [String: Data] = [:]
    private(set) var isSearching = false
    private(set) var isApplying = false
    private(set) var hasImageError = false
    var onChange: (() -> Void)?
    var onFinish: (() -> Void)?

    private let bookID: String
    private let library: LibraryStore
    private let work: CoverWork
    private let bookFile: URL?
    private let scopedFile: Bool
    private var found: [CoverCandidate] = []
    private var fileImage: Data?
    private var picked: String?
    /// Rust's list from `plan`; empty until it answers.
    private var sources: [String] = []
    private var pendingSources = 0
    private var isOffline = false
    private var sourceFailed = false
    /// Answers for an earlier search or a closed sheet are dropped.
    private var generation = 0
    /// Rankings answer in any order; only the latest one is shown.
    private var rankings = 0

    init(bookID: String, library: LibraryStore, work: @escaping CoverWork = CoverSearchWork.live) {
        self.bookID = bookID
        self.library = library
        self.work = work
        bookFile = library.books.first { $0.id == bookID }
            .flatMap { try? LibraryBookmarkAccess.resolve($0, importDirectory: nil).url }
        scopedFile = bookFile?.startAccessingSecurityScopedResource() ?? false
    }

    deinit {
        if scopedFile { bookFile?.stopAccessingSecurityScopedResource() }
    }

    var canRestore: Bool { library.books.first { $0.id == bookID }?.chosenCover != nil }
    var canApply: Bool { selectedID != nil && !isApplying }

    /// The line under the search field, or nil when the results speak for themselves.
    var messageKey: String? {
        if hasImageError { return "cover.failed" }
        if isSearching { return "cover.searching" }
        if isOffline { return "cover.offline" }
        guard candidates.isEmpty else { return nil }
        return sourceFailed ? "cover.unavailable" : "cover.empty"
    }

    func start() { planAndSearch(nil) }

    /// Searches `text`, or the planned query, in the sources Rust lists.
    private func planAndSearch(_ text: String?) {
        guard let book = library.books.first(where: { $0.id == bookID }) else { return }
        isSearching = true
        let request: [String: Any] = ["action": "plan", "title": book.title, "author": book.author ?? "",
                                      "fileName": book.displayFilename]
        send(.search, request) { [weak self] (plan: Plan?) in
            guard let self else { return }
            guard let plan, !plan.sources.isEmpty else {
                self.query = text ?? book.resolvedTitle
                self.isSearching = false
                self.sourceFailed = true
                self.onChange?()
                return
            }
            self.sources = plan.sources
            self.search(text ?? plan.query)
        }
    }

    func search(_ text: String) {
        generation += 1
        guard !sources.isEmpty else { return planAndSearch(text) }
        query = text
        found = []
        isOffline = false
        sourceFailed = false
        hasImageError = false
        isApplying = false
        picked = picked == CoverCandidate.fileID ? picked : nil
        pendingSources = sources.count
        isSearching = true
        rank()
        for source in sources {
            var request: [String: Any] = ["action": "search", "source": source, "query": text]
            if let bookFile { request["bookPath"] = bookFile.path }
            send(.search, request) { [weak self] (answer: Answer?) in
                guard let self else { return }
                self.pendingSources -= 1
                self.isSearching = self.pendingSources > 0
                self.isOffline = self.isOffline || answer?.error == "offline"
                self.sourceFailed = self.sourceFailed || ["limited", "failed"].contains(answer?.error)
                self.found += answer?.candidates ?? []
                self.rank()
                self.loadThumbnails(answer?.candidates ?? [])
            }
        }
    }

    func select(_ id: String) {
        guard candidates.contains(where: { $0.id == id }) else { return }
        picked = id
        selectedID = id
        hasImageError = false
        onChange?()
    }

    /// Offers a picture from the user's files as the selected cover.
    func chooseImage(at url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        let accept: @MainActor (Data?) -> Void = { [weak self] data in
            if scoped { url.stopAccessingSecurityScopedResource() }
            guard let self else { return }
            self.hasImageError = data == nil
            if let data {
                self.fileImage = data
                self.thumbnails[CoverCandidate.fileID] = data
                self.picked = CoverCandidate.fileID
            }
            self.rank()
        }
        send(.search, ["action": "image", "path": url.path, "maxEdge": 600]) { (image: Image?) in
            accept(image?.data ?? CoverSearchWork.jpegFromHEIC(at: url))
        }
    }

    func apply() {
        guard canApply, let candidate = candidates.first(where: { $0.id == selectedID }) else { return }
        if candidate.id == CoverCandidate.fileID, let fileImage { return finish(fileImage) }
        isApplying = true
        hasImageError = false
        onChange?()
        var request: [String: Any] = ["action": "image", "url": candidate.image, "maxEdge": 600]
        if let bookFile { request["bookPath"] = bookFile.path }
        send(.search, request) { [weak self] (image: Image?) in
            guard let self else { return }
            self.isApplying = false
            guard let data = image?.data else {
                self.hasImageError = true
                self.onChange?()
                return
            }
            self.finish(data)
        }
    }

    func restoreOriginal() { finish(nil) }

    /// Closing the sheet: late answers must change nothing.
    func cancel() {
        generation += 1
        onChange = nil
        onFinish = nil
    }

    private func finish(_ cover: Data?) {
        library.setChosenCover(cover, of: bookID)
        onFinish?()
    }

    private func rank() {
        let ownImage = fileImage == nil ? [] : [CoverCandidate.file]
        let all = found.map { ["id": $0.id, "source": $0.source, "title": $0.title, "author": $0.author,
                               "thumbnail": $0.thumbnail, "image": $0.image] }
        rankings += 1
        let ranked = rankings
        var request: [String: Any] = ["action": "rank", "query": query, "candidates": all]
        if let picked { request["picked"] = picked }
        send(.search, request) { [weak self] (ranking: Ranking?) in
            guard let self, let ranking, self.rankings == ranked else { return }
            self.candidates = ownImage + ranking.candidates
            self.recommendedID = ranking.recommended
            self.selectedID = self.picked.flatMap { id in self.candidates.first { $0.id == id }?.id }
                ?? ranking.selected
            self.onChange?()
        }
    }

    private func loadThumbnails(_ loaded: [CoverCandidate]) {
        for candidate in loaded where thumbnails[candidate.id] == nil {
            var request: [String: Any] = ["action": "image", "url": candidate.thumbnail, "maxEdge": 300]
            if let bookFile { request["bookPath"] = bookFile.path }
            send(.thumbnail, request) { [weak self] (image: Image?) in
                guard let self, let data = image?.data else { return }
                self.thumbnails[candidate.id] = data
                self.onChange?()
            }
        }
    }

    private func send<Reply: Decodable>(_ lane: CoverLane, _ request: [String: Any],
                                        completion: @escaping @MainActor (Reply?) -> Void) {
        guard let body = try? JSONSerialization.data(withJSONObject: request) else { return completion(nil) }
        let sent = generation
        work(lane, body) { [weak self] data in
            guard self?.generation == sent else { return }
            completion(data.flatMap { try? JSONDecoder().decode(Reply.self, from: $0) })
        }
    }

    private struct Plan: Decodable {
        let query: String
        let sources: [String]
    }
    private struct Answer: Decodable {
        let candidates: [CoverCandidate]
        let error: String?
    }
    private struct Ranking: Decodable {
        let candidates: [CoverCandidate]
        let recommended: String?
        let selected: String?
    }
    private struct Image: Decodable {
        let imageBase64: String?
        var data: Data? { imageBase64.flatMap { Data(base64Encoded: $0) } }
    }
}
