import Foundation

/// Swift face of the shared continuous-scroll model in `converter-core`
/// (`reader::continuous`). The model decides which chapters stay mounted and
/// which chapter/offset the viewport top is in; this type only moves JSON.
/// The transport is injectable so the reader seam can be exercised without
/// the embedded library, but production always uses the Rust implementation.
struct ReaderScrollPlanner {
    struct Position: Codable, Equatable {
        var chapter: Int
        var offset: Double
    }

    struct Window: Codable, Equatable {
        var first: Int
        var last: Int
        func contains(_ chapter: Int) -> Bool { (first...last).contains(chapter) }
        var chapters: ClosedRange<Int> { first...last }
    }

    let transport: (Data) throws -> Data

    private static let adapter = ConverterFFIAdapter.shared
    static let live = ReaderScrollPlanner { try adapter.readerScrollPlanJSON(request: $0) }

    private struct WindowRequest: Encodable {
        let op = "plan_window"
        let chapterCount: Int
        let position: Position
        let heights: [Double?]
        let estimate: Double
        let viewport: Double
    }
    private struct WindowReply: Decodable { let window: Window? }

    private struct ResolveRequest: Encodable {
        let op = "resolve"
        let window: Window
        let heights: [Double?]
        let estimate: Double
        let windowOffset: Double
    }
    private struct ResolveReply: Decodable { let position: Position }

    private struct OffsetRequest: Encodable {
        let op = "window_offset"
        let window: Window
        let heights: [Double?]
        let estimate: Double
        let position: Position
    }
    private struct OffsetReply: Decodable { let windowOffset: Double? }

    /// Chapters to keep mounted around `position`, or nil for an empty book.
    func planWindow(chapterCount: Int, position: Position, heights: [Double?], estimate: Double,
                    viewport: Double) throws -> Window? {
        try call(WindowRequest(chapterCount: chapterCount, position: position, heights: heights,
                               estimate: estimate, viewport: viewport), as: WindowReply.self).window
    }

    /// The chapter and chapter-relative offset at `windowOffset` points below the top of the window.
    func resolve(window: Window, heights: [Double?], estimate: Double, windowOffset: Double) throws -> Position {
        try call(ResolveRequest(window: window, heights: heights, estimate: estimate, windowOffset: windowOffset),
                 as: ResolveReply.self).position
    }

    /// Distance from the top of the window to `position`; nil when its chapter is not mounted.
    func windowOffset(window: Window, heights: [Double?], estimate: Double, position: Position) throws -> Double? {
        try call(OffsetRequest(window: window, heights: heights, estimate: estimate, position: position),
                 as: OffsetReply.self).windowOffset
    }

    private struct FollowRequest: Encodable {
        let op = "follow"
        let chapterCount: Int
        let window: Window
        let heights: [Double?]
        let estimate: Double
        let viewport: Double
        let windowOffset: Double
        let playing: Position
        let userScrolledRecently: Bool
    }
    private struct FollowReply: Decodable {
        let action: String
        let window: Window?
        let windowOffset: Double?
        let position: Position?
    }

    /// What narration follow should do. The user's deliberate scroll always holds; a spoken line already
    /// inside the viewport holds too, so a visible neighbour chapter is never "followed" again.
    enum FollowAction: Equatable {
        case hold
        case scrollTo(window: Window, windowOffset: Double, position: Position)
    }

    func follow(chapterCount: Int, window: Window, heights: [Double?], estimate: Double, viewport: Double,
                windowOffset: Double, playing: Position, userScrolledRecently: Bool) throws -> FollowAction {
        let reply = try call(FollowRequest(
            chapterCount: chapterCount, window: window, heights: heights, estimate: estimate, viewport: viewport,
            windowOffset: windowOffset, playing: playing, userScrolledRecently: userScrolledRecently),
            as: FollowReply.self)
        guard reply.action == "scroll_to", let window = reply.window, let offset = reply.windowOffset,
              let position = reply.position else { return .hold }
        return .scrollTo(window: window, windowOffset: offset, position: position)
    }

    private func call<Request: Encodable, Reply: Decodable>(_ request: Request, as _: Reply.Type) throws -> Reply {
        try JSONDecoder().decode(Reply.self, from: transport(JSONEncoder().encode(request)))
    }
}
