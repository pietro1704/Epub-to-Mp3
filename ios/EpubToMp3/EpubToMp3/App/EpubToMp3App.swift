import Combine
import Foundation

#if os(macOS)
import AppKit
#else
import AVFoundation
import UIKit
#endif

#if os(macOS)
private typealias PlatformApplicationDelegate = NSApplicationDelegate
#else
private typealias PlatformApplicationDelegate = UIApplicationDelegate
#endif

@MainActor
final class EpubToMp3App: NSObject, PlatformApplicationDelegate {
    let settings = AppSettings(defaults: SettingsDefaultsSource.resolve())
    let library: LibraryStore
    let player: AudioPlayer
    let playerPresentation = PlayerPresentation()
    let bookmarkStore = BookmarkStore()

    private let sessionDefaults: UserDefaults
    private var incomingBookRequestID = UUID()
    /// Tells the user that a document opened from outside the app was rejected.
    lazy var presentIncomingImportError: (Error) -> Void = { [weak self] in self?.showImportError($0) }
    private var libraryImportTask: Task<Void, Never>?
    private var conversionResumeTask: Task<Void, Never>?
    private var playbackRecency: AnyCancellable?
    private var keepScreenOnSetting: AnyCancellable?
#if os(iOS)
    private var libraryPersistenceWindow: UIBackgroundTaskIdentifier = .invalid
    private var libraryPersistenceGeneration: UUID?

    var libraryPersistenceBackgroundState: (generation: UUID, identifier: UIBackgroundTaskIdentifier)? {
        guard let generation = libraryPersistenceGeneration else { return nil }
        return (generation, libraryPersistenceWindow)
    }
#endif

    override init() {
        library = AppStartupTiming.shared.measure(.libraryStoreCreation) { LibraryStore() }
        sessionDefaults = .standard
        player = AudioPlayer(location: .standard)
        super.init()
        // One-shot and idempotent; it removes only values of removed features.
        LegacyPreferenceCleanup.runIfNeeded(standard: .standard,
                                            appGroup: UserDefaults(suiteName: LibraryStore.appGroupID))
#if os(iOS)
        library.installUITestFixtureIfRequested()
        DevelopmentSeedBook.install(into: library)
        UITestPlaybackFixture.installIfRequested(library: library, player: player)
        UITestQueueFixture.installIfRequested()
#if DEBUG
        UITestStateProbe.installIfRequested(settings: settings)
#endif
#endif
        observePlaybackRecency()
        provideConverterChapterMaps()
        ApplicationWidgetIntents.registerObserver()
    }

    /// Injected storage bypasses launch fixtures and isolates incoming navigation.
    init(library: LibraryStore, sessionDefaults: UserDefaults = .standard, player: AudioPlayer? = nil) {
        self.library = library
        self.sessionDefaults = sessionDefaults
        self.player = player ?? AudioPlayer(location: ReaderLocation(defaults: sessionDefaults))
        super.init()
        observePlaybackRecency()
        provideConverterChapterMaps()
    }

    private func provideConverterChapterMaps() {
        player.playbackClock.audioOutput.converterChapterMap = { [weak library] bookID in
            await library?.converterChapterMap(bookID: bookID)
        }
    }

    private func observePlaybackRecency() {
        keepScreenOnSetting = settings.$keepScreenOn.sink { KeepScreenOn.shared.enabled = $0 }
        let audioBooks = player.playbackClock.audioOutput.$position.map { $0?.bookID }.removeDuplicates()
        let speechBooks = player.speechOutput.$spokenWord.map { $0?.bookID }.removeDuplicates()
        playbackRecency = Publishers.Merge(audioBooks, speechBooks)
            .compactMap { $0 }
            .sink { [weak self] bookID in self?.library.recordPlayback(of: bookID) }
    }

#if os(macOS)
    convenience init(library: LibraryStore, sessionDefaults: UserDefaults, rootController: MacAppKitRootController) {
        self.init(library: library, sessionDefaults: sessionDefaults)
        self.rootController = rootController
    }

    // AppKit uses the explicit main.swift bootstrap. Retain the delegate before
    // entering the application loop so it remains alive for the full session.
    private static var macOSDelegate: EpubToMp3App?

    static func runApp() {
        let application = NSApplication.shared
        MacApplicationWindowSetup.applyWindowingPolicy()
        let delegate = AppStartupTiming.shared.measure(.macDelegateCreation) { EpubToMp3App() }
        macOSDelegate = delegate
        application.setActivationPolicy(.regular)
        application.delegate = delegate
        application.mainMenu = MacApplicationMenu.make(target: delegate)
        delegate.configureMainWindowIfNeeded()
        application.finishLaunching()
        application.run()
    }

