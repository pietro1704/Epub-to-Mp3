import Foundation
import CoreGraphics
import ImageIO
import zlib

/// Generates a tiny, valid EPUB-shaped ZIP archive in a temp file so
/// integration tests can exercise the real `ZipReader` +
/// `EpubMetadataReader` + `LibraryStore` import path without
/// committing a binary fixture into the repo.
///
/// Members:
///   - `mimetype` (STORE) → "application/epub+zip"
///   - `META-INF/container.xml` (DEFLATE) → points at OEBPS/content.opf
///   - `OEBPS/content.opf` (DEFLATE) → dc:title + dc:creator + cover ref
///   - `OEBPS/cover.png` (STORE) → 1×1 PNG bytes
enum EpubFixture {

    static let title = "Test Book Title"
    static let author = "Test Author"
    static let coverPNG: Data = {
        // Encode a complete PNG through the native codec, including valid CRCs.
        let pixel = Data([0, 0, 0, 0])
        let provider = CGDataProvider(data: pixel as CFData)!
        let image = CGImage(width: 1, height: 1, bitsPerComponent: 8, bitsPerPixel: 32,
                            bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(),
                            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                            provider: provider, decode: nil, shouldInterpolate: false,
                            intent: .defaultIntent)!
        let encoded = NSMutableData()
        let destination = CGImageDestinationCreateWithData(encoded, "public.png" as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, image, nil)
        precondition(CGImageDestinationFinalize(destination), "Fixture PNG encoding failed")
        return encoded as Data
    }()

    static let containerXML = """
    <?xml version="1.0"?>
    <container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">
      <rootfiles>
        <rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/>
      </rootfiles>
    </container>
    """.data(using: .utf8)!

    static let opfXML = """
    <?xml version="1.0" encoding="UTF-8"?>
    <package xmlns="http://www.idpf.org/2007/opf" version="3.0" unique-identifier="bookid">
      <metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
        <dc:identifier id="bookid">urn:test:book</dc:identifier>
        <dc:title>\(title)</dc:title>
        <dc:creator>\(author)</dc:creator>
        <meta name="cover" content="cover-img"/>
      </metadata>
      <manifest>
        <item id="cover-img" href="cover.png" media-type="image/png" properties="cover-image"/>
      </manifest>
      <spine />
    </package>
    """.data(using: .utf8)!

