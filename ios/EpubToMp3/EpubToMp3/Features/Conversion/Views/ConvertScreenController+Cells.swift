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

    /// The chapter section: the All/Range choice, From and To while a range is chosen, then the text field.
    enum ChapterRow { case scope, from, to, text }

    var chapterRows: [ChapterRow] {
        viewModel.chapterRange.mode == .range && viewModel.chapterRange.isAvailable
            ? [.scope, .from, .to, .text] : [.scope, .text]
    }

    func chaptersCell(for indexPath: IndexPath) -> UITableViewCell {
        let rows = chapterRows
        guard rows.indices.contains(indexPath.row) else { return UITableViewCell() }
        switch rows[indexPath.row] {
        case .scope: return chapterPickerCell(.scope, at: indexPath)
        case .from: return chapterPickerCell(.from, at: indexPath)
        case .to: return chapterPickerCell(.to, at: indexPath)
        case .text:
            let cell = tableView.dequeueReusableCell(withIdentifier: "TextField", for: indexPath) as! IOSInlineTextFieldCell
            cell.configure(
                title: L10n.string("convert.chapterRangeOptional"),
                value: viewModel.chapters,
                placeholder: L10n.string("convert.chapterRangeHelp"),
                keyboardType: .numbersAndPunctuation,
                autocapitalization: .none
            )
            cell.textField.accessibilityIdentifier = "convert.chapters.text"
            cell.onTextChanged = { [weak self] text in self?.viewModel.chapters = text }
            return cell
        }
    }

    private func chapterPickerCell(_ row: ChapterRow, at indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "MenuPicker", for: indexPath) as! IOSMenuPickerCell
        configureChapterPicker(cell, row: row)
        return cell
    }

    func configureChapterPicker(_ cell: IOSMenuPickerCell, row: ChapterRow) {
        let state = viewModel.chapterRange
        switch row {
        case .scope:
            let selection = L10n.string(state.mode == .range ? "convert.chapters.range" : "convert.chapters.all")
            cell.configure(
                title: L10n.string("convert.chapters.selection"), selection: selection,
                choices: [
                    .init(title: L10n.string("convert.chapters.all"), isSelected: state.mode == .all) { [weak self] in
                        self?.viewModel.chooseAllChapters(); self?.refreshChapterText()
                    },
                    .init(title: L10n.string("convert.chapters.range"), isSelected: state.mode == .range) { [weak self] in
                        self?.viewModel.chooseChapterRange(); self?.refreshChapterText()
                    },
                ],
                isEnabled: state.isAvailable,
                hint: state.isAvailable ? nil : L10n.string("convert.chapters.pickBookHint"),
                accessibilityIdentifier: "convert.chapters.scope")
        case .from, .to:
            let isFrom = row == .from
            let current = state.options.indices.contains(isFrom ? state.from : state.to)
                ? state.options[isFrom ? state.from : state.to] : nil
            let offered = isFrom ? state.options : state.toOptions
            cell.configure(
                title: L10n.string(isFrom ? "convert.chapters.from" : "convert.chapters.to"),
                selection: current?.menuTitle ?? "",
                choices: offered.map { option in
                    .init(title: option.displayTitle,
                          isSelected: option.position == (isFrom ? state.from : state.to)) { [weak self] in
                        if isFrom { self?.viewModel.chooseChapter(from: option.position) }
                        else { self?.viewModel.chooseChapter(to: option.position) }
                        self?.refreshChapterText()
                    }
                },
                isEnabled: true,
                hint: L10n.string(isFrom ? "convert.chapters.fromHint" : "convert.chapters.toHint"),
                accessibilityIdentifier: isFrom ? "convert.chapters.from" : "convert.chapters.to")
        case .text:
            break
        }
    }

    /// Brings the section in line with the view model: From and To appear with a range and the
    /// pickers show the current bounds. The text field is left alone unless a picker changed it,
    /// so typing keeps its caret; when From and To appear while typing, the field keeps focus.
    func syncChapterRows(includingText: Bool) {
        guard isViewLoaded else { return }
        let section = Section.chapters.rawValue
        let rows = chapterRows
        let textPath = IndexPath(row: rows.count - 1, section: section)
        if tableView.numberOfRows(inSection: section) != rows.count {
            let wasTyping = (tableView.cellForRow(at: IndexPath(row: tableView.numberOfRows(inSection: section) - 1,
                                                                section: section)) as? IOSInlineTextFieldCell)?
                .textField.isFirstResponder ?? false
            tableView.reloadSections(IndexSet(integer: section), with: .none)
            if wasTyping { (tableView.cellForRow(at: textPath) as? IOSInlineTextFieldCell)?.textField.becomeFirstResponder() }
            return
        }
        for (row, kind) in rows.enumerated() where kind != .text {
            let path = IndexPath(row: row, section: section)
            if let cell = tableView.cellForRow(at: path) as? IOSMenuPickerCell { configureChapterPicker(cell, row: kind) }
        }
        if includingText { tableView.reconfigureRows(at: [textPath]) }
    }

    private func refreshChapterText() { syncChapterRows(includingText: true) }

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

    var runChapters: [ConversionChapterProgress.Chapter] {
        viewModel.session.chapterProgress?.chapters ?? []
    }

    func runChapterCell(for indexPath: IndexPath) -> UITableViewCell {
        let cell = UITableViewCell(style: .subtitle, reuseIdentifier: nil)
        guard runChapters.indices.contains(indexPath.row) else { return cell }
        let chapter = runChapters[indexPath.row]
        var content = cell.defaultContentConfiguration()
        content.text = chapter.title
        content.secondaryText = chapter.stateLabel
        content.image = UIImage(systemName: chapter.playable ? "play.circle.fill" : "circle.dashed")
        content.textProperties.color = chapter.playable ? .label : .secondaryLabel
        cell.contentConfiguration = content
        cell.selectionStyle = chapter.playable ? .default : .none
        cell.accessibilityTraits = chapter.playable ? .button : .staticText
        cell.accessibilityIdentifier = "convert.chapter.\(chapter.index)"
        return cell
    }

    /// Plays a finished chapter; the conversion keeps running.
    func playRunChapter(at row: Int) {
        guard runChapters.indices.contains(row),
              let playback = viewModel.session.playback(startingAt: runChapters[row].index) else { return }
        player.play(snapshot: playback.snapshot, startingAt: playback.position, restoreAutoplay: false)
        player.resume()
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
        cell.accessibilityCustomActions = nil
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
        if let title = queuePlaybackActionTitle(for: entry) {
            cell.accessibilityCustomActions = [UIAccessibilityCustomAction(name: title) { [weak self] _ in
                self?.toggleQueuePause(id: entry.id) ?? false
            }]
        }
        return cell
    }
}
#endif
