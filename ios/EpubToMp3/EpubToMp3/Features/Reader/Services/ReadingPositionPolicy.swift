import Foundation

/// converter-core's rule for writing the saved reading position (card READING-POSITION-LOST-ON-RETURN), through
/// `converter_reading_position_decide_save_json_v1`. A reader that has not applied the saved position yet only
/// holds defaults (chapter 0, offset 0); writing them back replaces where the user stopped.
/// Swift keeps no copy of the rule: when the converter library cannot answer, nothing is written, as on Flutter.
struct ReadingPositionPolicy {
    typealias Call = (Data) throws -> Data

    /// The embedded converter-ffi, loaded once.
    static let embeddedCall: Call = {
        let adapter = ConverterFFIAdapter.shared
        return { try adapter.readingPositionDecideSaveJSON(request: $0) }
    }()

    let call: Call

    init(call: @escaping Call = ReadingPositionPolicy.embeddedCall) { self.call = call }

    /// Whether the position of `chapterIndex` may replace the saved one.
    func shouldWrite(restoreResolved: Bool, chapterIndex: Int, chapterCount: Int?) -> Bool {
        struct Candidate: Encodable { let chapterIndex: Int }
        struct Request: Encodable {
            let restoreResolved: Bool
            let candidate: Candidate
            let chapterCount: Int?
        }
        struct Response: Decodable { let write: Bool }
        do {
            let request = Request(restoreResolved: restoreResolved, candidate: Candidate(chapterIndex: chapterIndex),
                                  chapterCount: chapterCount)
            return try JSONDecoder().decode(Response.self, from: call(JSONEncoder().encode(request))).write
        } catch {
            NSLog("Reading position rule unavailable: %@", error.localizedDescription)
            return false
        }
    }
}
