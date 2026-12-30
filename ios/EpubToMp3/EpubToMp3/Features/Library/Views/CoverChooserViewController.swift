#if os(iOS)
import UIKit
import UniformTypeIdentifiers

/// The "Change cover" sheet of iPhone and iPad.
final class CoverChooserViewController: UIViewController, UICollectionViewDataSource, UICollectionViewDelegate,
    UISearchBarDelegate, UIDocumentPickerDelegate {
    private let model: CoverChooserModel
    private let searchBar = UISearchBar()
    private let message = UILabel()
    private let restore = UIButton(configuration: .plain())
    private let choose = UIButton(configuration: .gray())
    private lazy var collection = UICollectionView(frame: .zero, collectionViewLayout: Self.layout())
    private lazy var use = UIBarButtonItem(title: L10n.string("cover.use"), style: .done,
                                           target: self, action: #selector(useCover))

    init(model: CoverChooserModel) {
        self.model = model
        super.init(nibName: nil, bundle: nil)
        title = L10n.string("cover.title")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private static func layout() -> UICollectionViewLayout {
        UICollectionViewCompositionalLayout { _, environment in
            let columns = max(2, Int(environment.container.effectiveContentSize.width / 150))
            let item = NSCollectionLayoutItem(layoutSize: .init(
                widthDimension: .fractionalWidth(1 / CGFloat(columns)), heightDimension: .estimated(230)))
            item.contentInsets = .init(top: 0, leading: 6, bottom: 0, trailing: 6)
            let row = NSCollectionLayoutGroup.horizontal(layoutSize: .init(
                widthDimension: .fractionalWidth(1), heightDimension: .estimated(230)),
                subitem: item, count: columns)
            let section = NSCollectionLayoutSection(group: row)
            section.interGroupSpacing = 12
            section.contentInsets = .init(top: 8, leading: 10, bottom: 8, trailing: 10)
            return section
        }
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        view.accessibilityIdentifier = "cover.chooser"
        navigationItem.leftBarButtonItem = UIBarButtonItem(barButtonSystemItem: .cancel, target: self,
                                                           action: #selector(close))
        navigationItem.leftBarButtonItem?.accessibilityIdentifier = "cover.cancel"
        navigationItem.rightBarButtonItem = use
        use.accessibilityIdentifier = "cover.use"

        searchBar.placeholder = L10n.string("cover.searchPlaceholder")
        searchBar.searchBarStyle = .minimal
        searchBar.delegate = self
        searchBar.searchTextField.accessibilityIdentifier = "cover.search"
        message.font = .preferredFont(forTextStyle: .footnote)
        message.adjustsFontForContentSizeCategory = true
        message.textColor = .secondaryLabel
        message.textAlignment = .center
        message.numberOfLines = 0
        message.accessibilityIdentifier = "cover.message"
        collection.backgroundColor = .clear
        collection.keyboardDismissMode = .onDrag
        collection.dataSource = self
        collection.delegate = self
        collection.register(CoverCandidateCell.self, forCellWithReuseIdentifier: CoverCandidateCell.reuseID)

        choose.configuration?.title = L10n.string("cover.chooseImage")
        choose.accessibilityIdentifier = "cover.chooseImage"
        choose.addTarget(self, action: #selector(chooseImage), for: .touchUpInside)
        restore.configuration?.title = L10n.string("cover.restore")
        restore.accessibilityIdentifier = "cover.restore"
        restore.addTarget(self, action: #selector(restoreOriginal), for: .touchUpInside)
        let actions = UIStackView(arrangedSubviews: [choose, restore])
        actions.distribution = .fillEqually
        actions.spacing = 8

        let stack = UIStackView(arrangedSubviews: [searchBar, message, collection, actions])
        stack.axis = .vertical
        stack.spacing = 4
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            stack.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 8),
            stack.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -8),
            stack.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -8),
        ])
        model.onChange = { [weak self] in self?.render() }
        model.onFinish = { [weak self] in self?.dismiss(animated: true) }
        model.start()
        render()
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if navigationController?.isBeingDismissed ?? isBeingDismissed { model.cancel() }
    }

    private func render() {
        if !searchBar.searchTextField.isEditing { searchBar.text = model.query }
        message.text = model.messageKey.map { L10n.string($0) }
        message.isHidden = model.messageKey == nil
        use.isEnabled = model.canApply
        restore.isEnabled = model.canRestore
        collection.reloadData()
    }

    @objc private func close() { dismiss(animated: true) }
    @objc private func useCover() { model.apply() }
    @objc private func restoreOriginal() { model.restoreOriginal() }

    @objc private func chooseImage() {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.image], asCopy: true)
        picker.delegate = self
        present(picker, animated: true)
    }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        if let url = urls.first { model.chooseImage(at: url) }
    }

    func searchBarSearchButtonClicked(_ searchBar: UISearchBar) {
        searchBar.resignFirstResponder()
        model.search(searchBar.text ?? "")
    }

    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        model.candidates.count
    }

    func collectionView(_ collectionView: UICollectionView,
                        cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        let cell = collectionView.dequeueReusableCell(withReuseIdentifier: CoverCandidateCell.reuseID,
                                                      for: indexPath)
        let candidate = model.candidates[indexPath.item]
        (cell as? CoverCandidateCell)?.configure(
            candidate, image: model.thumbnails[candidate.id].flatMap(UIImage.init(data:)),
            recommended: candidate.id == model.recommendedID, chosen: candidate.id == model.selectedID)
        cell.accessibilityIdentifier = "cover.result.\(indexPath.item)"
        return cell
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        model.select(model.candidates[indexPath.item].id)
    }
}

private final class CoverCandidateCell: UICollectionViewCell {
    static let reuseID = "cover.candidate"
    private let cover = UIImageView()
    private let caption = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        cover.contentMode = .scaleAspectFit
        cover.clipsToBounds = true
        cover.layer.cornerRadius = 8
        cover.backgroundColor = .secondarySystemFill
        cover.tintColor = .secondaryLabel
        caption.font = .preferredFont(forTextStyle: .caption1)
        caption.adjustsFontForContentSizeCategory = true
        caption.textAlignment = .center
        caption.numberOfLines = 3
        let stack = UIStackView(arrangedSubviews: [cover, caption])
        stack.axis = .vertical
        stack.spacing = 4
        stack.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: contentView.topAnchor),
            stack.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            stack.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            cover.heightAnchor.constraint(equalTo: cover.widthAnchor, multiplier: 1.5),
        ])
        isAccessibilityElement = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(_ candidate: CoverCandidate, image: UIImage?, recommended: Bool, chosen: Bool) {
        cover.image = image ?? UIImage(systemName: "photo")
        cover.contentMode = image == nil ? .center : .scaleAspectFit
        cover.layer.borderWidth = chosen ? 3 : 0
        cover.layer.borderColor = tintColor.cgColor
        let badge = recommended ? L10n.string("cover.recommended") : nil
        caption.text = [badge, candidate.sourceName].compactMap { $0 }.joined(separator: "\n")
        accessibilityLabel = [candidate.title, candidate.author, candidate.sourceName, badge]
            .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", ")
        accessibilityTraits = chosen ? [.button, .selected] : .button
    }
}
#endif
