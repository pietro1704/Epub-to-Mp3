import Foundation

/// The queue and history of the conversions started from the Conversion tab.
/// Every rule (one conversion at a time, what runs next, what the history keeps,
/// what a restart means) lives in Rust `converter-core`; this type persists the
/// state it returns and renders it.
@MainActor
final class ConversionQueueStore {
    enum State: String, Decodable { case queued, paused, running, completed, failed, cancelled }

    struct Entry: Decodable, Equatable {
        let id: String
        let title: String
        let source: String
        let payload: [String: String]?
        let state: State
        let progress: Double
        let attempt: Int?
        let jobId: String?
        let resumeJobID: String?
        let error: String?

        private enum CodingKeys: String, CodingKey {
            case id, title, source, payload, state, progress, attempt, error
            case jobId = "job_id"
            case resumeJobID = "resume_job_id"
        }
    }

    struct Summary: Decodable, Equatable {
        let current: String?
        let next: String?
        let queued: Int
        let finished: Int
        let order: [String]
    }

    private struct Response: Decodable {
        let entries: [Entry]
        let summary: Summary
    }

    typealias Reducer = (Data) throws -> Data

    private let defaults: UserDefaults
    private let key: String
    private let reduce: Reducer
    /// The entries exactly as Rust returned them, handed back on the next call.
    private var rawEntries: [Any] = []
    private(set) var entries: [Entry] = []
    private(set) var summary = Summary(current: nil, next: nil, queued: 0, finished: 0, order: [])

    init(
        defaults: UserDefaults = .standard,
        key: String = "conversionQueue.v1",
        reduce: @escaping Reducer = { try ConverterFFIAdapter.shared.conversionQueueJSON(request: $0) }
    ) {
        self.defaults = defaults
        self.key = key
        self.reduce = reduce
        if let data = defaults.data(forKey: key),
           let stored = try? JSONSerialization.jsonObject(with: data) as? [Any] {
            rawEntries = stored
        }
        apply([], persist: false)
    }

    /// Entries in display order: the running one, the waiting ones, then the history.
    var rows: [Entry] { summary.order.compactMap(entry(_:)) }

    func entry(_ id: String) -> Entry? { entries.first { $0.id == id } }

    func add(id: String = UUID().uuidString, title: String, source: String, payload: [String: String] = [:]) {
        apply([["type": "add", "entry": ["id": id, "title": title, "source": source, "payload": payload]]])
    }

    func start(_ id: String) { apply([["type": "start", "id": id]]) }
    func progress(_ id: String, ratio: Double, attempt: Int = 0) {
        apply([["type": "progress", "id": id, "ratio": ratio, "attempt": attempt]], persist: false)
    }
    func complete(_ id: String, jobID: String, attempt: Int = 0) {
        apply([["type": "complete", "id": id, "job_id": jobID, "attempt": attempt]])
    }
    func fail(_ id: String, error: String, attempt: Int = 0) {
        apply([["type": "fail", "id": id, "error": error, "attempt": attempt]])
    }
    func cancel(_ id: String, attempt: Int = 0) {
        apply([["type": "cancel", "id": id, "attempt": attempt]])
    }
    /// How the manual session ended, told to the queue. A completion without a job ID is a failure.
    func finish(_ id: String, attempt: Int, phase: ManualConversionSession.Phase, jobID: String?, error: String) {
        switch phase {
        case .completed:
            if let jobID { complete(id, jobID: jobID, attempt: attempt) }
            else { fail(id, error: error, attempt: attempt) }
        case .cancelled: cancel(id, attempt: attempt)
        default: fail(id, error: error, attempt: attempt)
        }
    }
    func move(_ id: String, to position: Int) { apply([["type": "move", "id": id, "to": position]]) }
    func pause(_ id: String, jobID: String? = nil) {
        var event = ["type": "pause", "id": id]
        event["job_id"] = jobID
        apply([event])
    }
    func resume(_ id: String) { apply([["type": "resume", "id": id]]) }
    func remove(_ id: String) { apply([["type": "remove", "id": id]]) }
    func clearFinished() { apply([["type": "clear_finished"]]) }
    /// Call once at launch: a conversion that was running did not finish.
    func recover() { apply([["type": "recover"]]) }

    private func apply(_ events: [[String: Any]], persist: Bool = true) {
        let request: [String: Any] = ["state": ["entries": rawEntries], "events": events]
        guard let body = try? JSONSerialization.data(withJSONObject: request),
              let output = try? reduce(body),
              let response = try? JSONDecoder().decode(Response.self, from: output),
              let object = try? JSONSerialization.jsonObject(with: output) as? [String: Any],
              let raw = object["entries"] as? [Any] else { return }
        rawEntries = raw
        entries = response.entries
        summary = response.summary
        if persist, let data = try? JSONSerialization.data(withJSONObject: raw) {
            defaults.set(data, forKey: key)
        }
    }
}
