#if os(macOS)
import AppKit
import UniformTypeIdentifiers

/// The "Change cover" sheet of the Mac.
final class MacCoverChooserViewController: NSViewController, NSCollectionViewDataSource, NSCollectionViewDelegate {
    private let model: CoverChooserModel
    private let searchField = NSSearchField()
    private let message = NSTextField(wrappingLabelWithString: "")
    private let collection = NSCollectionView()
    private let use = NSButton()
    private let restore = NSButton()
    private var shownQuery: String?

    init(model: CoverChooserModel) {
        self.model = model
        super.init(nibName: nil, bundle: nil)
        title = L10n.string("cover.title")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func loadView() {
        view = NSView(frame: NSRect(x: 0, y: 0, width: 640, height: 520))
        view.setAccessibilityIdentifier("cover.chooser")
        let heading = NSTextField(labelWithString: L10n.string("cover.title"))
        heading.font = .preferredFont(forTextStyle: .headline)
        searchField.placeholderString = L10n.string("cover.searchPlaceholder")
        searchField.sendsWholeSearchString = true
        searchField.sendsSearchStringImmediately = false
        searchField.target = self
        searchField.action = #selector(search)
        searchField.setAccessibilityIdentifier("cover.search")
        message.alignment = .center
        message.textColor = .secondaryLabelColor
        message.setAccessibilityIdentifier("cover.message")

        let layout = NSCollectionViewFlowLayout()
        layout.itemSize = NSSize(width: 134, height: 236)
        layout.sectionInset = NSEdgeInsets(top: 8, left: 8, bottom: 8, right: 8)
        collection.collectionViewLayout = layout
        collection.isSelectable = true
        collection.dataSource = self
        collection.delegate = self
        collection.register(CoverCandidateItem.self, forItemWithIdentifier: CoverCandidateItem.identifier)
        let scroll = NSScrollView()
        scroll.documentView = collection
        scroll.hasVerticalScroller = true

        configure(use, "cover.use", "cover.use", #selector(useCover))
        use.keyEquivalent = "\r"
        configure(restore, "cover.restore", "cover.restore", #selector(restoreOriginal))
        let choose = NSButton()
        configure(choose, "cover.chooseImage", "cover.chooseImage", #selector(chooseImage))
        let cancel = NSButton()
        configure(cancel, "library.cancel", "cover.cancel", #selector(close))
        cancel.keyEquivalent = "\u{1b}"
        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let actions = NSStackView(views: [choose, restore, spacer, cancel, use])

        let stack = NSStackView(views: [heading, searchField, message, scroll, actions])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: view.topAnchor, constant: 16),
            stack.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),
            stack.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -16),
            searchField.widthAnchor.constraint(equalTo: stack.widthAnchor),
            message.widthAnchor.constraint(equalTo: stack.widthAnchor),
            scroll.widthAnchor.constraint(equalTo: stack.widthAnchor),
            actions.widthAnchor.constraint(equalTo: stack.widthAnchor),
            view.widthAnchor.constraint(greaterThanOrEqualToConstant: 640),
            view.heightAnchor.constraint(greaterThanOrEqualToConstant: 520),
        ])
    }

    private func configure(_ button: NSButton, _ titleKey: String, _ identifier: String, _ action: Selector) {
        button.title = L10n.string(titleKey)
        button.bezelStyle = .rounded
        button.target = self
        button.action = action
        button.setAccessibilityIdentifier(identifier)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        model.onChange = { [weak self] in self?.render() }
        model.onFinish = { [weak self] in self?.close() }
        model.start()
        render()
    }

    override func viewDidDisappear() {
        super.viewDidDisappear()
        model.cancel()
    }

    private func render() {
        // Only a new search rewrites the field, so typing is not overwritten by results.
        if shownQuery != model.query {
            shownQuery = model.query
            searchField.stringValue = model.query
        }
        message.stringValue = model.messageKey.map { L10n.string($0) } ?? ""
        message.isHidden = model.messageKey == nil
        use.isEnabled = model.canApply
        restore.isEnabled = model.canRestore
        collection.reloadData()
    }

    @objc private func search() {
        let text = searchField.stringValue
        if text != model.query { model.search(text) }
    }

    @objc private func close() { dismiss(nil) }
    @objc private func useCover() { model.apply() }
    @objc private func restoreOriginal() { model.restoreOriginal() }

    @objc private func chooseImage() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = false
        guard let window = view.window else { return }
        panel.beginSheetModal(for: window) { [weak self] response in
            if response == .OK, let url = panel.url { self?.model.chooseImage(at: url) }
        }
    }

    func collectionView(_ collectionView: NSCollectionView, numberOfItemsInSection section: Int) -> Int {
        model.candidates.count
    }

    func collectionView(_ collectionView: NSCollectionView,
                        itemForRepresentedObjectAt indexPath: IndexPath) -> NSCollectionViewItem {
        let item = collectionView.makeItem(withIdentifier: CoverCandidateItem.identifier, for: indexPath)
        let candidate = model.candidates[indexPath.item]
        (item as? CoverCandidateItem)?.configure(
            candidate, image: model.thumbnails[candidate.id].flatMap(NSImage.init(data:)),
            recommended: candidate.id == model.recommendedID, chosen: candidate.id == model.selectedID) {
                [weak self] in self?.model.select(candidate.id)
            }
        item.view.setAccessibilityIdentifier("cover.result.\(indexPath.item)")
        return item
    }

    func collectionView(_ collectionView: NSCollectionView, didSelectItemsAt indexPaths: Set<IndexPath>) {
        guard let index = indexPaths.first?.item, model.candidates.indices.contains(index) else { return }
        model.select(model.candidates[index].id)
    }
}

/// A button, so VoiceOver and the keyboard can pick it.
private final class CoverCandidateItem: NSCollectionViewItem {
    static let identifier = NSUserInterfaceItemIdentifier("cover.candidate")
    private let button = NSButton()
    private var pick: (() -> Void)?

    override func loadView() {
        button.imagePosition = .imageAbove
        button.imageScaling = .scaleProportionallyUpOrDown
        button.isBordered = false
        button.wantsLayer = true
        button.layer?.cornerRadius = 8
        button.target = self
        button.action = #selector(choose)
        view = button
    }

    @objc private func choose() { pick?() }

    func configure(_ candidate: CoverCandidate, image: NSImage?, recommended: Bool, chosen: Bool,
                   pick: @escaping () -> Void) {
        self.pick = pick
        let badge = recommended ? L10n.string("cover.recommended") : nil
        let picture = image ?? NSImage(systemSymbolName: "photo", accessibilityDescription: nil)
        picture?.size = NSSize(width: 120, height: 180)
        button.image = picture
        button.title = [badge, candidate.sourceName].compactMap { $0 }.joined(separator: "\n")
        button.layer?.borderWidth = chosen ? 3 : 0
        button.layer?.borderColor = NSColor.controlAccentColor.cgColor
        button.setAccessibilityLabel([candidate.title, candidate.author, candidate.sourceName, badge]
            .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", "))
        button.setAccessibilitySelected(chosen)
    }
}
#endif
