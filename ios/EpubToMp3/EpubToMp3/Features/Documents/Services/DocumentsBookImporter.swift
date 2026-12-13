import Foundation

/// Imports books placed in the app's Documents directory through Finder file
/// sharing. Source files stay in Documents; `LibraryStore` creates its own
/// durable copy in Application Support.
enum DocumentsBookImporter {
    private static let processedKey = "documents-book-importer.processed.v1"

    private struct PendingFile: Sendable {
        let url: URL
        let stamp: Double
    }

    @MainActor
    static func importPendingAsync(
        into library: LibraryStore, fileManager: FileManager = .default,
        defaults: UserDefaults = .standard
    ) async -> [SharedContainerImporter.ImportOutcome] {
        let resources = LibraryStore.ImportResources(fileManager: fileManager, defaults: defaults)
        guard let documents = try? await LibraryImportExecutor.perform({
            try resources.fileManager.url(for: .documentDirectory, in: .userDomainMask,
                                appropriateFor: nil, create: true)
        }) else { return [] }
        return await importPendingAsync(in: documents, into: library,
                                        fileManager: fileManager, defaults: defaults)
    }

    @MainActor
    static func importPendingAsync(
        in directory: URL, into library: LibraryStore, fileManager: FileManager = .default,
        defaults: UserDefaults = .standard
    ) async -> [SharedContainerImporter.ImportOutcome] {
        let resources = LibraryStore.ImportResources(fileManager: fileManager, defaults: defaults)
        let pending: [PendingFile] = (try? await LibraryImportExecutor.perform {
            let processed = processedStamps(resources.defaults)
            return SharedContainerImporter.pendingFiles(in: directory, fileManager: resources.fileManager)
                .map { PendingFile(url: $0, stamp: modificationStamp(for: $0)) }
                .filter { processed[$0.url.lastPathComponent] != $0.stamp }
        }) ?? []
        let results = await library.importBooks(from: pending.map(\.url))
        let stamps = Dictionary(uniqueKeysWithValues: pending.map { ($0.url.lastPathComponent, $0.stamp) })
        let successful = results.filter { $0.book != nil }.map(\.url)
        _ = try? await LibraryImportExecutor.perform {
            var processed = processedStamps(resources.defaults)
            for url in successful { processed[url.lastPathComponent] = stamps[url.lastPathComponent] }
            resources.defaults?.set(processed, forKey: processedKey)
        }
        return results.map { .init(url: $0.url, importedBookID: $0.book?.id, error: $0.error) }
    }

    @discardableResult
    static func importPending(
        into library: LibraryStore,
        fileManager: FileManager = .default,
        defaults: UserDefaults = .standard
    ) -> [SharedContainerImporter.ImportOutcome] {
        guard let documents = try? fileManager.url(
            for: .documentDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        ) else {
            return []
        }
        return importPending(
            in: documents,
            into: library,
            fileManager: fileManager,
            defaults: defaults
        )
    }

    /// Test seam for a non-sandbox Documents directory.
    @discardableResult
    static func importPending(
        in directory: URL,
        into library: LibraryStore,
        fileManager: FileManager = .default,
        defaults: UserDefaults = .standard
    ) -> [SharedContainerImporter.ImportOutcome] {
        var processed = processedStamps(defaults)
        var outcomes: [SharedContainerImporter.ImportOutcome] = []

        for url in SharedContainerImporter.pendingFiles(in: directory, fileManager: fileManager) {
            let stamp = modificationStamp(for: url)
            guard processed[url.lastPathComponent] != stamp else { continue }
            do {
                let book = try library.importBook(from: url)
                outcomes.append(.init(url: url, importedBookID: book.id, error: nil))
                processed[url.lastPathComponent] = stamp
            } catch {
                outcomes.append(.init(url: url, importedBookID: nil, error: error.localizedDescription))
            }
        }
        defaults.set(processed, forKey: processedKey)
        return outcomes
    }

    /// Keyed by file name: iOS changes the container path on every install. Keys saved as full paths still count.
    private nonisolated static func processedStamps(_ defaults: UserDefaults?) -> [String: Double] {
        let saved = defaults?.dictionary(forKey: processedKey) as? [String: Double] ?? [:]
        return Dictionary(saved.map { (($0.key as NSString).lastPathComponent, $0.value) }, uniquingKeysWith: max)
    }

    private static func modificationStamp(for url: URL) -> Double {
        (try? url.resourceValues(forKeys: [.contentModificationDateKey])
            .contentModificationDate?.timeIntervalSinceReferenceDate) ?? 0
    }
}
