import Foundation

/// The completed manual conversion as the iPhone JobDetail screen presents it.
enum ConversionResultDetail {
    static func text(bookTitle: String?, chapterTitles: [String]) -> String {
        let completed = L10n.string("convert.completed")
        var lines = [
            "\(L10n.string("jobDetail.book")): \(bookTitle ?? "")",
            "\(L10n.string("jobDetail.state")): \(completed)",
            "\(L10n.string("jobDetail.progress")): 100%",
        ]
        if !chapterTitles.isEmpty {
            lines.append("")
            lines.append(L10n.string("player.chapters"))
            lines += chapterTitles.map { "\($0) \u{2014} \(completed)" }
        }
        return lines.joined(separator: "\n")
    }

    static func text(for snapshot: JobSnapshot) -> String {
        text(bookTitle: snapshot.bookTitle, chapterTitles: snapshot.playableChapters.map(\.displayTitle))
    }
}
