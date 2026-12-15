import Foundation

/// Everything the reader's appearance sheet edits, taken when it opens and again on OK.
/// A change reverted before OK compares equal, so nothing is re-laid out.
struct ReaderAppearanceSnapshot: Equatable {
    let text: ReaderTextSettings
    let margin: Double
    let layout: ReaderLayout
    let showsNumbers: Bool
    let columns: Int
    let theme: ReaderTheme
    let pageTurn: PageTurnStyle

    @MainActor
    init(settings: AppSettings) {
        text = ReaderTextSettings(settings: settings)
        margin = settings.readerMargin
        layout = settings.readerLayout
        showsNumbers = settings.readerShowPageNumbers
        columns = settings.readerColumns
        theme = settings.readerTheme
        pageTurn = settings.pageTurnStyle
    }
}
