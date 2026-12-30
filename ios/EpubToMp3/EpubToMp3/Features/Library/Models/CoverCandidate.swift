import Foundation

/// One cover offered by `converter_cover_search_json_v1`, or the user's own picture.
struct CoverCandidate: Codable, Equatable, Identifiable {
    let id: String
    let source: String
    let title: String
    let author: String
    let thumbnail: String
    let image: String

    static let fileID = "file"
    static let file = CoverCandidate(id: fileID, source: fileID, title: "", author: "", thumbnail: "", image: "")

    var sourceName: String {
        switch source {
        case "openLibrary": return "Open Library"
        case "googleBooks": return "Google Books"
        case "itunes": return "Apple Books"
        case Self.fileID: return L10n.string("cover.source.file")
        default: return L10n.string("cover.source.book")
        }
    }
}
