import Foundation

struct TtsSessionSelection: Codable, Sendable, Equatable {
    var version: UInt32 = 2
    var provider: String
    var runtime: String
    var modelID: String?
    var modelRevision: String?
    var voice: String?
    var options: [String: String] = [:]
    enum CodingKeys: String, CodingKey {
        case version, provider, runtime, voice, options
        case modelID = "model_id", modelRevision = "model_revision"
    }
}

struct TtsPreferences: Codable, Sendable, Equatable {
    var primary: TtsSelection
    var secondary: TtsSelection?
    var allowOnlineFallback: Bool
    /// Absent in legacy job snapshots, which must retain their original policy.
    var policyVersion: UInt32? = nil
    /// How Rust narrates footnotes; nil is the Rust default (`inline`) and is not sent.
    var footnoteNarration: FootnoteNarration? = nil
    /// How much silence Rust trims from new audio; nil is the Rust default (`off`) and is not sent.
    var silenceTrim: SilenceTrim? = nil
    /// Spoken quotation marks and parentheses; nil is the Rust default (both on) and is not sent.
    var punctuationNarration: PunctuationNarration? = nil
    /// The voice of each other language of the book, from Rust's narration plan; nil is not sent.
    var languageVoices: [String: TtsSelection]? = nil
    enum CodingKeys: String, CodingKey {
        case primary, secondary
        case allowOnlineFallback = "allow_online_fallback"
        case policyVersion = "policy_version"
        case footnoteNarration = "footnote_narration"
        case silenceTrim = "silence_trim"
        case punctuationNarration = "punctuation_narration"
        case languageVoices = "language_voices"
    }
}

/// Rust `FootnoteNarration`: `inline` reads each note at its reference, `skip` leaves the notes out.
enum FootnoteNarration: String, Codable, Sendable, Equatable {
    case inline, skip
}

/// Rust `PunctuationNarration`: which punctuation groups Rust speaks in the book language.
struct PunctuationNarration: Codable, Sendable, Equatable {
    var quotes = true
    var parentheses = true
    var dashes = false
    var colons = false

    /// What `TtsPreferences` carries: the Rust default is left out.
    var sentValue: Self? { self == Self() ? nil : self }
}

extension PunctuationNarration {
    private enum Keys: String, CodingKey { case quotes, parentheses, dashes, colons }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: Keys.self)
        self.init(quotes: try values.decodeIfPresent(Bool.self, forKey: .quotes) ?? true,
                  parentheses: try values.decodeIfPresent(Bool.self, forKey: .parentheses) ?? true,
                  dashes: try values.decodeIfPresent(Bool.self, forKey: .dashes) ?? false,
                  colons: try values.decodeIfPresent(Bool.self, forKey: .colons) ?? false)
    }

    /// Dashes and colons are sent only when on, as Rust serializes them.
    func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: Keys.self)
        try values.encode(quotes, forKey: .quotes)
        try values.encode(parentheses, forKey: .parentheses)
        if dashes { try values.encode(true, forKey: .dashes) }
        if colons { try values.encode(true, forKey: .colons) }
    }
}

/// Rust `SilenceTrim`, in the order the levels are offered. Rust does the trimming.
enum SilenceTrim: String, Codable, Sendable, Equatable, CaseIterable {
    case off, light, medium, strong

    /// What `TtsPreferences` carries: `off` is the Rust default and is left out.
    var sentValue: Self? { self == .off ? nil : self }
}
