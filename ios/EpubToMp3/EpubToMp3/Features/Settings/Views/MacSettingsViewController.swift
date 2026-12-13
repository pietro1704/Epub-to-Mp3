#if os(macOS)
import AppKit
import UniformTypeIdentifiers

@MainActor
final class MacSettingsViewController: NSViewController {
    private let settings: AppSettings
    private let library: LibraryStore
    private let clearDownloadsOperation: () async throws -> Void
    private let speechModels: SpeechModelLibraryClient
    private let termsAcceptance: SpeechModelTermsAcceptanceStore
    private var voiceModelDestination: MacSettingsDetailNavigation?
    private var isClearingDownloads = false
    private let skipForwardPopup = NSPopUpButton()
    private let skipBackwardPopup = NSPopUpButton()
    private let resumeRewindMicroPopup = NSPopUpButton()
    private let resumeRewindShortPopup = NSPopUpButton()
    private let resumeRewindLongPopup = NSPopUpButton()
    private let audioRatePopup = NSPopUpButton()
    private let remoteButtonsControl = NSSegmentedControl()
    private let statusLabel = NSTextField(labelWithString: "")
    private let storageLabel = NSTextField(labelWithString: "")
    private let storageTotalLabel = NSTextField(labelWithString: "")
    private let offlineAudioLabel = NSTextField(labelWithString: "")
    private let ttsCacheLabel = NSTextField(labelWithString: "")
    private let clearTemporaryAudioOperation: () async throws -> Void

