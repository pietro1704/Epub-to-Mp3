import Foundation

/// A voice converter-core wants downloaded on first launch.
struct FirstLaunchVoice: Decodable, Sendable, Equatable {
    let language: String
    let modelID: String
    let downloadBytes: UInt64
    /// Credit line the licence requires wherever the voice is offered.
    let attribution: String?

    enum CodingKeys: String, CodingKey {
        case language, attribution
        case modelID = "model_id"
        case downloadBytes = "download_bytes"
    }
}

/// Downloads, once, the ideal voice of each device language (PIPER-AUTO-INSTALL-DEVICE-LANGUAGE). converter-core
/// picks the voices; the existing installer downloads them, so the Models screen shows their progress.
enum FirstLaunchVoices {
    /// Voices already installed by this: one the listener removes afterwards stays removed.
    private static let installedKey = "firstLaunchVoices.installed.v1"
    private static let creditsKey = "firstLaunchVoices.credits.v1"

    static func run(installed: [String], defaults: UserDefaults,
                    plan: ([String]) throws -> [FirstLaunchVoice],
                    install: (FirstLaunchVoice) async throws -> Void) async {
        var done = defaults.stringArray(forKey: installedKey) ?? []
        guard let voices = try? plan(installed + done) else { return }
        var credits = credits(in: defaults)
        for credit in voices.compactMap(\.attribution) where !credits.contains(credit) { credits.append(credit) }
        defaults.set(credits, forKey: creditsKey)
        for voice in voices {
            // A failed download is planned again on the next launch.
            guard (try? await install(voice)) != nil else { continue }
            done.append(voice.modelID)
            defaults.set(done, forKey: installedKey)
        }
    }

    /// Credit lines the licences of the downloaded voices require.
    static func credits(in defaults: UserDefaults) -> [String] { defaults.stringArray(forKey: creditsKey) ?? [] }

    /// Called once per launch; iOS and macOS restart the app when the device language changes.
    static func startAtLaunch(client: SpeechModelLibraryClient = .shared) {
        // Tests own their models and must not download.
        guard !AppIsolation.isActive, NSClassFromString("XCTestCase") == nil else { return }
        Task {
            guard let snapshot = try? await client.snapshot(probeRuntime: false) else { return }
            let installed = snapshot.entries.filter { $0.installation.state == .installed }.map(\.identity.modelID)
            await run(installed: installed, defaults: .standard,
                      plan: { try ConverterFFIAdapter.shared.firstLaunchVoices(deviceLanguages: Locale.preferredLanguages,
                                                                              installed: $0) },
                      install: { _ = try await client.install(modelID: $0.modelID, language: $0.language) })
        }
    }
}

extension ConverterFFIAdapter {
    /// Pure; never downloads.
    func firstLaunchVoices(deviceLanguages: [String], installed: [String]) throws -> [FirstLaunchVoice] {
        try languageModels.firstLaunchVoices(deviceLanguages: deviceLanguages, installed: installed,
                                             platform: LanguageModelResolutionRequest.currentPlatform)
    }
}