    private var window: NSWindow?
    private var rootController: MacAppKitRootController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        DeviceLog.start()
        _ = SpeechModelLibraryClient.shared
        Task {
            await SpeechModelLibraryClient.shared.reconnectPendingTransfers()
            FirstLaunchVoices.startAtLaunch()
        }
        DispatchQueue.global(qos: .utility).async { try? BookBackupExclusion.excludeHeavyStorage(BookBackupExclusion.heavyDirectories()) }
        configureMainWindowIfNeeded()
    }

#if os(macOS)
    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
        true
    }

    func applicationShouldSaveSecureApplicationState(_ app: NSApplication) -> Bool {
        false
    }

    func applicationShouldRestoreSecureApplicationState(_ app: NSApplication) -> Bool {
        false
    }
#endif

    private func configureMainWindowIfNeeded() {
        guard window == nil else { return }
        let setup = MacApplicationWindowSetup.make(settings: settings, library: library, player: player,
            bookmarkStore: bookmarkStore, playerPresentation: playerPresentation)
        rootController = setup.root
        window = setup.window
        NSApplication.shared.activate(ignoringOtherApps: true)
        activateRuntime()
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls { handleIncomingURL(url) }
        // After Cmd+W the book opens in the same window; ordering it in does
        // not activate the app, so a background open stays in the background.
        if let window, !window.isVisible { window.orderFront(nil) }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        MacApplicationWindowSetup.handleReopen(window)
    }

    /// Menu commands act on the single window, so show it again if Cmd+W hid it.
    private func showMainWindowIfHidden() {
        guard let window, !window.isVisible || window.isMiniaturized else { return }
        MacApplicationWindowSetup.reopen(window)
    }

    @objc func importBooks(_ sender: Any?) {
        showMainWindowIfHidden()
        rootController?.importBooks(sender)
    }

    @objc func toggleNavigationSidebar(_ sender: Any?) {
        showMainWindowIfHidden()
        rootController?.toggleNavigationSidebar(sender)
    }

    @objc func showSettings(_ sender: Any?) {
        showMainWindowIfHidden()
        rootController?.showSettings(sender)
    }

    @objc func focusLibrarySearch(_ sender: Any?) {
        showMainWindowIfHidden()
        rootController?.focusLibrarySearch(sender)
    }

