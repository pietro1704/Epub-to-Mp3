import Foundation

extension ConverterFFIAdapter {
    func ttsCatalog() throws -> TtsCatalog { try modelCatalog.ttsCatalog() }
    func catalogLanguages(platform: String, androidAPI: UInt32 = 0) throws -> [CatalogLanguage] {
        try languageModels.catalogLanguages(platform: platform, androidAPI: androidAPI)
    }
    func resolveLanguageModel(_ request: LanguageModelResolutionRequest) throws -> LanguageModelResolution {
        try languageModels.resolve(request)
    }
    /// Blocking: call off the main actor.
    func bookLanguage(at url: URL) throws -> BookLanguageAnalysis { try languageModels.bookLanguage(at: url) }
    func narrationPlan(bookLanguageJSON: Data, inputs: NarrationPlanInputs) throws -> NarrationPlan {
        try languageModels.narrationPlan(bookLanguageJSON: bookLanguageJSON, inputs: inputs)
    }
    func speechModelSnapshot(target: SpeechModelLibraryTarget, probeRuntime: Bool = false) throws -> SpeechModelSnapshot {
        try modelCatalog.speechModelSnapshot(target: target, probeRuntime: probeRuntime)
    }

    func manualSpeechModelSnapshot(target: SpeechModelLibraryTarget) throws -> SpeechModelSnapshot {
        try modelCatalog.manualSpeechModelSnapshot(target: target)
    }

    func probeSpeechModel(modelID: String, target: SpeechModelLibraryTarget) throws -> SpeechModelSnapshot {
        try modelCatalog.probeSpeechModel(modelID: modelID, target: target)
    }

    func ttsDefaultEngine(language: String, platform: String, androidAPI: UInt32 = 0) throws -> String {
        try modelCatalog.ttsDefaultEngine(language: language, platform: platform, androidAPI: androidAPI)
    }

    func ttsInstalledReadyEngine(language: String, platform: String, installedModelIDsJSON: String, readyModelIDsJSON: String, androidAPI: UInt32 = 0) throws -> String {
        try modelCatalog.ttsInstalledReadyEngine(language: language, platform: platform,
            installedModelIDsJSON: installedModelIDsJSON, readyModelIDsJSON: readyModelIDsJSON, androidAPI: androidAPI)
    }

    func installTtsModel(modelID: String, url: String, sha256: String, root: String) throws -> URL {
        try modelCatalog.installTtsModel(modelID: modelID, url: url, sha256: sha256, root: root)
    }

    func installTtsModelManifest(modelID: String, artifactsJSON: String, root: String) throws -> URL {
        try modelCatalog.installTtsModelManifest(modelID: modelID, artifactsJSON: artifactsJSON, root: root)
    }

    func installTtsModelFromCatalog(modelID: String, root: String) throws -> URL {
        try modelCatalog.installTtsModelFromCatalog(modelID: modelID, root: root)
    }

    func makeModelInstallOperation(
        modelID: String,
        root: URL,
        availableBytes: UInt64
    ) throws -> ConverterModelInstallOperation {
        try modelCatalog.makeInstallOperation(
            modelID: modelID,
            root: root,
            availableBytes: availableBytes
        )
    }

    func recoverModelInstallOperation(
        modelID: String,
        root: URL,
        availableBytes: UInt64
    ) throws -> ConverterModelInstallOperation? {
        try modelCatalog.recoverInstallOperation(
            modelID: modelID,
            root: root,
            availableBytes: availableBytes
        )
    }

    func removeTtsModel(modelID: String, root: String) throws {
        try modelCatalog.removeTtsModel(modelID: modelID, root: root)
    }

    func ttsModelMetadata(modelID: String, root: String) throws -> Data? {
        try modelCatalog.ttsModelMetadata(modelID: modelID, root: root)
    }
}