    /// Build a fresh EPUB at a unique temp path. Caller is responsible
    /// for deleting it (typical pattern: `defer try? FileManager…`).
    static func create(rights: String? = nil) throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("fixture-\(UUID().uuidString).epub")
        let package = rights.map {
            String(decoding: opfXML, as: UTF8.self)
                .replacingOccurrences(of: "<meta name=\"cover\"", with: "<dc:rights>\($0)</dc:rights><meta name=\"cover\"")
        }
        let archive = try buildArchive(members: [
            .stored("mimetype", Data("application/epub+zip".utf8)),
            .deflated("META-INF/container.xml", containerXML),
            .deflated("OEBPS/content.opf", package.map { Data($0.utf8) } ?? opfXML),
            .stored("OEBPS/cover.png", coverPNG),
        ])
        try archive.write(to: url)
        return url
    }

    /// KENOBI-NO-COVER: the cover is in a folder named like the package folder, so its
    /// declared path, `OEBPS/cover.png`, looks as if written from the archive root.
    static func createWithNestedCover() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("fixture-\(UUID().uuidString).epub")
        let opf = String(decoding: opfXML, as: UTF8.self)
            .replacingOccurrences(of: "href=\"cover.png\"", with: "href=\"OEBPS/cover.png\"")
        try buildArchive(members: [
            .stored("mimetype", Data("application/epub+zip".utf8)),
            .deflated("META-INF/container.xml", containerXML),
            .deflated("OEBPS/content.opf", Data(opf.utf8)),
            .stored("OEBPS/OEBPS/cover.png", coverPNG),
        ]).write(to: url)
        return url
    }

    static func createWithChapters(_ bodies: [String]) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("fixture-\(UUID().uuidString).epub")
        let items = bodies.indices.map { "<item id=\"ch\($0)\" href=\"ch\($0).xhtml\" media-type=\"application/xhtml+xml\"/>" }.joined()
        let spine = bodies.indices.map { "<itemref idref=\"ch\($0)\"/>" }.joined()
        let opf = """
        <package xmlns="http://www.idpf.org/2007/opf" version="3.0">
        <metadata xmlns:dc="http://purl.org/dc/elements/1.1/"><dc:title>Progressive fixture</dc:title></metadata>
        <manifest>\(items)</manifest><spine>\(spine)</spine></package>
        """
        var members: [Member] = [.stored("mimetype", Data("application/epub+zip".utf8)),
            .deflated("META-INF/container.xml", containerXML),
            .deflated("OEBPS/content.opf", Data(opf.utf8))]
        for (index, body) in bodies.enumerated() {
            members.append(.deflated("OEBPS/ch\(index).xhtml", Data("<html xmlns=\"http://www.w3.org/1999/xhtml\"><body><p>\(body)</p></body></html>".utf8)))
        }
        try buildArchive(members: members).write(to: url)
        return url
    }

    /// Build an EPUB that includes one short chapter HTML in the spine
    /// so native reader and embedded-conversion tests have
    /// real text to synthesise. The plain `create()` path keeps the
    /// metadata-only fixture other tests rely on.
    static func createWithChapter(
        chapterTitle: String = "Chapter 1",
        body: String = "This is a short chapter used for end to end testing.",
        stylesheet: String? = nil,
        footnote: (reference: String, text: String)? = nil,
        includeCover: Bool = true,
        language: String = "en"
    ) throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("fixture-\(UUID().uuidString).epub")

        // EPUB3 spine pointing at a single XHTML file. Keep the markup
        // minimal — `EbookReader` strips boilerplate and reads the text
        // node, so anything we add beyond a paragraph just slows the
        // parser without helping the test.
        let footnoteReference = footnote?.reference ?? ""
        let footnoteIsInChapter = footnoteReference.hasPrefix("#")
        let footnoteHref = footnoteIsInChapter ? footnoteReference : "notes.xhtml#note1"
        let chapterFootnoteBody = footnoteIsInChapter ? """
            <aside id="note1">\(footnote?.text ?? "")</aside>
        """ : ""
        let chapterXHTML = """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE html>
        <html xmlns="http://www.w3.org/1999/xhtml">
          <head><title>\(chapterTitle)</title></head>
          <body>
            <h1>\(chapterTitle)</h1>
            <p>\(body)\(footnote.map { " <a href=\"\(footnoteHref)\">\($0.reference)</a>" } ?? "")</p>
            \(chapterFootnoteBody)
          </body>
        </html>
        """.data(using: .utf8)!

        let stylesheetManifest = stylesheet == nil ? "" : """
            <item id="style" href="styles/book.css" media-type="text/css"/>
        """
        let footnoteManifest = footnote == nil || footnoteIsInChapter ? "" : """
            <item id="notes" href="text/notes.xhtml" media-type="application/xhtml+xml"/>
        """
        let coverMetadata = includeCover ? #"<meta name="cover" content="cover-img"/>"# : ""
        let coverManifest = includeCover ? #"<item id="cover-img" href="images/cover.png" media-type="image/png" properties="cover-image"/>"# : ""
        let withSpineOPF = """
        <?xml version="1.0" encoding="UTF-8"?>
        <package xmlns="http://www.idpf.org/2007/opf" version="3.0" \
        unique-identifier="bookid">
          <metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
            <dc:identifier id="bookid">urn:test:book</dc:identifier>
            <dc:title>\(title)</dc:title>
            <dc:creator>\(author)</dc:creator>
            <dc:language>\(language)</dc:language>
            \(coverMetadata)
          </metadata>
          <manifest>
            \(coverManifest)
            <item id="ch1" href="text/chapter1.xhtml" \
        media-type="application/xhtml+xml"/>
        \(stylesheetManifest)
        \(footnoteManifest)
          </manifest>
          <spine>
            <itemref idref="ch1"/>
          </spine>
        </package>
        """.data(using: .utf8)!

        var members: [Member] = [
            .stored("mimetype", Data("application/epub+zip".utf8)),
            .deflated("META-INF/container.xml", containerXML),
            .deflated("OEBPS/content.opf", withSpineOPF),
            .deflated("OEBPS/text/chapter1.xhtml", chapterXHTML),
        ]
        if includeCover { members.append(.stored("OEBPS/images/cover.png", coverPNG)) }
        if let stylesheet {
            members.append(.deflated("OEBPS/styles/book.css", Data(stylesheet.utf8)))
        }
        if let footnote, !footnoteIsInChapter {
            let notesXHTML = """
            <?xml version="1.0" encoding="UTF-8"?>
            <html xmlns="http://www.w3.org/1999/xhtml"><body>
            <p id="note1">\(footnote.text)</p>
            </body></html>
            """
            members.append(.deflated("OEBPS/text/notes.xhtml", Data(notesXHTML.utf8)))
        }
        let archive = try buildArchive(members: members)
        try archive.write(to: url)
        return url
    }

    /// Source-shaped navigation fixture; labels and body text are entirely synthetic.
    static func createWithNavigation(documents: [(path: String, html: String)],
                                     ncx: String? = nil, nav: String? = nil,
                                     assets: [(path: String, data: Data)] = [],
                                     navigationDirectory: String = "Navigation/") throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("fixture-\(UUID().uuidString).epub")
        let items = documents.enumerated().map { index, document in
            let href = document.path.replacingOccurrences(of: " ", with: "%20")
            return "<item id=\"document\(index)\" href=\"\(href)\" media-type=\"application/xhtml+xml\"/>"
        }.joined()
        let spine = documents.indices.map { "<itemref idref=\"document\($0)\"/>" }.joined()
        let navigationItems = (ncx == nil ? "" : "<item id=\"ncx\" href=\"\(navigationDirectory)toc.ncx\" media-type=\"application/x-dtbncx+xml\"/>")
            + (nav == nil ? "" : "<item id=\"nav\" href=\"\(navigationDirectory)nav.xhtml\" media-type=\"application/xhtml+xml\" properties=\"nav\"/>")
        let opf = """
        <package xmlns="http://www.idpf.org/2007/opf" version="3.0">
        <metadata xmlns:dc="http://purl.org/dc/elements/1.1/"><dc:title>Navigation fixture</dc:title></metadata>
        <manifest>\(items)\(navigationItems)</manifest><spine toc="ncx">\(spine)</spine></package>
        """
        var members: [Member] = [.stored("mimetype", Data("application/epub+zip".utf8)),
            .deflated("META-INF/container.xml", containerXML), .deflated("OEBPS/content.opf", Data(opf.utf8))]
        for document in documents { members.append(.deflated("OEBPS/\(document.path)", Data(document.html.utf8))) }
        for asset in assets { members.append(.deflated("OEBPS/\(asset.path)", asset.data)) }
        if let ncx { members.append(.deflated("OEBPS/\(navigationDirectory)toc.ncx", Data(ncx.utf8))) }
        if let nav { members.append(.deflated("OEBPS/\(navigationDirectory)nav.xhtml", Data(nav.utf8))) }
        try buildArchive(members: members).write(to: url)
        return url
    }

    // MARK: - Tiny ZIP writer

    private struct Member {
        let name: String
        let data: Data
        let method: UInt16   // 0 = store, 8 = deflate
        let payload: Data    // already compressed (or raw if stored)
        let crc32: UInt32

        static func stored(_ name: String, _ data: Data) -> Member {
            Member(name: name, data: data, method: 0,
                   payload: data, crc32: crc(data))
        }
        static func deflated(_ name: String, _ data: Data) -> Member {
            Member(name: name, data: data, method: 8,
                   payload: deflate(data), crc32: crc(data))
        }
    }

    private static func buildArchive(members: [Member]) throws -> Data {
        var out = Data()
        var localOffsets: [UInt64] = []

        for m in members {
            localOffsets.append(UInt64(out.count))
            // Local file header
            out.appendUInt32LE(0x04034b50)         // signature
            out.appendUInt16LE(20)                 // version
            out.appendUInt16LE(0)                  // flags
            out.appendUInt16LE(m.method)
            out.appendUInt16LE(0)                  // mod time
            out.appendUInt16LE(0)                  // mod date
            out.appendUInt32LE(m.crc32)
            out.appendUInt32LE(UInt32(m.payload.count))
            out.appendUInt32LE(UInt32(m.data.count))
            let nameBytes = Data(m.name.utf8)
            out.appendUInt16LE(UInt16(nameBytes.count))
            out.appendUInt16LE(0)                  // extra len
            out.append(nameBytes)
            out.append(m.payload)
        }

        let cdStart = UInt64(out.count)
        for (i, m) in members.enumerated() {
            // Central directory header
            out.appendUInt32LE(0x02014b50)         // signature
            out.appendUInt16LE(20)                 // version made by
            out.appendUInt16LE(20)                 // version needed
            out.appendUInt16LE(0)                  // flags
            out.appendUInt16LE(m.method)
            out.appendUInt16LE(0)                  // mod time
            out.appendUInt16LE(0)                  // mod date
            out.appendUInt32LE(m.crc32)
            out.appendUInt32LE(UInt32(m.payload.count))
            out.appendUInt32LE(UInt32(m.data.count))
            let nameBytes = Data(m.name.utf8)
            out.appendUInt16LE(UInt16(nameBytes.count))
            out.appendUInt16LE(0)                  // extra
            out.appendUInt16LE(0)                  // comment
            out.appendUInt16LE(0)                  // disk number
            out.appendUInt16LE(0)                  // internal attrs
            out.appendUInt32LE(0)                  // external attrs
            out.appendUInt32LE(UInt32(localOffsets[i]))
            out.append(nameBytes)
        }
        let cdSize = UInt64(out.count) - cdStart

        // EOCD
        out.appendUInt32LE(0x06054b50)
        out.appendUInt16LE(0)
        out.appendUInt16LE(0)
        out.appendUInt16LE(UInt16(members.count))
        out.appendUInt16LE(UInt16(members.count))
        out.appendUInt32LE(UInt32(cdSize))
        out.appendUInt32LE(UInt32(cdStart))
        out.appendUInt16LE(0)                      // comment len

        return out
    }

    /// Produce a raw-DEFLATE stream (RFC 1951, ZIP method 8) using
    /// zlib's `deflateInit2` with negative windowBits, which strips the
    /// zlib header and Adler-32 trailer. This matches what real EPUB
    /// tools (epub-zip, calibre, etc.) emit and what `ZipReader.inflate`
    /// expects. Using `Compression.framework`'s `COMPRESSION_ZLIB` here
    /// would generate a zlib-wrapped stream (RFC 1950) — the simulator
    /// ZipReader tolerated that by accident, but the real-device zlib
    /// enforces strict raw-DEFLATE and silently returns 0 bytes.
    private static func deflate(_ src: Data) -> Data {
        let dstCap = max(src.count + src.count / 2 + 128, 128)
        var dst = Data(count: dstCap)
        var produced = 0

        src.withUnsafeBytes { srcRaw in
            guard let srcPtr = srcRaw.baseAddress else { return }
            dst.withUnsafeMutableBytes { dstRaw in
                guard let dstPtr = dstRaw.baseAddress else { return }

                var strm = z_stream()
                strm.next_in   = UnsafeMutablePointer<Bytef>(
                    mutating: srcPtr.assumingMemoryBound(to: Bytef.self)
                )
                strm.avail_in  = uInt(src.count)
                strm.next_out  = dstPtr.assumingMemoryBound(to: Bytef.self)
                strm.avail_out = uInt(dstCap)

                // level=6, method=Z_DEFLATED, windowBits=-15 (raw DEFLATE),
                // memLevel=8, strategy=Z_DEFAULT_STRATEGY.
                guard deflateInit2_(&strm, 6, Z_DEFLATED, -15, 8,
                                    Z_DEFAULT_STRATEGY, ZLIB_VERSION,
                                    Int32(MemoryLayout<z_stream>.size)) == Z_OK
                else { return }

                _ = zlib.deflate(&strm, Z_FINISH)
                produced = Int(strm.total_out)
                deflateEnd(&strm)
            }
        }
        return dst.prefix(produced)
    }

    private static func crc(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xFFFFFFFF
        for byte in data {
            crc ^= UInt32(byte)
            for _ in 0..<8 {
                crc = (crc & 1) != 0 ? (crc >> 1) ^ 0xEDB88320 : (crc >> 1)
            }
        }
        return crc ^ 0xFFFFFFFF
    }
}

private extension Data {
    mutating func appendUInt16LE(_ v: UInt16) {
        append(UInt8(v & 0xFF))
        append(UInt8((v >> 8) & 0xFF))
    }
    mutating func appendUInt32LE(_ v: UInt32) {
        append(UInt8(v & 0xFF))
        append(UInt8((v >> 8) & 0xFF))
        append(UInt8((v >> 16) & 0xFF))
        append(UInt8((v >> 24) & 0xFF))
    }
}