    init(settings: AppSettings, library: LibraryStore,
         clearDownloadsOperation: (() async throws -> Void)? = nil,
         clearTemporaryAudioOperation: (() async throws -> Void)? = nil,
         termsAcceptance: SpeechModelTermsAcceptanceStore = .init(),
         speechModels: SpeechModelLibraryClient = .shared) {
        self.settings = settings
        self.library = library
        self.speechModels = speechModels
        self.termsAcceptance = termsAcceptance
        self.clearDownloadsOperation = clearDownloadsOperation ?? {
            try await AudioStorageMaintenance().clearAllDownloads()
        }
        self.clearTemporaryAudioOperation = clearTemporaryAudioOperation ?? {
            try await AudioStorageMaintenance().clearTemporaryAudio()
        }
        super.init(nibName: nil, bundle: nil)
        title = L10n.string("settings.title")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func loadView() {
        view = NSView()
        view.wantsLayer = true
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        configureControls()
        refresh()
    }

    /// MAC-SETTINGS-TABS-LIKE-LINUX: sections follow the Linux client — Models,
    /// Reader, Playback, Storage, Advanced, About — with the iPhone rows.
    private func configureControls() {
        statusLabel.textColor = .readableSecondaryLabel
        storageLabel.textColor = .readableSecondaryLabel
        storageTotalLabel.textColor = .readableSecondaryLabel
        storageLabel.setAccessibilityIdentifier("settings.storageUsage.value")
        storageTotalLabel.setAccessibilityIdentifier("settings.storageTotal.value")
        let models = MacSettingsSections.disclosureRow(
            title: L10n.string("models.title"), subtitle: L10n.string("settings.modelsSubtitle"),
            symbol: "person.wave.2", identifier: "settings.speechModels.disclosure",
            target: self, action: #selector(showVoiceModels))
        let readingPreferences = MacSettingsSections.disclosureRow(
            title: L10n.string("settings.readingPreferences"),
            subtitle: L10n.string("settings.readingPreferencesSubtitle"), symbol: "textformat",
            identifier: "settings.readingPreferences.disclosure",
            target: self, action: #selector(showReadingPreferences))
        let preferences: [NSView] = [
            MacSettingsSections.header(L10n.string("settings.reader")),
            MacSettingsSections.card([readingPreferences.row] + readerToggleRows()),
            MacSettingsSections.footer(L10n.string("settings.readerFooter")),
            MacSettingsSections.header(L10n.string("settings.playback")),
            MacSettingsSections.card(playbackRows()),
            MacSettingsSections.footer(L10n.string("settings.playbackFooter")),
            MacSettingsSections.header(L10n.string("settings.storage")),
            MacSettingsSections.card(storageRows()),
            MacSettingsSections.footer(L10n.string("settings.storageFooter")),
            MacSettingsSections.header(L10n.string("settings.advanced")),
            MacSettingsSections.card(advancedRows()),
            MacSettingsSections.header(L10n.string("settings.about")),
            MacSettingsSections.card(aboutRows()),
        ]
        // Wide windows show the Models screen itself in the left column, as one screen with the
        // preferences (MAC-SETTINGS-MODELS-INLINE); narrow ones keep the row that opens it.
        let inlineModels = MacModelsViewController(settings: settings, source: SpeechModelsSource(client: speechModels),
                                                   termsAcceptance: termsAcceptance)
        addChild(inlineModels)
        let columns = MacSettingsColumns(narration: [MacSettingsSections.card([models.row])],
                                         preferences: preferences, wideNarration: inlineModels.view)
        columns.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(columns)
        NSLayoutConstraint.activate([
            columns.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            columns.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            columns.topAnchor.constraint(equalTo: view.topAnchor),
            columns.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
    }

    private func readerToggleRows() -> [NSView] {
        let autoScroll = MacSettingsSections.switchControl(
            isOn: settings.readerAutoScroll, label: L10n.string("settings.autoScroll"),
            identifier: "settings.reader.autoScroll", target: self, action: #selector(autoScrollChanged(_:)))
        let tracking = MacSettingsSections.switchControl(
            isOn: settings.readerAudioTrackingEnabled, label: L10n.string("readerSettings.audioTracking"),
            identifier: "settings.reader.audioTracking", target: self, action: #selector(audioTrackingChanged(_:)))
        return [
            MacSettingsSections.row(title: L10n.string("settings.autoScroll"), symbol: "arrow.down.to.line",
                                    accessory: autoScroll),
            MacSettingsSections.row(title: L10n.string("readerSettings.audioTracking"),
                                    subtitle: L10n.string("readerSettings.audioTrackingDescription"),
                                    symbol: "text.word.spacing", accessory: tracking),
        ]
    }

    private func playbackRows() -> [NSView] {
        let seconds = Self.skipIntervals.map { L10n.string("settings.seconds", $0) }
        for (popup, key) in [(skipBackwardPopup, "settings.skipBackward"), (skipForwardPopup, "settings.skipForward")] {
            popup.removeAllItems()
            popup.addItems(withTitles: seconds)
            popup.target = self
            popup.action = #selector(skipIntervalChanged(_:))
            popup.setAccessibilityLabel(L10n.string(key))
            popup.setAccessibilityIdentifier(key)
        }
        for (popup, length) in resumeRewindPopups {
            let key = length.titleKey
            popup.removeAllItems()
            popup.addItems(withTitles: PlaybackResumeRewind.embedded.choices(length).map(PlaybackResumeRewind.label(seconds:)))
            popup.target = self
            popup.action = #selector(resumeRewindChanged(_:))
            popup.setAccessibilityLabel(L10n.string(key))
            popup.setAccessibilityIdentifier(key)
        }
        audioRatePopup.target = self
        audioRatePopup.action = #selector(audioRateChanged(_:))
        audioRatePopup.setAccessibilityLabel(L10n.string("settings.audioRate"))
        audioRatePopup.setAccessibilityIdentifier("settings.audioRate")
        remoteButtonsControl.segmentCount = RemoteButtonMode.allCases.count
        for (index, mode) in RemoteButtonMode.allCases.enumerated() {
            remoteButtonsControl.setLabel(mode.title, forSegment: index)
        }
        remoteButtonsControl.trackingMode = .selectOne
        remoteButtonsControl.target = self
        remoteButtonsControl.action = #selector(remoteButtonsChanged(_:))
        remoteButtonsControl.setAccessibilityLabel(L10n.string("settings.remoteButtons"))
        remoteButtonsControl.setAccessibilityIdentifier("settings.remoteButtons")
        let remote = NSStackView(views: [
            MacSettingsSections.row(title: L10n.string("settings.remoteButtons"), symbol: "car"),
            remoteButtonsControl,
        ])
        remote.orientation = .vertical
        remote.alignment = .centerX
        remote.spacing = 4
        remote.edgeInsets = NSEdgeInsets(top: 0, left: 0, bottom: 10, right: 0)
        remote.arrangedSubviews[0].widthAnchor.constraint(equalTo: remote.widthAnchor).isActive = true
        let resumeOnOpen = MacSettingsSections.switchControl(
            isOn: settings.resumePlaybackOnOpen, label: L10n.string("settings.resumePlaybackOnOpen"),
            identifier: "settings.resumePlaybackOnOpen", target: self, action: #selector(resumePlaybackOnOpenChanged(_:)))
        return [
            MacSettingsSections.row(title: L10n.string("settings.audioRate"), symbol: "speedometer",
                                    accessory: audioRatePopup),
            MacSettingsSections.row(title: L10n.string("settings.skipBackward"), symbol: "gobackward",
                                    accessory: skipBackwardPopup),
            MacSettingsSections.row(title: L10n.string("settings.skipForward"), symbol: "goforward",
                                    accessory: skipForwardPopup),
        ] + resumeRewindPopups.map { item -> NSView in
            MacSettingsSections.row(title: L10n.string(item.1.titleKey), symbol: item.1.symbol, accessory: item.0)
        } + [
            remote,
            MacSettingsSections.row(title: L10n.string("settings.resumePlaybackOnOpen"),
                                    subtitle: L10n.string("settings.resumePlaybackOnOpenDescription"),
                                    symbol: "play.circle", accessory: resumeOnOpen),
        ]
    }

    private func storageRows() -> [NSView] {
        let refreshButton = NSButton(title: L10n.string("settings.refreshStorage"), target: self,
                                     action: #selector(refreshStorage))
        refreshButton.setAccessibilityLabel(L10n.string("settings.refreshStorage"))
        let clearButton = NSButton(title: L10n.string("settings.clearAllDownloads"), target: self,
                                   action: #selector(clearDownloads))
        clearButton.setAccessibilityLabel(L10n.string("settings.clearAllDownloads"))
        let clearTemporaryButton = NSButton(title: L10n.string("settings.clearTemporaryAudio"), target: self,
                                            action: #selector(clearTemporaryAudio))
        clearTemporaryButton.setAccessibilityLabel(L10n.string("settings.clearTemporaryAudio"))
        clearTemporaryButton.setAccessibilityIdentifier("settings.clearTemporaryAudio")
        let downloads = MacSettingsSections.disclosureRow(
            title: L10n.string("settings.manageDownloads"),
            subtitle: L10n.string("settings.manageDownloadsDescription"), symbol: "arrow.down.circle",
            identifier: "settings.manageDownloads.disclosure", target: self, action: #selector(showDownloads))
        return [
            downloads.row,
            MacSettingsSections.row(title: L10n.string("settings.storageUsage"), symbol: "internaldrive",
                                    accessory: storageLabel),
            MacSettingsSections.row(title: L10n.string("settings.offlineAudio"), symbol: "arrow.down.circle",
                                    accessory: offlineAudioLabel),
            MacSettingsSections.row(title: L10n.string("settings.ttsCache"), symbol: "waveform",
                                    accessory: ttsCacheLabel),
            MacSettingsSections.row(title: L10n.string("settings.storageTotal"), symbol: "internaldrive",
                                    accessory: storageTotalLabel),
            MacSettingsSections.row(title: L10n.string("settings.refreshStorage"), symbol: "arrow.clockwise",
                                    accessory: refreshButton),
            MacSettingsSections.row(title: L10n.string("settings.clearTemporaryAudio"), symbol: "trash",
                                    accessory: clearTemporaryButton),
            MacSettingsSections.row(title: L10n.string("settings.clearAllDownloads"), symbol: "trash",
                                    accessory: clearButton),
        ]
    }

    private func advancedRows() -> [NSView] {
        let exportDiagnosticsButton = NSButton(
            title: L10n.string("settings.exportPerformanceDiagnostics"),
            target: self,
            action: #selector(exportPerformanceDiagnostics)
        )
        exportDiagnosticsButton.setAccessibilityLabel(L10n.string("settings.exportPerformanceDiagnostics"))
        return [MacSettingsSections.row(
            title: L10n.string("settings.exportPerformanceDiagnostics"),
            subtitle: L10n.string("settings.exportPerformanceDiagnosticsDescription"),
            symbol: "square.and.arrow.up", accessory: exportDiagnosticsButton)]
    }

    private func aboutRows() -> [NSView] {
        let platform = NSTextField(labelWithString: "macOS")
        platform.textColor = .readableSecondaryLabel
        platform.setAccessibilityIdentifier("settings.platform")
        let bundleIdentifier = NSTextField(labelWithString: "com.pietrocode.epubtomp3")
        bundleIdentifier.textColor = .readableSecondaryLabel
        bundleIdentifier.setAccessibilityIdentifier("settings.bundleIdentifier")
        let project = MacSettingsSections.disclosureRow(
            title: L10n.string("settings.projectOnGithub"), symbol: "arrow.up.right.square",
            identifier: "settings.projectOnGithub", target: self, action: #selector(openProject))
        // Acknowledgements: the licences of the downloaded voices require their credit.
        let credits = FirstLaunchVoices.credits(in: .standard)
        return [
            MacSettingsSections.row(title: L10n.string("settings.bundleIdentifier"), symbol: "shippingbox",
                                    accessory: bundleIdentifier),
            MacSettingsSections.row(title: L10n.string("settings.platform"), symbol: "info.circle",
                                    accessory: platform),
            MacSettingsSections.row(title: L10n.string("settings.embeddedServer"), symbol: "cpu",
                                    accessory: statusLabel),
            project.row,
        ] + (credits.isEmpty ? [] : [MacSettingsSections.footer(credits.joined(separator: "\n"))])
    }

    private static let skipIntervals = [15, 30, 45, 60]

    /// A pushed page is open. The inline Models screen of wide windows is always a child, so it does not count.
    private var isShowingDetail: Bool { children.contains { $0 is MacSettingsDetailNavigation } }

    @objc private func showReadingPreferences() {
        guard voiceModelDestination == nil, !isShowingDetail else { return }
        pushDetail(MacReadingPreferencesViewController(settings: settings)) { [weak self] in self?.refresh() }
    }

    @objc private func showDownloads() {
        guard voiceModelDestination == nil, !isShowingDetail else { return }
        pushDetail(MacLocalAudioDownloadsViewController(library: library)) { [weak self] in self?.refresh() }
    }

    @objc private func autoScrollChanged(_ sender: NSSwitch) {
        settings.readerAutoScroll = sender.state == .on
    }

    @objc private func resumePlaybackOnOpenChanged(_ sender: NSSwitch) {
        settings.resumePlaybackOnOpen = sender.state == .on
    }

    @objc private func audioTrackingChanged(_ sender: NSSwitch) {
        settings.readerAudioTrackingEnabled = sender.state == .on
    }

    @objc private func skipIntervalChanged(_ sender: NSPopUpButton) {
        guard Self.skipIntervals.indices.contains(sender.indexOfSelectedItem) else { return }
        let value = Double(Self.skipIntervals[sender.indexOfSelectedItem])
        if sender === skipForwardPopup {
            settings.playbackForwardSeconds = value
        } else {
            settings.playbackBackwardSeconds = value
        }
        PlaybackSystemSession.refreshSkipIntervals()
    }

    private var resumeRewindPopups: [(NSPopUpButton, PlaybackResumeRewind.Length)] {
        [(resumeRewindMicroPopup, .micro), (resumeRewindShortPopup, .short), (resumeRewindLongPopup, .long)]
    }

    @objc private func resumeRewindChanged(_ sender: NSPopUpButton) {
        guard let length = resumeRewindPopups.first(where: { $0.0 === sender })?.1 else { return }
        let choices = PlaybackResumeRewind.embedded.choices(length)
        guard choices.indices.contains(sender.indexOfSelectedItem) else { return }
        settings.setResumeRewindSeconds(choices[sender.indexOfSelectedItem], for: length)
    }

    @objc private func audioRateChanged(_ sender: NSPopUpButton) {
        let rates = PlaybackRate.menuRates(selected: settings.playbackRate)
        guard rates.indices.contains(sender.indexOfSelectedItem) else { return }
        settings.playbackRate = rates[sender.indexOfSelectedItem]
    }

    @objc private func remoteButtonsChanged(_ sender: NSSegmentedControl) {
        guard RemoteButtonMode.allCases.indices.contains(sender.selectedSegment) else { return }
        settings.remoteButtonMode = RemoteButtonMode.allCases[sender.selectedSegment]
    }

    @objc private func showVoiceModels() {
        guard voiceModelDestination == nil else { return }
        let previousViews = view.subviews.map { ($0, $0.isHidden) }
        // The single Models entry: models by language, one choice per language, with
        // install, remove, preview and licence actions inside the screen.
        let detail = MacModelsViewController(settings: settings, source: SpeechModelsSource(client: speechModels),
                                             termsAcceptance: termsAcceptance)
        let destination = MacSettingsDetailNavigation(detail: detail) { [weak self] in
            guard let self, let destination = self.voiceModelDestination else { return }
            destination.view.removeFromSuperview()
            destination.removeFromParent()
            self.voiceModelDestination = nil
            previousViews.forEach { $0.0.isHidden = $0.1 }
            self.refresh()
        }
        voiceModelDestination = destination
        previousViews.forEach { $0.0.isHidden = true }
        addChild(destination)
        destination.view.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(destination.view)
        NSLayoutConstraint.activate([
            destination.view.topAnchor.constraint(equalTo: view.topAnchor),
            destination.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            destination.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            destination.view.trailingAnchor.constraint(equalTo: view.trailingAnchor)
        ])
    }

    private func refresh() {
        select(Self.skipIntervals.firstIndex(of: Int(settings.playbackBackwardSeconds)), in: skipBackwardPopup)
        select(Self.skipIntervals.firstIndex(of: Int(settings.playbackForwardSeconds)), in: skipForwardPopup)
        for (popup, length) in resumeRewindPopups {
            select(PlaybackResumeRewind.embedded.choices(length).firstIndex(of: settings.resumeRewindSeconds(length)), in: popup)
        }
        let rates = PlaybackRate.menuRates(selected: settings.playbackRate)
        audioRatePopup.removeAllItems()
        audioRatePopup.addItems(withTitles: rates.map(\.label))
        audioRatePopup.selectItem(withTitle: settings.playbackRate.label)
        remoteButtonsControl.selectedSegment = RemoteButtonMode.allCases.firstIndex(of: settings.remoteButtonMode) ?? 0
        statusLabel.stringValue = embeddedRuntimeStatusLabel
        let usage = StorageUsageScanner.current()
        storageLabel.stringValue = formatStorage(usage.totalBytes)
        storageTotalLabel.stringValue = formatStorage(usage.totalBytes)
        offlineAudioLabel.stringValue = formatStorage(usage.offlineAudioBytes)
        ttsCacheLabel.stringValue = formatStorage(usage.ttsCacheBytes)
    }

    private var embeddedRuntimeStatusLabel: String {
        L10n.string("settings.embeddedRuntime.ready")
    }

    private func formatStorage(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: max(0, bytes), countStyle: .file)
    }

    private func select(_ index: Int?, in popup: NSPopUpButton) {
        guard let index, index < popup.numberOfItems else { return }
        popup.selectItem(at: index)
    }

    @objc private func refreshStorage() { refresh() }

    @objc private func openProject() {
        guard let url = URL(string: "https://github.com/pietro1704/Epub-to-Mp3") else { return }
        NSWorkspace.shared.open(url)
    }

    @objc private func clearTemporaryAudio() {
        guard !isClearingDownloads, let window = view.window, window.attachedSheet == nil else { return }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = L10n.string("settings.clearTemporaryAudioConfirmTitle")
        alert.informativeText = L10n.string("settings.clearTemporaryAudioConfirmMessage")
        alert.addButton(withTitle: L10n.string("settings.clearCacheConfirmButton"))
        alert.addButton(withTitle: L10n.string("common.cancel"))
        alert.beginSheetModal(for: window) { [weak self] response in
            guard response == .alertFirstButtonReturn, let self else { return }
            self.performTemporaryAudioRemoval()
        }
    }

    private func performTemporaryAudioRemoval() {
        guard !isClearingDownloads else { return }
        isClearingDownloads = true
        Task { [weak self] in
            guard let self else { return }
            defer {
                isClearingDownloads = false
                refresh()
            }
            do {
                try await clearTemporaryAudioOperation()
            } catch {
                let message = AppErrorReporter.message(error, context: "Temporary audio removal")
                guard let window = view.window else { return }
                let alert = NSAlert()
                alert.alertStyle = .warning
                alert.messageText = L10n.string("settings.storageRemovalFailedTitle")
                alert.informativeText = L10n.string("settings.storageRemovalFailedMessage") + "\n\n" + message
                alert.addButton(withTitle: L10n.string("library.ok"))
                alert.beginSheetModal(for: window, completionHandler: nil)
            }
        }
    }

    @objc private func exportPerformanceDiagnostics() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "performance-diagnostics.json"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task { @MainActor in
            do {
                _ = try await LatencyObservationStore.shared.writeDiagnosticExport(to: url)
            } catch {
                let alert = NSAlert()
                alert.messageText = L10n.string("settings.exportPerformanceDiagnostics")
                AppErrorReporter.message(error, context: "Diagnostics export")
                alert.informativeText = L10n.string("settings.exportPerformanceDiagnosticsError")
                alert.addButton(withTitle: L10n.string("common.ok"))
                alert.runModal()
            }
        }
    }

    @objc private func clearDownloads() {
        guard !isClearingDownloads, let window = view.window, window.attachedSheet == nil else { return }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = L10n.string("settings.clearAllDownloadsConfirmTitle")
        alert.informativeText = L10n.string("settings.clearAllDownloadsConfirmMessage")
        alert.addButton(withTitle: L10n.string("settings.clearAllDownloads"))
        alert.addButton(withTitle: L10n.string("common.cancel"))
        alert.beginSheetModal(for: window) { [weak self] response in
            guard response == .alertFirstButtonReturn, let self else { return }
            self.performDownloadRemoval()
        }
    }

    private func performDownloadRemoval() {
        guard !isClearingDownloads else { return }
        isClearingDownloads = true
        Task { [weak self] in
            guard let self else { return }
            defer {
                isClearingDownloads = false
                refresh()
            }
            do {
                try await clearDownloadsOperation()
                for var book in library.books where book.cachedOffline {
                    book.cachedOffline = false
                    library.update(book)
                }
            } catch {
                let message = AppErrorReporter.message(error, context: "Download removal")
                guard let window = view.window else { return }
                let alert = NSAlert()
                alert.alertStyle = .warning
                alert.messageText = L10n.string("settings.storageRemovalFailedTitle")
                alert.informativeText = L10n.string("settings.storageRemovalFailedMessage")
                    + "\n\n" + message
                alert.addButton(withTitle: L10n.string("library.ok"))
                alert.beginSheetModal(for: window, completionHandler: nil)
            }
        }
    }
}
#endif
