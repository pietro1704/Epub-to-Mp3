import Foundation

/// Which speed a book plays at and how its own speed is recorded: converter-core decides
/// (`converter_playback_speed_{read,write}_json_v1`), Swift only stores the record.
/// When the converter library cannot answer, the general speed applies and nothing is recorded.
struct PlaybackSpeedPolicy {
    typealias Call = (Data) throws -> Data

    static let embeddedRead: Call = {
        let adapter = ConverterFFIAdapter.shared
        return { try adapter.playbackSpeedReadJSON(request: $0) }
    }()
    static let embeddedWrite: Call = {
        let adapter = ConverterFFIAdapter.shared
        return { try adapter.playbackSpeedWriteJSON(request: $0) }
    }()

    let read: Call
    let write: Call

    init(read: @escaping Call = PlaybackSpeedPolicy.embeddedRead, write: @escaping Call = PlaybackSpeedPolicy.embeddedWrite) {
        self.read = read
        self.write = write
    }

    /// The book's own speed if it has one, else `general`.
    func speed(bookSpeed: Float?, general: PlaybackRate) -> PlaybackRate {
        struct Request: Encodable { let position: [String: Double]?; let defaultSpeed: Double }
        struct Response: Decodable { let speed: Double }
        do {
            let request = Request(position: bookSpeed.map { ["playbackSpeed": Double($0)] },
                                  defaultSpeed: Double(general.rawValue))
            let answer = try JSONDecoder().decode(Response.self, from: read(JSONEncoder().encode(request)))
            return PlaybackRate(rawValue: Float(answer.speed)) ?? general
        } catch {
            NSLog("Playback speed rule unavailable: %@", error.localizedDescription)
            return general
        }
    }

    /// The value to store as the book's own speed, or nil when converter-core refuses it.
    func recorded(_ rate: PlaybackRate) -> Float? {
        struct Request: Encodable { let speed: Double }
        struct Response: Decodable { let position: [String: Double] }
        do {
            let answer = try JSONDecoder().decode(Response.self, from: write(JSONEncoder().encode(Request(speed: Double(rate.rawValue)))))
            return answer.position["playbackSpeed"].map { Float($0) }
        } catch {
            NSLog("Playback speed rule unavailable: %@", error.localizedDescription)
            return nil
        }
    }
}
