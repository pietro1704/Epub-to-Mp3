import Foundation

/// One parsed book. Rust parses the source when the session opens, so a listening start opens exactly
/// one and hands it to the structure read and to the conversion instead of parsing again for each.
final class ConverterBookSession: @unchecked Sendable {
    let url: URL
    let chapterPerFile: Bool
    let pointer: UnsafeMutableRawPointer
    private let close: (UnsafeMutableRawPointer?) -> Void
    private let readStructure: (UnsafeMutableRawPointer) throws -> Data

    init(url: URL, chapterPerFile: Bool, pointer: UnsafeMutableRawPointer,
         close: @escaping (UnsafeMutableRawPointer?) -> Void,
         readStructure: @escaping (UnsafeMutableRawPointer) throws -> Data) {
        self.url = url
        self.chapterPerFile = chapterPerFile
        self.pointer = pointer
        self.close = close
        self.readStructure = readStructure
    }

    deinit { close(pointer) }

    /// Title and, per chapter, name, source path, level and text size. It carries no chapter text.
    func structureJSON() throws -> Data { try readStructure(pointer) }

    func chapterCount() throws -> Int {
        struct Structure: Decodable {
            struct Chapter: Decodable {}
            let chapters: [Chapter]
        }
        return try JSONDecoder().decode(Structure.self, from: structureJSON()).chapters.count
    }
}
