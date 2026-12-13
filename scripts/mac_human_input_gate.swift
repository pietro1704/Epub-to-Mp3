// Pauses macOS UI automation while the owner uses the Mac.
//
//   watch            listen-only event tap; records the owner's last input (run in the background)
//   wait             return only after 30 s without the owner's input (call before every action)
//   self-test        check the rules
//
// Hardware events carry source process id 0; events posted by automation carry the poster's id.
// HIDIdleTime cannot be used: posted keyboard and scroll events reset it.
import CoreGraphics
import Foundation

let quietSeconds: TimeInterval = 30
/// The watcher rewrites its state at least this often; an older one means nobody is watching.
let staleSeconds: TimeInterval = 5
let statePath = ProcessInfo.processInfo.environment["EPUB_HUMAN_INPUT_STATE"]
    ?? NSTemporaryDirectory() + "epubtomp3-human-input"

func isOwnerInput(sourcePID: Int64) -> Bool { sourcePID == 0 }

struct State: Equatable {
    var lastInput: TimeInterval
    var heartbeat: TimeInterval

    var text: String { "\(lastInput) \(heartbeat)" }

    init(lastInput: TimeInterval, heartbeat: TimeInterval) {
        self.lastInput = lastInput
        self.heartbeat = heartbeat
    }

    init?(_ text: String) {
        let values = text.split(separator: " ").compactMap { TimeInterval($0) }
        guard values.count == 2 else { return nil }
        self.init(lastInput: values[0], heartbeat: values[1])
    }
}

enum Decision: Equatable { case proceed, pause(TimeInterval), noWatcher }

func decide(_ state: State?, now: TimeInterval) -> Decision {
    guard let state, now - state.heartbeat <= staleSeconds else { return .noWatcher }
    let left = quietSeconds - (now - state.lastInput)
    return left > 0 ? .pause(left) : .proceed
}

func read() -> State? { (try? String(contentsOfFile: statePath, encoding: .utf8)).flatMap(State.init) }

var lastInput: TimeInterval = 0

func save() {
    let state = State(lastInput: lastInput, heartbeat: Date().timeIntervalSince1970)
    try? state.text.write(toFile: statePath, atomically: true, encoding: .utf8)
}

func watch() -> Never {
    guard CGPreflightListenEventAccess() else {
        fputs("Input Monitoring is not granted to this terminal.\n", stderr)
        exit(2)
    }
    // A new watcher knows nothing about the past, so it starts with a full quiet period.
    lastInput = Date().timeIntervalSince1970
    let types: [CGEventType] = [.keyDown, .flagsChanged, .mouseMoved, .leftMouseDown, .rightMouseDown,
                                .otherMouseDown, .leftMouseDragged, .rightMouseDragged, .scrollWheel]
    let mask = types.reduce(CGEventMask(0)) { $0 | (1 << $1.rawValue) }
    let callback: CGEventTapCallBack = { _, type, event, _ in
        // A disabled tap may have missed input: count it as input.
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput
            || isOwnerInput(sourcePID: event.getIntegerValueField(.eventSourceUnixProcessID)) {
            lastInput = Date().timeIntervalSince1970
            save()
            if let tap, type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                CGEvent.tapEnable(tap: tap, enable: true)
            }
        }
        return Unmanaged.passUnretained(event)
    }
    tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .listenOnly,
                            eventsOfInterest: mask, callback: callback, userInfo: nil)
    guard let tap else {
        fputs("Could not create the event tap.\n", stderr)
        exit(2)
    }
    CFRunLoopAddSource(CFRunLoopGetCurrent(), CFMachPortCreateRunLoopSource(nil, tap, 0), .commonModes)
    save()
    Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in save() }
    CFRunLoopRun()
    exit(0)
}

var tap: CFMachPort?

func wait() -> Never {
    var announced = false
    while true {
        switch decide(read(), now: Date().timeIntervalSince1970) {
        case .proceed:
            exit(0)
        case .noWatcher:
            fputs("No watcher is running: start `watch` first. Do not automate blind.\n", stderr)
            exit(1)
        case .pause(let left):
            if !announced { print("PAUSED_FOR_OWNER_INPUT"); fflush(stdout); announced = true }
            Thread.sleep(forTimeInterval: min(left, 1))
        }
    }
}

func selfTest() -> Never {
    let checks: [(String, Bool)] = [
        ("hardware input is the owner's", isOwnerInput(sourcePID: 0)),
        ("posted input is not", !isOwnerInput(sourcePID: 4242)),
        ("quiet for 30 s proceeds", decide(State(lastInput: 70, heartbeat: 100), now: 100) == .proceed),
        ("recent input pauses for the rest", decide(State(lastInput: 90, heartbeat: 100), now: 100) == .pause(20)),
        ("a dead watcher never proceeds", decide(State(lastInput: 0, heartbeat: 90), now: 100) == .noWatcher),
        ("no watcher never proceeds", decide(nil, now: 100) == .noWatcher),
        ("state round trip", State(State(lastInput: 1.5, heartbeat: 2).text) == State(lastInput: 1.5, heartbeat: 2)),
    ]
    let failed = checks.filter { !$0.1 }
    failed.forEach { fputs("FAIL: \($0.0)\n", stderr) }
    exit(failed.isEmpty ? 0 : 1)
}

switch CommandLine.arguments.dropFirst().first {
case "watch": watch()
case "wait": wait()
case "self-test": selfTest()
default:
    fputs("usage: mac_human_input_gate watch|wait|self-test\n", stderr)
    exit(64)
}
