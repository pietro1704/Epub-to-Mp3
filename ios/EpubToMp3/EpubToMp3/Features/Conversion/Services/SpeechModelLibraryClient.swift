import Foundation

/// Serializes access to one converter binding and keeps filesystem inspection off MainActor.
actor SpeechModelLibraryClient {
    static let shared = SpeechModelLibraryClient()

    nonisolated let initialSnapshot: SpeechModelSnapshot?

    private let adapter: ConverterFFIAdapter?
    private var target: SpeechModelLibraryTarget
    private let languageDefaults: UserDefaults?
    private let presentationStore: SpeechModelPresentationStore?
    private let transfer: SpeechModelBackgroundTransfer?
    private let availableCapacity: @Sendable (URL) throws -> UInt64
    private let snapshotOverride: (() throws -> SpeechModelSnapshot)?
    private let installOverride: ((String, String) throws -> URL)?
    private let asyncInstallOverride: (@Sendable (String, String) async throws -> URL)?
    private let removeOverride: ((String, String) throws -> Void)?
    private var active: [String: ActiveInstall] = [:]
    private var installIntents: Set<String> = []
    private var terminalOperationIDs: Set<String> = []
    private var lastEvents: [String: SpeechModelInstallEvent] = [:]
    private var observers: [String: [UUID: AsyncStream<SpeechModelInstallEvent>.Continuation]] = [:]
    private var observesTransfer = false

    private struct ActiveInstall {
        let operation: ConverterModelInstallOperation
        var plan: SpeechModelInstallPlan
        var completion: CheckedContinuation<URL, Error>?
        var reportedBytes: [Int: UInt64] = [:]
    }

    init(
        target: SpeechModelLibraryTarget = .current(),
        adapter: ConverterFFIAdapter = ConverterFFIAdapter.shared,
        transfer: SpeechModelBackgroundTransfer = .shared,
        availableCapacity: @escaping @Sendable (URL) throws -> UInt64 = {
            try SpeechModelLibraryClient.volumeCapacity($0)
        }
    ) {
        self.target = target
        self.languageDefaults = .standard
        self.presentationStore = .shared
        self.adapter = adapter
        self.transfer = transfer
        self.availableCapacity = availableCapacity
        self.snapshotOverride = nil
        self.installOverride = nil
        self.asyncInstallOverride = nil
        self.removeOverride = nil
        self.initialSnapshot = nil
    }

    init(
        initialSnapshot: SpeechModelSnapshot,
        loadSnapshot: (() throws -> SpeechModelSnapshot)? = nil,
        install: ((String, String) throws -> URL)? = nil,
        installAsync: (@Sendable (String, String) async throws -> URL)? = nil,
        remove: ((String, String) throws -> Void)? = nil,
        target: SpeechModelLibraryTarget = .current(),
        languageDefaults: UserDefaults? = nil
    ) {
        self.target = target
        self.languageDefaults = languageDefaults
        self.presentationStore = nil
        self.adapter = nil
        self.transfer = nil
        self.availableCapacity = { try SpeechModelLibraryClient.volumeCapacity($0) }
        self.snapshotOverride = loadSnapshot ?? { initialSnapshot }
        self.installOverride = install
        self.asyncInstallOverride = installAsync
        self.removeOverride = remove
        self.initialSnapshot = initialSnapshot
    }

    func snapshot(probeRuntime: Bool = true) throws -> SpeechModelSnapshot {
        if let snapshotOverride { return try snapshotOverride() }
        guard let adapter else { throw EmbeddedConverterError.artifactUnavailable }
        let snapshot = try adapter.speechModelSnapshot(target: target, probeRuntime: probeRuntime)
        presentationStore?.update(snapshot)
        return snapshot
    }

    /// Capture an installed voice in its own language without changing the
    /// study language, configured selections or cached presentation snapshot.
    func auditionChoice(for entry: SpeechModelSnapshot.Entry) throws -> (selection: TtsSelection, language: String) {
        let request = try SpeechModelAudition(entry: entry)
        let snapshot: SpeechModelSnapshot
        if let snapshotOverride { snapshot = try snapshotOverride() }
        else {
            guard let adapter else { throw EmbeddedConverterError.artifactUnavailable }
            snapshot = try adapter.speechModelSnapshot(target: target.selectingLanguage(request.language), probeRuntime: true)
        }
        return try request.resolve(snapshot)
    }

    /// A recovery query never changes the user's study language or saved selections.
    func recoveryCandidates(for mismatch: TtsLanguageMismatch) throws -> [TtsRecoveryCandidate] {
        TtsRecoveryCandidate.available(in: try recoverySnapshot(language: mismatch.language), excluding: mismatch.modelID)
    }

    /// A language-specific query does not change study language or global selections.
    func languageSnapshot(_ language: String, probeRuntime: Bool = true) throws -> SpeechModelSnapshot {
        if let snapshotOverride { return try snapshotOverride() }
        guard let adapter else { throw EmbeddedConverterError.artifactUnavailable }
        return try adapter.speechModelSnapshot(target: target.selectingLanguage(language), probeRuntime: probeRuntime)
    }

    /// The install browser of one language: the same entries plus the explicit-only Piper Low voices, with their
    /// installed state. Never used by an automatic choice; the Models screen shows it only on request.
    func manualLanguageSnapshot(_ language: String) throws -> SpeechModelSnapshot {
        if let snapshotOverride { return try snapshotOverride() }
        guard let adapter else { throw EmbeddedConverterError.artifactUnavailable }
        let snapshot = try adapter.manualSpeechModelSnapshot(target: target.selectingLanguage(language))
        guard snapshot.target?.language == target.selectingLanguage(language).language else {
            throw EmbeddedConverterError.artifactInvalid("Manual catalogue language does not match the request")
        }
        presentationStore?.rememberExplicitModels(in: snapshot)
        return snapshot
    }

    /// The selection naming an installed Piper Low voice with its catalogue revision: the explicit opt-in the core
    /// requires. Built from a targeted probe of that one model (the ordinary probe never loads Low voices).
    func explicitSelection(for entry: SpeechModelSnapshot.Entry, language: String) throws -> TtsSelection {
        let snapshot: SpeechModelSnapshot
        if let snapshotOverride { snapshot = try snapshotOverride() } else {
            guard let adapter else { throw EmbeddedConverterError.artifactUnavailable }
            snapshot = try adapter.probeSpeechModel(modelID: entry.identity.modelID,
                                                    target: target.selectingLanguage(language))
        }
        presentationStore?.rememberExplicitModels(in: snapshot)
        return try SpeechModelAudition.selection(for: entry, language: language, in: snapshot)
    }

    /// The catalog's base languages, for the Models screen.
    func catalogLanguages() throws -> [CatalogLanguage] {
        guard let adapter else { throw EmbeddedConverterError.artifactUnavailable }
        return try adapter.catalogLanguages(platform: LanguageModelResolutionRequest.currentPlatform.lowercased(),
                                            androidAPI: target.androidAPI)
    }

    /// Which narration a book language plays with; Rust owns the decision.
    func resolveLanguageModel(_ request: LanguageModelResolutionRequest) throws -> LanguageModelResolution {
        guard let adapter else { throw EmbeddedConverterError.artifactUnavailable }
        return try adapter.resolveLanguageModel(request)
    }

    func setStudyLanguage(_ language: String) throws -> SpeechModelSnapshot {
        let current = try snapshot(probeRuntime: false)
        guard SpeechModelLibraryViewState(snapshot: current).studyLanguages.contains(language) else {
            throw SpeechModelInstallationError.incompatible(language)
        }
        let previous = target
        target = target.selectingLanguage(language)
        do {
            let updated = try snapshot()
            guard updated.target?.language == language else {
                throw EmbeddedConverterError.artifactInvalid("Catalogue target language does not match the request")
            }
            languageDefaults?.set(language, forKey: SpeechModelLibraryTarget.studyLanguageDefaultsKey)
            return updated
        } catch {
            target = previous
            throw error
        }
    }

    func installObserverCount(modelID: String) -> Int { observers[modelID]?.count ?? 0 }

    func watchInstall(modelID: String) -> AsyncStream<SpeechModelInstallEvent> {
        observeTransferIfNeeded()
        let last = lastEvents[modelID]
        return AsyncStream { continuation in
            let identifier = UUID()
            observers[modelID, default: [:]][identifier] = continuation
            if let last { continuation.yield(last) }
            continuation.onTermination = { [weak self] _ in
                Task { await self?.removeObserver(modelID: modelID, identifier: identifier) }
            }
        }
    }

    /// `explicitLow` looks the model up in the install browser, the only catalogue that lists Piper Low voices.
    func install(modelID: String, acceptedTermsFingerprint: String? = nil, language: String? = nil,
                 explicitLow: Bool = false) async throws -> URL {
        let current = try explicitLow
            ? manualLanguageSnapshot(language ?? target.language)
            : language.map { try recoverySnapshot(language: $0) } ?? snapshot(probeRuntime: false)
        guard let entry = current.entries.first(where: { $0.identity.modelID == modelID }) else {
            throw SpeechModelInstallationError.unknownModel(modelID)
        }
        guard entry.distribution.installable else {
            throw SpeechModelInstallationError.notInstallable(modelID)
        }
        guard entry.compatibility.compatible else {
            throw SpeechModelInstallationError.incompatible(modelID)
        }
        if entry.licence.requiresAcceptance {
            guard let expected = entry.licence.termsFingerprint, !expected.isEmpty,
                  acceptedTermsFingerprint == expected else {
                throw SpeechModelInstallationError.termsAcceptanceRequired(modelID)
            }
        }
        if let asyncInstallOverride { return try await asyncInstallOverride(modelID, target.modelsRoot.path) }
        if let installOverride { return try installOverride(modelID, target.modelsRoot.path) }
        observeTransferIfNeeded()
        guard active[modelID] == nil, !installIntents.contains(modelID) else {
            throw SpeechModelInstallationError.duplicate(modelID)
        }
        installIntents.insert(modelID)
        defer { installIntents.remove(modelID) }
        guard let adapter, let transfer else { throw EmbeddedConverterError.artifactUnavailable }
        if let pending = await transfer.activeDescriptors().first(where: { $0.modelID == modelID }) {
            _ = try recoverOperation(for: pending)
            throw SpeechModelInstallationError.duplicate(modelID)
        }
        try FileManager.default.createDirectory(at: target.modelsRoot, withIntermediateDirectories: true)
        let capacity = try availableCapacity(target.modelsRoot)
        let operation = try adapter.makeModelInstallOperation(
            modelID: modelID,
            root: target.modelsRoot,
            availableBytes: capacity
        )
        let plan = try operation.plan()
        terminalOperationIDs.remove(plan.operationID)
        emit(plan.event)
        guard plan.ready else {
            throw SpeechModelInstallationError.failure(
                plan.event.failure ?? .init(
                    kind: "preflight_failed", message: "Model installation preflight failed",
                    requiredBytes: plan.requiredBytes, availableBytes: plan.availableBytes
                )
            )
        }

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                active[modelID] = ActiveInstall(
                    operation: operation,
                    plan: plan,
                    completion: continuation,
                    reportedBytes: [:]
                )
                do {
                    if plan.artifacts.allSatisfy(\.accepted) {
                        try complete(modelID: modelID)
                    } else {
                        try enqueueNextArtifact(plan, using: transfer)
                    }
                } catch {
                    fail(modelID: modelID, kind: "transport_start_failed", error: error)
                }
            }
        } onCancel: {
            Task { await self.cancelInstall(modelID: modelID) }
        }
    }

    func cancelInstall(modelID: String) {
        guard let installation = active[modelID] else { return }
        transfer?.cancel(operationID: installation.plan.operationID)
        installation.operation.cancel()
        if let event = try? installation.operation.event() { emit(event) }
        finish(modelID: modelID, result: .failure(CancellationError()))
    }

    func remove(
        modelID: String,
        configuredSelections: [TtsSelection],
        explicitLowLanguage: String? = nil
    ) throws -> SpeechModelSnapshot {
        guard active[modelID] == nil, !installIntents.contains(modelID) else {
            throw SpeechModelRemovalError.inUse(modelID)
        }
        guard !configuredSelections.contains(where: { $0.modelID == modelID }) else {
            throw SpeechModelRemovalError.configured(modelID)
        }
        let current = try explicitLowLanguage.map { try manualLanguageSnapshot($0) } ?? snapshot(probeRuntime: false)
        guard current.entries.contains(where: {
            $0.identity.modelID == modelID && $0.installation.state == .installed
        }) else {
            throw SpeechModelRemovalError.notInstalled(modelID)
        }
        if let removeOverride {
            try removeOverride(modelID, target.modelsRoot.path)
        } else {
            guard let adapter else { throw EmbeddedConverterError.artifactUnavailable }
            try adapter.removeTtsModel(modelID: modelID, root: target.modelsRoot.path)
        }
        lastEvents.removeValue(forKey: modelID)
        return try snapshot()
    }

    func reconnectPendingTransfers() async {
        observeTransferIfNeeded()
        guard let adapter, let transfer else { return }
        let descriptors = await transfer.activeDescriptors()
        let modelsWithActiveTransfers = Set(descriptors.map(\.modelID))
        for descriptor in descriptors {
            do {
                _ = try recoverOperation(for: descriptor)
            } catch {
                transfer.cancel(operationID: descriptor.operationID)
            }
        }
        guard let recoveredSnapshot = try? adapter.speechModelSnapshot(target: target) else { return }
        presentationStore?.update(recoveredSnapshot)
        for entry in recoveredSnapshot.entries
            where entry.distribution.installable
                && !modelsWithActiveTransfers.contains(entry.identity.modelID) {
            do {
                try resumeDormantOperation(
                    modelID: entry.identity.modelID,
                    adapter: adapter,
                    transfer: transfer
                )
            } catch {
                fail(modelID: entry.identity.modelID, kind: "recovery_failed", error: error)
            }
        }
    }

    private func enqueueNextArtifact(
        _ plan: SpeechModelInstallPlan,
        using transfer: SpeechModelBackgroundTransfer
    ) throws {
        guard let artifact = plan.artifacts.first(where: { !$0.accepted }) else { return }
        let descriptor = SpeechModelTransferDescriptor(
            operationID: plan.operationID,
            modelID: plan.modelID,
            revision: plan.revision,
            modelRoot: target.modelsRoot.path,
            artifactIndex: artifact.index,
            expectedBytes: artifact.expectedBytes,
            inboxPath: artifact.inboxPath.path
        )
        try transfer.enqueue(url: artifact.url, descriptor: descriptor)
    }

    private func receive(_ transferEvent: SpeechModelTransferEvent) {
        let descriptor: SpeechModelTransferDescriptor
        switch transferEvent {
        case let .progress(value, _), let .downloaded(value),
             let .failed(value, _, _), let .cancelled(value):
            descriptor = value
        }
        guard !terminalOperationIDs.contains(descriptor.operationID) else { return }
        do {
            let installation = try recoverOperation(for: descriptor)
            switch transferEvent {
            case let .progress(_, bytes):
                let previous = active[descriptor.modelID]?.reportedBytes[descriptor.artifactIndex] ?? 0
                let monotonicBytes = max(previous, min(bytes, descriptor.expectedBytes))
                active[descriptor.modelID]?.reportedBytes[descriptor.artifactIndex] = monotonicBytes
                try installation.operation.recordProgress(
                    artifactIndex: descriptor.artifactIndex,
                    downloadedBytes: monotonicBytes
                )
                emit(try installation.operation.event())
            case .downloaded:
                try installation.operation.accept(
                    artifactIndex: descriptor.artifactIndex,
                    downloadedFile: URL(fileURLWithPath: descriptor.inboxPath)
                )
                let refreshedPlan = try installation.operation.plan()
                active[descriptor.modelID]?.plan = refreshedPlan
                emit(try installation.operation.event())
                if refreshedPlan.artifacts.allSatisfy(\.accepted) {
                    try complete(modelID: descriptor.modelID)
                } else if let transfer {
                    try enqueueNextArtifact(refreshedPlan, using: transfer)
                }
            case let .failed(_, kind, message):
                try installation.operation.fail(kind: kind, message: message)
                emit(try installation.operation.event())
                finish(
                    modelID: descriptor.modelID,
                    result: .failure(SpeechModelInstallationError.transport(message))
                )
            case .cancelled:
                installation.operation.cancel()
                emit(try installation.operation.event())
                finish(modelID: descriptor.modelID, result: .failure(CancellationError()))
            }
        } catch {
            fail(modelID: descriptor.modelID, kind: "operation_failed", error: error)
        }
    }

    private func recoverOperation(
        for descriptor: SpeechModelTransferDescriptor
    ) throws -> ActiveInstall {
        let inbox = try descriptor.validatedInboxURL()
        guard URL(fileURLWithPath: descriptor.modelRoot).standardizedFileURL
            == target.modelsRoot.standardizedFileURL else {
            throw SpeechModelInstallationError.transport("Background task has an unexpected model root")
        }
        if let installation = active[descriptor.modelID] {
            guard installation.plan.operationID == descriptor.operationID,
                  installation.plan.revision == descriptor.revision,
                  let artifact = installation.plan.artifacts.first(where: {
                      $0.index == descriptor.artifactIndex
                  }),
                  artifact.expectedBytes == descriptor.expectedBytes,
                  artifact.inboxPath.standardizedFileURL == inbox,
                  !artifact.accepted else {
                throw SpeechModelInstallationError.transport(
                    "Background task identity no longer matches the active operation"
                )
            }
            return installation
        }
        guard let adapter else { throw EmbeddedConverterError.artifactUnavailable }
        try FileManager.default.createDirectory(at: target.modelsRoot, withIntermediateDirectories: true)
        guard let operation = try adapter.recoverModelInstallOperation(
            modelID: descriptor.modelID,
            root: target.modelsRoot,
            availableBytes: try availableCapacity(target.modelsRoot)
        ) else {
            throw SpeechModelInstallationError.transport("Background task has no matching install receipt")
        }
        let plan = try operation.plan()
        guard plan.operationID == descriptor.operationID,
              plan.modelID == descriptor.modelID,
              plan.revision == descriptor.revision,
              let artifact = plan.artifacts.first(where: { $0.index == descriptor.artifactIndex }),
              artifact.expectedBytes == descriptor.expectedBytes,
              artifact.inboxPath.standardizedFileURL == inbox,
              !artifact.accepted else {
            throw SpeechModelInstallationError.transport("Background task identity no longer matches the catalog")
        }
        emit(plan.event)
        guard plan.ready else {
            throw SpeechModelInstallationError.failure(
                plan.event.failure ?? .init(
                    kind: "preflight_failed", message: "Model installation preflight failed",
                    requiredBytes: plan.requiredBytes, availableBytes: plan.availableBytes
                )
            )
        }
        let installation = ActiveInstall(
            operation: operation,
            plan: plan,
            completion: nil,
            reportedBytes: [:]
        )
        active[descriptor.modelID] = installation
        return installation
    }

    private func resumeDormantOperation(
        modelID: String,
        adapter: ConverterFFIAdapter,
        transfer: SpeechModelBackgroundTransfer
    ) throws {
        guard active[modelID] == nil,
              let operation = try adapter.recoverModelInstallOperation(
                  modelID: modelID,
                  root: target.modelsRoot,
                  availableBytes: try availableCapacity(target.modelsRoot)
              ) else { return }
        var plan = try operation.plan()
        terminalOperationIDs.remove(plan.operationID)
        emit(plan.event)
        guard plan.ready else { return }
        active[modelID] = ActiveInstall(
            operation: operation,
            plan: plan,
            completion: nil,
            reportedBytes: [:]
        )

        while let artifact = plan.artifacts.first(where: { !$0.accepted }),
              FileManager.default.fileExists(atPath: artifact.inboxPath.path) {
            try operation.accept(
                artifactIndex: artifact.index,
                downloadedFile: artifact.inboxPath
            )
            plan = try operation.plan()
            active[modelID]?.plan = plan
            emit(try operation.event())
        }
        if plan.artifacts.allSatisfy(\.accepted) {
            try complete(modelID: modelID)
        } else {
            try enqueueNextArtifact(plan, using: transfer)
        }
    }

    private func complete(modelID: String) throws {
        guard let installation = active[modelID] else { return }
        let installedURL = try installation.operation.publish()
        emit(try installation.operation.event())
        finish(modelID: modelID, result: .success(installedURL))
    }

    private func fail(modelID: String, kind: String, error: Error) {
        guard let installation = active[modelID] else { return }
        try? installation.operation.fail(kind: kind, message: error.localizedDescription)
        if let event = try? installation.operation.event() { emit(event) }
        finish(modelID: modelID, result: .failure(error))
    }

    private func finish(modelID: String, result: Result<URL, Error>) {
        guard let installation = active.removeValue(forKey: modelID) else { return }
        terminalOperationIDs.insert(installation.plan.operationID)
        installation.completion?.resume(with: result)
    }

    private func observeTransferIfNeeded() {
        guard !observesTransfer, let transfer else { return }
        observesTransfer = true
        transfer.setEventHandler { [weak self] event, delivered in
            Task {
                await self?.receive(event)
                delivered()
            }
        }
    }

    private func emit(_ event: SpeechModelInstallEvent) {
        if let previous = lastEvents[event.modelID],
           previous.operationID == event.operationID,
           event.sequence < previous.sequence {
            return
        }
        lastEvents[event.modelID] = event
        for observer in observers[event.modelID]?.values ?? [:].values {
            observer.yield(event)
        }
    }

    private func removeObserver(modelID: String, identifier: UUID) {
        observers[modelID]?.removeValue(forKey: identifier)
    }

}