#else
    var window: UIWindow?
    /// Keeps local synthesis under the OS background CPU limit (see `BackgroundSynthesisPacing`).
    private let backgroundPacing = BackgroundSynthesisPacing()

    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        DeviceLog.start()
        ConversionLiveActivitySession.dismissOrphans()
        SystemConversionBackgroundPlatform.registerLaunchHandlers()
        backgroundPacing.start()
        _ = SpeechModelLibraryClient.shared
        Task {
            await SpeechModelLibraryClient.shared.reconnectPendingTransfers()
            FirstLaunchVoices.startAtLaunch()
        }
        DispatchQueue.global(qos: .utility).async { try? BookBackupExclusion.excludeHeavyStorage(BookBackupExclusion.heavyDirectories()) }
        library.installUITestFixtureIfRequested()
        if ProcessInfo.processInfo.arguments.contains("-uiTestResetReaderPosition") {
            ReaderProgressStore.clearAll()
        }
        if ProcessInfo.processInfo.arguments.contains("-uiTestResetActiveReader") {
            player.location.setReadingBook(nil)
        }
        if ProcessInfo.processInfo.arguments.contains("-uiTestFixture") {
            // Each UI test must start at the deterministic library surface;
            // otherwise a previous reader or full-player presentation wins at launch.
            player.location.setReadingBook(nil)
            playerPresentation.dismissFullPlayer()
        }
        // The scene manifest always declares IOSSceneDelegate. It is the sole
        // owner of the visible window; creating a fallback UIWindow here races
        // the scene connection and unbalances root appearance transitions.
        return true
    }

    func application(
        _ application: UIApplication,
        handleEventsForBackgroundURLSession identifier: String,
        completionHandler: @escaping () -> Void
    ) {
        guard identifier == SpeechModelBackgroundTransfer.backgroundSessionIdentifier else {
            completionHandler()
            return
        }
        _ = SpeechModelLibraryClient.shared
        SpeechModelBackgroundTransfer.shared.reconnectBackgroundSession(
            completionHandler: completionHandler
        )
        Task { await SpeechModelLibraryClient.shared.reconnectPendingTransfers() }
    }

    func makeIOSRootController() -> IOSRootContainerController {
        IOSRootContainerController(
            settings: settings,
            library: library,
            player: player,
            playerPresentation: playerPresentation,
            bookmarkStore: bookmarkStore
        )
    }

    func application(
        _ application: UIApplication,
        configurationForConnecting connectingSceneSession: UISceneSession,
        options: UIScene.ConnectionOptions
    ) -> UISceneConfiguration {
        let isCarPlay = connectingSceneSession.role == .carTemplateApplication
        let configuration = UISceneConfiguration(
            name: isCarPlay ? "CarPlay" : "Default Configuration",
            sessionRole: connectingSceneSession.role
        )
        if isCarPlay {
            configuration.delegateClass = CarPlaySceneDelegate.self
        }
        return configuration
    }

    func application(_ app: UIApplication, open url: URL, options: [UIApplication.OpenURLOptionsKey: Any] = [:]) -> Bool {
        handleIncomingURL(url)
        return true
    }

    func applicationDidBecomeActive(_ application: UIApplication) {
        activateRuntimeForScene()
    }

    func applicationDidEnterBackground(_ application: UIApplication) {
        deactivateRuntimeForScene()
    }

    func activateRuntimeForScene() {
        activateRuntime()
        player.resumeAfterBackgroundAudioInterruption(enabled: settings.resumePlaybackAfterInterruption)
    }

    func deactivateRuntimeForScene() {
        DeviceLog.log("app", "background")
        DeviceLog.flush()
        player.services.system.deferInterruptedPlaybackUntilForeground()
        deactivateRuntime()
        guard libraryPersistenceWindow == .invalid else { return }
        let generation = UUID()
        libraryPersistenceGeneration = generation
        libraryPersistenceWindow = UIApplication.shared.beginBackgroundTask(withName: "Persist library") { [weak self] in
            Task { @MainActor [weak self] in self?.endLibraryPersistenceWindow(generation: generation) }
        }
        Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.endLibraryPersistenceWindow(generation: generation) }
            do { try await self.library.flushPersistence() }
            catch { NSLog("Library background persistence failed: %@", error.localizedDescription) }
        }
    }

    func endLibraryPersistenceWindow(generation: UUID) {
        guard libraryPersistenceGeneration == generation else { return }
        let window = libraryPersistenceWindow
        libraryPersistenceWindow = .invalid
        libraryPersistenceGeneration = nil
        if window != .invalid { UIApplication.shared.endBackgroundTask(window) }
    }
#endif

#if os(macOS)
    func applicationDidResignActive(_ notification: Notification) {
        KeepScreenOn.shared.foreground = false
        DeviceLog.flush()
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        activateRuntime()
    }

    func applicationWillTerminate(_ notification: Notification) {
        DeviceLog.flush()
        player.persistResumePoint(force: true)
        do { try library.flushPersistenceSync() }
        catch { NSLog("Library termination persistence failed: %@", error.localizedDescription) }
    }
#else
    func applicationWillTerminate(_ application: UIApplication) {
        DeviceLog.flush()
        player.persistResumePoint(force: true)
        do { try library.flushPersistenceSync() }
        catch { NSLog("Library termination persistence failed: %@", error.localizedDescription) }
    }
