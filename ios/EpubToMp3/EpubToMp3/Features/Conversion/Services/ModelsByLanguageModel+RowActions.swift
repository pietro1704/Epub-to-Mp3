import Foundation

/// What a voice row offers on Mac, iPhone and iPad; the screens only draw it.
extension ModelsByLanguageModel {
    enum RowAction: Equatable {
        case cancelDownload, preview, useAutomatic, remove, revokeTerms

        var isDestructive: Bool { self == .cancelDownload || self == .remove || self == .revokeTerms }
    }

    /// `onlineSamples` is the Mac's deliberate sample of online (Edge) voices, shown even before the
    /// consent; the iPhone does not offer it and a ready online row has no menu there.
    func actions(for row: ModelsByLanguageViewState.Row, in language: String,
                 onlineSamples: Bool = false) -> [RowAction] {
        var result: [RowAction] = []
        if progress[row.id] != nil { result.append(.cancelDownload) }
        let offersMenu = onlineSamples || !row.selection.isEdge
        if offersMenu, row.availability == .ready || (row.selection.isEdge && row.availability == .needsConsent) {
            result.append(.preview)
        }
        if offersMenu, row.availability == .ready {
            if row.isChosen { result.append(.useAutomatic) }
            if row.selection.engine == TtsSelection.piperEngine { result.append(.remove) }
        }
        if let entry = entry(forRow: row, in: language), entry.licence.requiresAcceptance,
           isTermsAccepted(for: entry) {
            result.append(.revokeTerms)
        }
        return result
    }

    func title(of action: RowAction, in language: String) -> String {
        switch action {
        case .cancelDownload: return L10n.string("settings.modelInstall.cancel")
        case .preview: return libraryState(for: language).actionTitle(for: .preview)
        case .useAutomatic: return L10n.string("models.action.useAutomatic")
        case .remove: return libraryState(for: language).actionTitle(for: .remove)
        case .revokeTerms: return libraryState(for: language).actionTitle(for: .revokeTerms)
        }
    }

    /// A tap on the row. True when the screen must explain the online-voice consent.
    func activate(_ row: ModelsByLanguageViewState.Row, in language: String) -> Bool {
        switch row.availability {
        case .ready:
            if row.isChosen { clearChoice(in: language) }
            else if row.isExplicitOnly { Task { await chooseExplicit(row, in: language) } }
            else { choose(row, in: language) }
        case .downloadable:
            Task { await download(row, in: language) }
        case .needsConsent: return true
        case .unavailable: break
        }
        return false
    }

    /// Read at play time: online samples go out only while the consent is on.
    func previewNeedsConsent(_ row: ModelsByLanguageViewState.Row) -> Bool {
        row.selection.isEdge && !allowOnlineFallback
    }
}
