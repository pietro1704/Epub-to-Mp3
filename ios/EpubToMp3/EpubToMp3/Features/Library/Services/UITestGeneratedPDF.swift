#if DEBUG
import Foundation

/// A long synthetic text PDF for device measurements. A UI test runner is another process and a
/// launch argument cannot carry megabytes, so the app writes the file itself from a page count.
enum UITestGeneratedPDF {
    static let launchArgument = "-uiTestGeneratedPDFSeed"
    static let title = "Long PDF Fixture"
    static let linesPerPage = 30
    static let maximumPages = 2000

    /// Nil unless the launch is isolated: the book must never reach the real library.
    static func requestedPages(arguments: [String], isolated: Bool) -> Int? {
        guard isolated, let index = arguments.firstIndex(of: launchArgument),
              arguments.indices.contains(index + 1), let pages = Int(arguments[index + 1]),
              (1...maximumPages).contains(pages) else { return nil }
        return pages
    }

    static func data(pages: Int) -> Data {
        var bytes = Data("%PDF-1.4\n".utf8)
        var offsets: [Int] = []
        func append(_ object: String) {
            offsets.append(bytes.count)
            bytes.append(contentsOf: "\(offsets.count) 0 obj\n\(object)\nendobj\n".utf8)
        }
        // Objects: 1 catalog, 2 page tree, 3 font, 4 info, then a page and its contents per page.
        append("<< /Type /Catalog /Pages 2 0 R /Lang (en-US) >>")
        let kids = (0..<pages).map { "\(5 + $0 * 2) 0 R" }.joined(separator: " ")
        append("<< /Type /Pages /Kids [\(kids)] /Count \(pages) >>")
        append("<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>")
        append("<< /Title (\(title)) >>")
        for page in 1...pages {
            append("<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] "
                + "/Resources << /Font << /F1 3 0 R >> >> /Contents \(6 + (page - 1) * 2) 0 R >>")
            let lines = ["Page \(page)"] + (1...linesPerPage).map {
                "Line \($0) of page \(page) follows the synthetic river \(page * 31 + $0)."
            }
            let text = "BT\n/F1 12 Tf\n20 TL\n60 740 Td\n"
                + lines.enumerated().map { ($0.offset == 0 ? "" : "T* ") + "(\($0.element)) Tj\n" }.joined() + "ET\n"
            append("<< /Length \(text.utf8.count) >>\nstream\n\(text)endstream")
        }
        let crossReference = bytes.count
        bytes.append(contentsOf: "xref\n0 \(offsets.count + 1)\n0000000000 65535 f \n".utf8)
        for offset in offsets {
            bytes.append(contentsOf: String(format: "%010d 00000 n \n", offset).utf8)
        }
        bytes.append(contentsOf: ("trailer\n<< /Size \(offsets.count + 1) /Root 1 0 R /Info 4 0 R >>\n"
            + "startxref\n\(crossReference)\n%%EOF\n").utf8)
        return bytes
    }
}
#endif