#endif

    private func activateRuntime() {
        AppStartupTiming.shared.measure(.runtimeActivation) {
            ApplicationWidgetIntents.bind(player: player)
            importPendingLibraryBooks()
            drainPendingIntent()
            ApplicationWidgetIntents.drainPending(player: player)
            AppStartupTiming.shared.measure(.widgetReloadRequest) { WidgetDataSync.reloadAll() }
            KeepScreenOn.shared.foreground = true
            ConversionBackgroundContinuation.shared.appBecameActive()
            guard !Self.isRunningUnderXCTest() else { return }
            resumeInterruptedConversions()
            Self.pruneLibraryOrphans(library: library, bookmarkStore: bookmarkStore)
            // Once per launch, after the library is known; idempotent across launches.
            LegacyAudioMigrationSession.shared.startIfNeeded(books: LegacyAudioMigrationSession.books(in: library))
        }
    }

    /// A conversion the system ended with the process was never cancelled by the user: continue it from its checkpoint.
    private func resumeInterruptedConversions() {
        guard conversionResumeTask == nil else { return }
        let library = self.library
        let resumer = InterruptedConversionResumer { bookID, options in
            try? await CancelledConversionResume.convert(bookID: bookID, options: options, library: library)
        }
        conversionResumeTask = Task { await resumer.resumeOnce() }
    }

    private func deactivateRuntime() {
        KeepScreenOn.shared.foreground = false
        player.persistResumePoint(force: true)
    }

    private func importPendingLibraryBooks() {
#if os(iOS)
        guard libraryImportTask == nil else { return }
        libraryImportTask = Task { [weak self] in
            guard let self else { return }
            defer { self.libraryImportTask = nil }
            let shared = await SharedContainerImporter.drainAsync(into: self.library)
            for outcome in shared {
                if let error = outcome.error {
                    print("[ShareInbox] failed \(outcome.url.lastPathComponent): \(error)")
                }
            }
            let documents = await DocumentsBookImporter.importPendingAsync(into: self.library)
            for outcome in documents where outcome.error != nil {
                print("[DocumentsImport] failed \(outcome.url.lastPathComponent): \(outcome.error!)")
            }
        }
#endif
    }

    /// Returns the file import task so callers can await or cancel that request.
    @discardableResult
    func handleIncomingURL(_ url: URL) -> Task<Void, Never>? {
        if url.isFileURL {
            let request = UUID()
            incomingBookRequestID = request
            // Capture before scheduling: another selection may happen before
            // the import task starts as well as while its file copy is running.
            let originalSelection = player.location.readingBookID
            return Task { [weak self] in
                guard let self, !Task.isCancelled else { return }
                let book: BookEntity
                do { book = try await library.importBookAsync(from: url) }
                catch {
                    if !Task.isCancelled { presentIncomingImportError(error) }
                    return
                }
                guard !Task.isCancelled, incomingBookRequestID == request,
                      player.location.readingBookID == originalSelection,
                      library.books.contains(where: { $0.id == book.id }) else { return }
                // A superseded request still imports durably; only navigation
                // depends on the reader and incoming request remaining current.
                player.location.setReadingBook(book.id)
#if os(macOS)
                rootController?.showReader(bookID: book.id)
#endif
            }
        }
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let bookID = components.queryItems?.first(where: { $0.name == "bookId" })?.value,
              library.books.contains(where: { $0.id == bookID }) else { return nil }
        incomingBookRequestID = UUID()
        player.location.setReadingBook(bookID)
        if components.host == "player" {
            PlaybackBindingStore.setCurrentlyPlaying(bookID: bookID, chapterIndex: 0, defaults: sessionDefaults)
            playerPresentation.showFullPlayer()
        }
        return nil
    }

    private func showImportError(_ error: Error) {
#if os(macOS)
        MacLibraryViewController.presentImportError(error)
#else
        var top = window?.rootViewController
        while let presented = top?.presentedViewController, !presented.isBeingDismissed { top = presented }
        top?.present(LibraryScreenController.importErrorAlert(error), animated: true)
#endif
    }

    private func drainPendingIntent() {
        guard let bookID = UserDefaults.standard.string(forKey: "intent.pendingBookId") else { return }
        UserDefaults.standard.removeObject(forKey: "intent.pendingBookId")
        openBookById(bookID)
    }

    private func openBookById(_ bookID: String) {
        guard library.books.contains(where: { $0.id == bookID }) else { return }
        player.location.setReadingBook(bookID)
    }

    /// A failed catalog is unknown membership, never an empty library. The
    /// explicit stores/pruner also let native tests use isolated persisted data.
    static func pruneLibraryOrphans(
        library: LibraryStore,
        bookmarkStore: BookmarkStore,
        pruneFulltext: (Set<String>) -> Int = { LocalFulltextCache.pruneOrphans(validBookIds: $0) }
    ) {
        // An isolated launch has a throwaway index, while iOS keeps the real book files.
        guard !AppIsolation.isActive, library.hasLoadedSuccessfully else { return }
        let validBookIDs = Set(library.books.map(\.id))
        AppStartupTiming.shared.measure(.bookmarksPrune) {
            _ = bookmarkStore.pruneOrphans(validBookIds: validBookIDs)
        }
        AppStartupTiming.shared.measure(.fulltextPrune) {
            _ = pruneFulltext(validBookIDs)
        }
    }

    nonisolated static func isRunningUnderXCTest(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        classLookup: (String) -> AnyClass? = NSClassFromString
    ) -> Bool {
        ApplicationSupportRoot.isRunningUnderXCTest(environment: environment, classLookup: classLookup)
    }
}

extension CancelledConversionResume {
    /// Converts a library book and records the job on it.
    static func convert(bookID: String, options: ConversionOptions, library: LibraryStore) async throws {
        let file = try await library.openBookFileAsync(id: bookID, markingRead: false)
        let accessing = file.startAccessingSecurityScopedResource()
        defer { if accessing { file.stopAccessingSecurityScopedResource() } }
        let result = try await RustConversionCoordinator().convert(
            bookURL: file, jobID: UUID().uuidString, options: options)
        library.recordConversion(jobId: result.jobID, for: bookID)
    }
}
