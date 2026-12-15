import Foundation
import Darwin

/// Swift face of the Rust on-device log (bounded, rotating, redacting JSON lines).
/// Events carry identifiers, counters and error text only, never book text.
/// Every call is a no-op until `open` succeeds or when the library has no log symbols.
enum DeviceLog {
    static let directoryName = "device-logs"

    private typealias Open = @convention(c) (UnsafePointer<CChar>?, UnsafePointer<CChar>?) -> Int32
    private typealias Append = @convention(c) (UnsafePointer<CChar>?, UnsafePointer<CChar>?, UnsafePointer<CChar>?) -> Int32
    private typealias Flush = @convention(c) () -> Int32

    private static func symbol<T>(_ name: String, as: T.Type) -> T? {
        guard let handle = ConverterFFIAdapter.shared.handle else { return nil }
        return dlsym(handle, name).map { unsafeBitCast($0, to: T.self) }
    }

    private static let append = symbol("converter_device_log_append_v1", as: Append.self)
    private static let pageLock = NSLock()
    private static var lastPage: String?

    static var defaultDirectory: URL {
        ApplicationSupportRoot.url().appendingPathComponent(directoryName, isDirectory: true)
    }

    @discardableResult
    static func open(directory: URL = defaultDirectory) -> Bool {
        guard let open = symbol("converter_device_log_open_v1", as: Open.self) else { return false }
        #if os(macOS)
        let client = "macos"
        #else
        let client = "ios"
        #endif
        return open(directory.path, client) == 0
    }

    /// The launch step both app delegates share.
    static func start() {
        open()
        log("app", "launch")
    }

    static func log(_ component: String, _ event: String, _ fields: [String: Any] = [:]) {
        guard let append,
              let data = try? JSONSerialization.data(withJSONObject: fields) else { return }
        _ = append(component, event, String(decoding: data, as: UTF8.self))
    }

    /// The reader refreshes its page indicator far more often than the page changes.
    static func readerPage(_ indicator: String?) {
        guard let indicator else { return }
        pageLock.lock()
        let changed = indicator != lastPage
        lastPage = indicator
        pageLock.unlock()
        if changed { log("reader", "page", ["indicator": indicator]) }
    }

    static func flush() {
        _ = symbol("converter_device_log_flush_v1", as: Flush.self)?()
    }
}
