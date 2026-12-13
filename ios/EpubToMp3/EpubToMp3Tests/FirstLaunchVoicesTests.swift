import XCTest
@testable import EpubToMp3

/// First launch downloads the ideal voice of each device language. converter-core picks the voices
/// (`first_launch_plan`); Apple installs them once and keeps the licence credit.
final class FirstLaunchVoicesTests: XCTestCase {
    private var defaults: UserDefaults!
    private let suite = "FirstLaunchVoicesTests"

    override func setUp() {
        defaults = UserDefaults(suiteName: suite)
        defaults.removePersistentDomain(forName: suite)
    }

    override func tearDown() { defaults.removePersistentDomain(forName: suite) }

    func testCorePlansOneVoicePerDeviceLanguage() throws {
        let plan = try ConverterFFIAdapter.shared.firstLaunchVoices(deviceLanguages: ["pt-BR", "pt-PT", "en-US"],
                                                                   installed: [])
        XCTAssertEqual(plan.map(\.language), ["pt", "en"])
        XCTAssertTrue(plan.allSatisfy { !$0.modelID.isEmpty && $0.downloadBytes > 0 })
    }

    func testEachVoiceIsInstalledOnceAndItsCreditKept() async {
        let voices = [FirstLaunchVoice(language: "pt", modelID: "a", downloadBytes: 1, attribution: "Credit A"),
                      FirstLaunchVoice(language: "en", modelID: "b", downloadBytes: 1, attribution: nil)]
        let requested = Recorder()
        let plan: ([String]) throws -> [FirstLaunchVoice] = { installed in
            voices.filter { !installed.contains($0.modelID) }
        }
        let install: (FirstLaunchVoice) async throws -> Void = { voice in
            await requested.add(voice.modelID)
            if voice.modelID == "b" { throw URLError(.notConnectedToInternet) }
        }

        await FirstLaunchVoices.run(installed: [], defaults: defaults, plan: plan, install: install)
        // A voice the listener removes is not downloaded again; a failed one is retried.
        await FirstLaunchVoices.run(installed: [], defaults: defaults, plan: plan, install: install)

        let ids = await requested.ids
        XCTAssertEqual(ids, ["a", "b", "b"])
        XCTAssertEqual(FirstLaunchVoices.credits(in: defaults), ["Credit A"])
    }

    private actor Recorder {
        private(set) var ids: [String] = []
        func add(_ id: String) { ids.append(id) }
    }
}
