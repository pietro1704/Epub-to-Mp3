#if os(iOS)
import UIKit

@MainActor
final class ReaderLinkPreviewController: UIViewController, UITextViewDelegate {
    let textView = UITextView()
    private let body: NSAttributedString
    private let navigate: (() -> Void)?
    private var didNavigate = false
    private let fit = SheetFit()

    /// Read by the custom detent resolver, which UIKit may call off the main actor.
    private final class SheetFit: @unchecked Sendable {
        var contentHeight: CGFloat = 0
        var chromeHeight: CGFloat = 0
    }

    init(title: String, body: NSAttributedString, navigate: (() -> Void)?) {
        self.body = body
        self.navigate = navigate
        super.init(nibName: nil, bundle: nil)
        self.title = title
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        textView.translatesAutoresizingMaskIntoConstraints = false
        textView.isEditable = false
        textView.isScrollEnabled = true
        textView.adjustsFontForContentSizeCategory = true
        textView.delegate = self
        textView.attributedText = body
        textView.backgroundColor = .clear
        let padding = ReaderNoteSheetSizing.verticalPadding
        textView.textContainerInset = UIEdgeInsets(top: padding, left: 16, bottom: padding, right: 16)
        textView.accessibilityIdentifier = "reader.linkPreview.text"
        view.addSubview(textView)
        NSLayoutConstraint.activate([
            textView.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor),
            textView.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor),
            textView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            textView.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor),
        ])
        navigationItem.leftBarButtonItem = UIBarButtonItem(barButtonSystemItem: .done,
            target: self, action: #selector(close))
        if navigate != nil {
            navigationItem.rightBarButtonItem = UIBarButtonItem(title: L10n.string("reader.link.goToPosition"),
                style: .plain, target: self, action: #selector(goToPosition))
            navigationItem.rightBarButtonItem?.accessibilityIdentifier = "reader.linkPreview.goToPosition"
        }
    }

    /// Measure the text at `width` (padding included) and the fixed chrome around it.
    /// Returns whether the measurement changed.
    @discardableResult
    func updateFit(width: CGFloat) -> Bool {
        loadViewIfNeeded()
        let measured = textView.sizeThatFits(CGSize(width: max(width, 1), height: .greatestFiniteMagnitude)).height
        let bar = navigationController?.navigationBar.bounds.height ?? 0
        let bottom = view.window?.safeAreaInsets.bottom ?? presentingViewController?.view.safeAreaInsets.bottom ?? 0
        let chrome = (bar > 0 ? bar : 44) + bottom
        defer { fit.contentHeight = measured; fit.chromeHeight = chrome }
        return fit.contentHeight != measured || fit.chromeHeight != chrome
    }

    func fittedSheetHeight(containerHeight: CGFloat) -> CGFloat {
        ReaderNoteSheetSizing.height(contentHeight: fit.contentHeight, chromeHeight: fit.chromeHeight,
                                     containerHeight: containerHeight)
    }

    /// Bottom sheet that is as tall as the note (a short note a small sheet, a long one
    /// at most 60 % of the screen, scrolling inside). Before iOS 16 there is no
    /// content-measured detent, so a medium sheet is the closest system detent.
    func configureSheetPresentation(of navigation: UINavigationController, width: CGFloat) {
        navigation.modalPresentationStyle = .pageSheet
        updateFit(width: width)
        guard let sheet = navigation.sheetPresentationController else { return }
        sheet.prefersGrabberVisible = true
        sheet.prefersScrollingExpandsWhenScrolledToEdge = false
        sheet.prefersEdgeAttachedInCompactHeight = true
        if #available(iOS 16.0, *) {
            let identifier = UISheetPresentationController.Detent.Identifier("reader.note.fit")
            let fit = fit
            sheet.detents = [.custom(identifier: identifier) { context in
                ReaderNoteSheetSizing.height(contentHeight: fit.contentHeight, chromeHeight: fit.chromeHeight,
                                             containerHeight: context.maximumDetentValue)
            }]
            sheet.selectedDetentIdentifier = identifier
        } else {
            sheet.detents = [.medium()]
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        refitSheet()
    }

    override func traitCollectionDidChange(_ previous: UITraitCollection?) {
        super.traitCollectionDidChange(previous)
        // Dynamic Type changes the text height, so the detent is measured again.
        if previous?.preferredContentSizeCategory != traitCollection.preferredContentSizeCategory { refitSheet() }
    }

    private func refitSheet() {
        guard #available(iOS 16.0, *), let sheet = navigationController?.sheetPresentationController,
              view.bounds.width > 0 else { return }
        if updateFit(width: view.bounds.width) { sheet.invalidateDetents() }
    }

    @objc func close() {
        didNavigate = true
        dismiss(animated: true)
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if navigationController?.presentingViewController == nil { didNavigate = true }
    }

    @objc func goToPosition() {
        guard let navigate, !didNavigate else { return }
        didNavigate = true
        navigationItem.rightBarButtonItem?.isEnabled = false
        if presentingViewController == nil { navigate() } else { dismiss(animated: true, completion: navigate) }
    }

    func textView(_ textView: UITextView, shouldInteractWith URL: URL, in characterRange: NSRange,
                  interaction: UITextItemInteraction) -> Bool {
        ["https", "http", "mailto", "tel"].contains(URL.scheme?.lowercased() ?? "")
    }
}
#endif
