#if os(iOS)
import UIKit

/// Measures bounded metadata and native controls before allocating decorative
/// cover space. The container has no scroll surface or offscreen content.
@MainActor
final class FullPlayerLayoutView: UIView {
    private let cover: UIView
    private let metadata: UIStackView
    private let playback: UIStackView
    private let secondary: UIStackView
    private let title: MarqueeTitleView
    private let details: UIView
    private let spacing = FullPlayerLayoutMetrics.elementSpacing

    init(cover: UIView, title: MarqueeTitleView, details: UIView, metadata: UIStackView, playback: UIStackView,
         secondary: UIStackView) {
        self.title = title
        self.details = details
        self.cover = cover
        self.metadata = metadata
        self.playback = playback
        self.secondary = secondary
        super.init(frame: .zero)
        for child in [cover, metadata, playback, secondary] {
            child.translatesAutoresizingMaskIntoConstraints = true
            addSubview(child)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.width > 0, bounds.height > 0 else { return }
        let horizontal = bounds.width > bounds.height && bounds.width >= 480
        let controlsWidth = horizontal ? max(260, bounds.width * 0.56) : bounds.width
        let controlsX = bounds.width - controlsWidth
        title.isSingleLine = horizontal
        details.isHidden = false
        let playbackHeight = fittingHeight(playback, width: controlsWidth)
        let secondaryHeight = max(44, fittingHeight(secondary, width: controlsWidth))
        let controlsY = bounds.height - playbackHeight - spacing - secondaryHeight
        playback.frame = CGRect(x: controlsX, y: controlsY, width: controlsWidth, height: playbackHeight)
        secondary.frame = CGRect(x: controlsX, y: bounds.height - secondaryHeight,
                                 width: controlsWidth, height: secondaryHeight)
        // Landscape keeps only the cover on the left when the title fits above the controls; the author and
        // chapter give way first. A shorter screen keeps the metadata under the cover.
        let room = controlsY - spacing
        var metadataHeight = fittingHeight(metadata, width: controlsWidth)
        if horizontal, metadataHeight > room {
            details.isHidden = true
            metadataHeight = fittingHeight(metadata, width: controlsWidth)
        }
        let coverOnly = horizontal && metadataHeight <= room
        let coverColumn = horizontal ? max(0, controlsX - 16) : bounds.width
        let metadataY: CGFloat
        if horizontal && !coverOnly {
            details.isHidden = false
            metadataHeight = fittingHeight(metadata, width: coverColumn)
            metadataY = bounds.height - metadataHeight
            metadata.frame = CGRect(x: 0, y: metadataY, width: coverColumn, height: metadataHeight)
        } else {
            metadataY = controlsY - spacing - metadataHeight
            metadata.frame = CGRect(x: controlsX, y: max(0, metadataY), width: controlsWidth, height: metadataHeight)
        }
        let coverLimit: CGFloat = coverOnly ? bounds.height : metadataY - spacing
        let coverScale: CGFloat = coverOnly ? 1.5 : (horizontal ? 0.7 * 1.5 : 1.05)
        let coverHeight = max(0, min(coverColumn * coverScale, coverLimit))
        let coverWidth = coverHeight / 1.5
        cover.frame = CGRect(x: (coverColumn - coverWidth) / 2, y: coverOnly ? (bounds.height - coverHeight) / 2 : 0,
                             width: coverWidth, height: coverHeight)
        cover.isHidden = coverHeight < 1
    }

    private func fittingHeight(_ stack: UIStackView, width: CGFloat) -> CGFloat {
        ceil(stack.systemLayoutSizeFitting(CGSize(width: width, height: 0),
            withHorizontalFittingPriority: .required, verticalFittingPriority: .fittingSizeLevel).height)
    }
}
#endif
