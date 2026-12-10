#if os(iOS)
import UIKit

/// A form row with a title and a pull-down menu button that shows the current choice.
final class IOSMenuPickerCell: UITableViewCell {
    struct Choice {
        let title: String
        let isSelected: Bool
        let handler: () -> Void
    }

    private let titleLabel = UILabel()
    let menuButton = UIButton(type: .system)
    private let stack = UIStackView()

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        selectionStyle = .none
        titleLabel.font = .preferredFont(forTextStyle: .body)
        titleLabel.adjustsFontForContentSizeCategory = true
        titleLabel.numberOfLines = 0
        titleLabel.setContentHuggingPriority(.defaultHigh, for: .horizontal)
        titleLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        titleLabel.isAccessibilityElement = false

        var configuration = UIButton.Configuration.plain()
        configuration.indicator = .none
        configuration.image = UIImage(systemName: "chevron.up.chevron.down")
        configuration.imagePlacement = .trailing
        configuration.imagePadding = 6
        configuration.titleLineBreakMode = .byTruncatingTail
        configuration.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer {
            var attributes = $0
            attributes.font = UIFont.preferredFont(forTextStyle: .body)
            return attributes
        }
        menuButton.configuration = configuration
        menuButton.showsMenuAsPrimaryAction = true
        menuButton.contentHorizontalAlignment = .trailing
        menuButton.titleLabel?.adjustsFontForContentSizeCategory = true
        menuButton.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        stack.addArrangedSubview(titleLabel)
        stack.addArrangedSubview(menuButton)
        stack.axis = .horizontal
        stack.spacing = 12
        stack.alignment = .center
        stack.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(stack)
        let minimumHeight = menuButton.heightAnchor.constraint(greaterThanOrEqualToConstant: 44)
        minimumHeight.priority = .required - 1
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: contentView.layoutMarginsGuide.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: contentView.layoutMarginsGuide.trailingAnchor),
            stack.topAnchor.constraint(equalTo: contentView.layoutMarginsGuide.topAnchor),
            stack.bottomAnchor.constraint(equalTo: contentView.layoutMarginsGuide.bottomAnchor),
            minimumHeight,
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layoutSubviews() {
        let vertical = traitCollection.preferredContentSizeCategory.isAccessibilityCategory || bounds.width < 360
        stack.axis = vertical ? .vertical : .horizontal
        stack.alignment = vertical ? .fill : .center
        menuButton.contentHorizontalAlignment = vertical ? .leading : .trailing
        super.layoutSubviews()
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        menuButton.menu = nil
        menuButton.accessibilityHint = nil
    }

    /// `selection` is the visible current choice; `choices` fill the pull-down menu.
    func configure(title: String, selection: String, choices: [Choice], isEnabled: Bool,
                   hint: String?, accessibilityIdentifier: String) {
        titleLabel.text = title
        menuButton.configuration?.title = selection
        menuButton.isEnabled = isEnabled
        menuButton.menu = UIMenu(children: choices.map { choice in
            UIAction(title: choice.title, state: choice.isSelected ? .on : .off) { _ in choice.handler() }
        })
        menuButton.accessibilityLabel = title
        menuButton.accessibilityValue = selection
        menuButton.accessibilityHint = hint
        menuButton.accessibilityIdentifier = accessibilityIdentifier
    }
}
#endif
