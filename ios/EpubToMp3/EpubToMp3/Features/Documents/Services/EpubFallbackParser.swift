import Foundation

/// Local Apple reader projection of an EPUB. Preserve spine document identity
/// and source markup, while using the declared EPUB navigation for labels and
/// hierarchy. Rust remains responsible for conversion and synthesis structure.
/// This reader projection does not split/reorder chapters. It carries the
/// publisher stylesheets each document links, so class-based formatting survives.
/// Unreadable input yields an empty payload; missing navigation keeps a flat list.
enum EpubFallbackParser {

    /// Keep archive IO and extraction independent of the caller's executor.
    static func parseAsync(url: URL, bookId: String,
                           parser: @escaping @Sendable (URL, String) -> EbookFulltext = {
                               parse(url: $0, bookId: $1)
                           }) async -> EbookFulltext {
        await Task.detached(priority: .userInitiated) {
            parser(url, bookId)
        }.value
    }

    /// Best-effort parse. Always returns; check `.chapters.isEmpty`
    /// at the call site to know if it actually got something.
    static func parse(url: URL, bookId: String) -> EbookFulltext {
        // 1. Find the OPF.
        guard let containerXML = ZipReader.extract(member: "META-INF/container.xml", from: url),
              let opfPath = EpubMetadataReader.parseOPFPath(in: containerXML),
              let opfData = ZipReader.extract(member: opfPath, from: url) else {
            return EbookFulltext(jobId: bookId, bookTitle: nil, bookAuthor: nil, chapters: [])
        }

        // 2. Pull manifest + spine + title/author from the OPF.
        let opfInfo = EpubPackageSpine.parse(data: opfData)
        let opfDir = (opfPath as NSString).deletingLastPathComponent

        let navigation = EpubFallbackNavigation.nodes(info: opfInfo, opfDirectory: opfDir, archiveURL: url)
        var navigationTitles: [String: String] = [:]
        func collectTitles(_ nodes: [EpubFallbackNavigation.Node]) {
            for node in nodes {
                if let path = node.path, navigationTitles[path] == nil, !node.title.isEmpty {
                    navigationTitles[path] = node.title
                }
                collectTitles(node.children)
            }
        }
        collectTitles(navigation)

        // 3. Resolve each spine idref to its href and preserve source markup.
        var chapters: [EbookFulltext.Chapter] = []
        var index = 1
        var stylesheets: [String: String] = [:]
        for idref in opfInfo.spineOrder {
            guard let href = opfInfo.manifest[idref] else { continue }
            let chapterPath = EpubArchivePath.normalize(opfDir.isEmpty ? href : "\(opfDir)/\(href)")
            guard let htmlData = ZipReader.extract(member: chapterPath, from: url),
                  let source = String(data: htmlData, encoding: .utf8) ?? String(data: htmlData, encoding: .isoLatin1) else {
                continue
            }
            let html = EpubFallbackResources.inliningSvgPictures(source)
            let text = EpubFallbackText.stripHTML(html).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }
            let title = navigationTitles[chapterPath] ?? EpubFallbackText.firstHeading(in: html) ?? L10n.fallbackChapterName(index)
            let resources = EpubFallbackResources.images(in: html, chapterPath: chapterPath, archiveURL: url)
            let footnotes = EpubFallbackResources.footnotes(in: html, chapterPath: chapterPath, archiveURL: url)
            chapters.append(EbookFulltext.Chapter(
                index: index,
                name: title,
                sourcePath: chapterPath,
                text: text,
                html: html,
                css: EpubFallbackResources.stylesheets(in: html, chapterPath: chapterPath,
                                                       archiveURL: url, loaded: &stylesheets),
                charCount: text.count,
                segments: nil,
                resources: resources.isEmpty ? nil : resources,
                footnotes: footnotes.isEmpty ? nil : footnotes
            ))
            index += 1
        }

        var chapterIndices: [String: Int] = [:]
        for chapter in chapters {
            if let path = chapter.sourcePath, chapterIndices[path] == nil { chapterIndices[path] = chapter.index }
        }
        // Links into the middle of a chapter file keep their place; Rust reports where it is.
        func hasFragment(_ nodes: [EpubFallbackNavigation.Node]) -> Bool {
            nodes.contains { $0.fragment != nil || hasFragment($0.children) }
        }
        let fragmentPositions = hasFragment(navigation) ? EpubHeadingContents.fragmentPositions(url: url) : nil
        func entries(_ nodes: [EpubFallbackNavigation.Node], level: Int) -> [EbookFulltext.TocEntry] {
            nodes.map { node in
                let position = node.path.flatMap { path in
                    node.fragment.flatMap { fragmentPositions?["\(path)#\($0)"] }
                }.flatMap { $0 > 0.01 ? $0 : nil }  // A link at the top of the file is the chapter start.
                return .init(title: node.title, level: level, chapterIndex: node.path.flatMap { chapterIndices[$0] },
                             children: entries(node.children, level: level + 1),
                             heading: position.map { .init(title: node.title, position: $0) })
            }
        }
        let askRust = EpubHeadingContents.applies(to: navigation)
        var rustContents = askRust ? EpubHeadingContents.entries(url: url, chapters: chapters) : nil
        let navigationCount = EpubHeadingContents.count(navigation)
        let navigationChapters = navigationTitles.reduce(into: [String: Int]()) { result, entry in
            guard let index = chapterIndices[entry.key] else { return }
            result[entry.value] = min(index, result[entry.value] ?? index)
        }
        if rustContents == nil, !navigation.isEmpty,
           EpubHeadingContents.mayListSkippedFiles(chapterCount: chapters.count, contentsCount: navigationCount),
           let listed = EpubHeadingContents.skippedFileEntries(url: url, chapters: chapters,
                                                              navigationCount: navigationCount,
                                                              navigationChapters: navigationChapters) {
            rustContents = listed
            // A file the navigation does not name takes the name it has in the contents.
            func rename(_ entries: [EbookFulltext.TocEntry]) {
                for entry in entries {
                    if let position = chapters.firstIndex(where: { $0.index == entry.chapterIndex }),
                       chapters[position].sourcePath.map({ navigationTitles[$0] == nil }) == true {
                        chapters[position].name = entry.title
                    }
                    rename(entry.children)
                }
            }
            rename(listed)
        }
        var fulltext = EbookFulltext(
            jobId: bookId,
            bookTitle: opfInfo.title,
            bookAuthor: opfInfo.author,
            chapters: chapters,
            toc: rustContents ?? (navigation.isEmpty ? nil : entries(navigation, level: 1))
        )
        if askRust { fulltext.headingContentsChecked = true }
        fulltext.splitContentsChecked = true
        fulltext.unplacedRowsChecked = true
        fulltext.fragmentContentsChecked = true
        return fulltext
    }

}
