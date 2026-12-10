#if os(iOS)
import UIKit
import UniformTypeIdentifiers

extension ConvertScreenController {
    func fileCell(for indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "Cell", for: indexPath)
        var content = cell.defaultContentConfiguration()
        if indexPath.row == 0 {
            content.text = L10n.string("convert.selected")
            if let file = viewModel.selectedFile {
                content.secondaryText = "\(file.lastPathComponent)\n\(file.path)"
            } else {
                content.secondaryText = L10n.string("convert.noFilePicked")
            }
            content.secondaryTextProperties.numberOfLines = 2
            cell.selectionStyle = .none
        } else {
            content.text = viewModel.selectedFile == nil
                ? L10n.string("convert.pickFile")
                : L10n.string("convert.changeFile")
            content.image = UIImage(systemName: "doc.badge.plus")
            cell.accessoryType = .disclosureIndicator
        }
        cell.contentConfiguration = content
        cell.accessibilityLabel = content.text
        cell.accessibilityValue = content.secondaryText
        if indexPath.row == 1 { cell.accessibilityHint = L10n.string("convert.chooseFileHint") }
        return cell
    }

    func engineCell(for indexPath: IndexPath) -> UITableViewCell {
        if indexPath.row == 0 {
            let cell = tableView.dequeueReusableCell(withIdentifier: "Cell", for: indexPath)
            var content = cell.defaultContentConfiguration()
            content.text = L10n.string("settings.audioEngineChoice")
            content.secondaryText = viewModel.usesPreferences ? L10n.string("convert.usePreferences") : TtsSelection.displayName(forEngine: viewModel.engine)
            cell.accessibilityIdentifier = "convert.tts.primary"
            cell.accessibilityValue = content.secondaryText
            cell.contentConfiguration = content
            cell.accessoryType = .disclosureIndicator
            cell.selectionStyle = .default
            return cell
        }
        if indexPath.row == 3 {
            let cell = tableView.dequeueReusableCell(withIdentifier: "Switch", for: indexPath) as! IOSSwitchCell
            let canSelectSecondary = !viewModel.usesPreferences && viewModel.distinctManualSecondary != nil
            cell.configure(title: L10n.string("convert.allowSecondary"), subtitle: L10n.string("convert.allowSecondaryDescription"), isOn: viewModel.usesPreferences ? viewModel.inheritedPreferences?.secondary != nil : canSelectSecondary && viewModel.allowSecondary, accessibilityIdentifier: "convert.tts.useSecondary")
            cell.isUserInteractionEnabled = canSelectSecondary
            cell.toggleSwitch.isEnabled = canSelectSecondary
            cell.onValueChanged = { [weak self] in self?.viewModel.allowSecondary = $0 }
            return cell
        }

        let cell = tableView.dequeueReusableCell(withIdentifier: "TextField", for: indexPath) as! IOSInlineTextFieldCell
        if indexPath.row == 1 {
            cell.configure(
                title: L10n.string("convert.voiceOptional"),
                value: viewModel.voice,
                placeholder: L10n.string("convert.voiceOptional")
            )
            cell.onTextChanged = { [weak self] text in
                guard let self else { return }
                if self.viewModel.usesPreferences {
                    self.viewModel.engine = self.viewModel.inheritedPreferences?.primary.engine ?? self.settings.primaryEngine
                    self.viewModel.allowSecondary = false
                }
                self.viewModel.voice = text
                self.viewModel.usesPreferences = false
                self.tableView.reloadRows(at: [IndexPath(row: 0, section: Section.engine.rawValue),
                                              IndexPath(row: 3, section: Section.engine.rawValue)], with: .none)
            }
        } else {
            cell.configure(
                title: L10n.string("convert.languageOptional"),
                value: viewModel.language,
                placeholder: L10n.string("convert.languageOptional"),
                keyboardType: .alphabet,
                autocapitalization: .none
            )
            cell.onTextChanged = { [weak self] text in self?.viewModel.language = text }
        }
        return cell
    }

    func chaptersCell() -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "TextField", for: IndexPath(row: 0, section: 0)) as! IOSInlineTextFieldCell
        cell.configure(
            title: L10n.string("convert.chapterRangeOptional"),
            value: viewModel.chapters,
            placeholder: L10n.string("convert.chapterRangeHelp"),
            keyboardType: .numbersAndPunctuation,
            autocapitalization: .none
        )
        cell.onTextChanged = { [weak self] text in self?.viewModel.chapters = text }
        return cell
    }

    /// Clear cache, force reprocess, then the silence-trim picker. Synthesis speed has no switch:
    /// Rust always runs at full performance.
    static let silenceTrimFlagRow = 2

    func flagCell(for indexPath: IndexPath) -> UITableViewCell {
        if indexPath.row == Self.silenceTrimFlagRow {
            let cell = tableView.dequeueReusableCell(withIdentifier: "SilenceTrim", for: indexPath)
            SilenceTrimControl.configure(cell, level: viewModel.silenceTrim,
                                         accessibilityIdentifier: "convert.silenceTrim")
            return cell
        }
        let cell = tableView.dequeueReusableCell(withIdentifier: "Switch", for: indexPath) as! IOSSwitchCell
        switch indexPath.row {
        case 0:
            cell.configure(title: L10n.string("convert.clearCache"), isOn: viewModel.clearCache)
            cell.onValueChanged = { [weak self] isOn in self?.viewModel.clearCache = isOn }
        default:
            cell.configure(title: L10n.string("convert.forceReprocess"), isOn: viewModel.forceReprocess)
            cell.onValueChanged = { [weak self] isOn in self?.viewModel.forceReprocess = isOn }
        }
        return cell
    }

    enum ResultRow {
        case completed, open, addToLibrary, export, delivery, error
    }

    var resultRows: [ResultRow] {
        var rows: [ResultRow] = []
        if viewModel.submittedJobId != nil {
            rows += [.completed, .open]
            if delivery.canAddToLibrary(library: library) { rows.append(.addToLibrary) }
            if delivery.isReady { rows.append(.export) }
            if delivery.message != nil { rows.append(.delivery) }
        }
        if viewModel.error != nil { rows.append(.error) }
        return rows
    }

    func resultCell(for indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "Cell", for: indexPath)
        cell.accessoryView = nil
        cell.accessoryType = .none
        cell.accessibilityIdentifier = nil
        cell.accessibilityLabel = nil
        cell.accessibilityHint = nil
        cell.accessibilityTraits = .staticText
        cell.selectionStyle = .none
        var content = cell.defaultContentConfiguration()
        guard resultRows.indices.contains(indexPath.row) else { return cell }
        func button(_ key: String, symbol: String, identifier: String, enabled: Bool) {
            content.text = L10n.string(key)
            content.image = UIImage(systemName: symbol)
            content.textProperties.color = enabled ? .label : .secondaryLabel
            cell.selectionStyle = enabled ? .default : .none
            cell.accessibilityTraits = enabled ? .button : [.button, .notEnabled]
            cell.accessibilityIdentifier = identifier
        }
        switch resultRows[indexPath.row] {
        case .completed:
            content.text = L10n.string("convert.completed")
            content.image = UIImage(systemName: "checkmark.seal.fill")
        case .open:
            content.text = L10n.string("convert.openResult")
            content.image = UIImage(systemName: "arrow.right.circle")
            cell.accessoryType = .disclosureIndicator
            cell.selectionStyle = .default
            cell.accessibilityTraits = .button
        case .addToLibrary:
            button("convert.addToLibrary", symbol: "books.vertical",
                   identifier: "convert.addToLibrary", enabled: !delivery.isBusy)
        case .export:
            let hasAudio = delivery.audiobook(library: library) != nil
            button("convert.export", symbol: "square.and.arrow.up",
                   identifier: "convert.export", enabled: hasAudio && !delivery.isBusy)
            content.secondaryText = hasAudio ? nil : L10n.string("convert.export.needsPiper")
        case .delivery:
            content.text = delivery.message
            content.textProperties.numberOfLines = 0
            cell.accessibilityIdentifier = "convert.delivery"
        case .error:
            content.text = viewModel.error
            content.image = UIImage(systemName: "exclamationmark.triangle")
            content.imageProperties.tintColor = .systemRed
        }
        cell.contentConfiguration = content
        return cell
    }

    enum ActionRow { case submit, cancel, addToQueue }

    func actionRow(at row: Int) -> ActionRow {
        switch (row, viewModel.isSubmitting) {
        case (0, _): return .submit
        case (1, true): return .cancel
        default: return .addToQueue
        }
    }

    func actionCell(for indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "Cell", for: indexPath)
        var content = cell.defaultContentConfiguration()
        cell.accessoryView = nil
        if actionRow(at: indexPath.row) == .addToQueue {
            let enabled = viewModel.selectedFile != nil
            content.text = L10n.string("convert.addToQueue")
            content.image = UIImage(systemName: "text.badge.plus")
            content.textProperties.color = enabled ? view.tintColor : .secondaryLabel
            cell.contentConfiguration = content
            cell.accessibilityIdentifier = "convert.addToQueue"
            cell.accessibilityLabel = content.text
            cell.accessibilityHint = L10n.string("convert.addToQueueHint")
            cell.accessibilityTraits = enabled ? .button : [.button, .notEnabled]
            cell.selectionStyle = enabled ? .default : .none
            return cell
        }
        if actionRow(at: indexPath.row) == .cancel {
            let canCancel = viewModel.isSubmitting && viewModel.session.phase != .cancelling
            content.text = L10n.string("convert.cancel")
            content.textProperties.color = canCancel ? view.tintColor : .secondaryLabel
            cell.contentConfiguration = content
            cell.accessibilityIdentifier = "convert.cancel"
            cell.accessibilityLabel = content.text
            cell.accessibilityHint = nil
            cell.accessibilityTraits = canCancel ? .button : [.button, .notEnabled]
            cell.selectionStyle = canCancel ? .default : .none
            return cell
        }
        content.text = ManualConversionPresentation.title(for: viewModel.session)
        content.secondaryText = ManualConversionPresentation.detail(for: viewModel.session)
        content.textProperties.alignment = .center
        content.textProperties.color = viewModel.isSubmitting ? .label
            : (viewModel.selectedFile == nil ? .secondaryLabel : view.tintColor)
        if viewModel.isSubmitting {
            let spinner = UIActivityIndicatorView(style: .medium)
            spinner.startAnimating()
            cell.accessoryView = spinner
        } else {
            cell.accessoryView = nil
        }
        cell.contentConfiguration = content
        cell.accessibilityIdentifier = "convert.submit"
        cell.accessibilityLabel = content.text
        cell.accessibilityTraits = viewModel.isSubmitting ? [.staticText, .updatesFrequently]
            : (viewModel.selectedFile == nil ? [.button, .notEnabled] : .button)
        cell.accessibilityHint = viewModel.isSubmitting ? nil : (viewModel.selectedFile == nil
            ? L10n.string("convert.pickFileFirstHint") : L10n.string("convert.startConversionHint"))
        cell.selectionStyle = (viewModel.selectedFile == nil || viewModel.isSubmitting) ? .none : .default
        return cell
    }

    func queueCell(for indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "Cell", for: indexPath)
        cell.accessoryView = nil
        cell.accessoryType = .none
        cell.selectionStyle = .none
        guard queue.rows.indices.contains(indexPath.row) else { return cell }
        let entry = queue.rows[indexPath.row]
        let isCurrent = entry.id == queue.summary.current
        var content = cell.defaultContentConfiguration()
        content.text = entry.title
        content.textProperties.font = .preferredFont(forTextStyle: .body).bold(isCurrent)
        content.secondaryText = ConversionQueuePresentation.detail(for: entry)
        content.secondaryTextProperties.numberOfLines = 0
        content.image = UIImage(systemName: ConversionQueuePresentation.symbol(for: entry.state))
        content.imageProperties.tintColor = ConversionQueuePresentation.tint(for: entry.state)
        cell.contentConfiguration = content
        // The conversion running now stands out from the waiting ones and the history.
        cell.backgroundColor = isCurrent ? view.tintColor.withAlphaComponent(0.12) : .secondarySystemGroupedBackground
        cell.accessibilityIdentifier = isCurrent ? "convert.queue.current" : "convert.queue.entry"
        cell.accessibilityLabel = entry.title
        cell.accessibilityValue = ConversionQueuePresentation.detail(for: entry)
        cell.accessibilityTraits = isCurrent ? [.staticText, .selected, .updatesFrequently] : .staticText
        return cell
    }
}
#endif
