# Physical iPhone runs: waiting, supervised cases and iPhone Mirroring

Facts recorded on 2026-11-24 with the iPhone 16e (`44B2CFBD-2193-5086-8E8D-BF7A2876C321`, iOS 26) and the Intel Mac.
Execution authority stays in [execution policy](execution-policy.md).

## Preflight before any physical iPhone run
At least five sessions up to 2026-11-24 lost a device run before any test executed. Before building:
1. Ask Pietro once, in one message and before the build, for everything only a human can do: Developer Mode on, Settings >
   Developer > Enable UI Automation granted, the Mac trusted, Auto-Lock set to Never for the session, and iPhone Mirroring
   closed when the case drives SpringBoard. Never start the build and discover these afterwards.
2. Run through `scripts/device-workflow.sh`, which works like Xcode: it builds without depending on the phone, then leaves
   `xcodebuild test-without-building` running until the phone is unlocked (see "Waiting for the phone"). Do not ask Pietro
   to confirm the unlock.
3. Confirm the Xcode selection is the expected one (`xcode-select -p`, `DEVELOPER_DIR`) and that mise does not override it
   (see the toolchain section of the [execution policy](execution-policy.md)).
4. Rebuild the FFI through the repository task when Rust changed; never test against an older signed FFI copy.
5. iPhone jobs come first in the queue; while the phone is held, report why it is not running a test.

## The owner's input pauses UI automation
Rule (Pietro, 2026-12-13), for every UI automation on a device (tablet, A8, 16e, macOS app): when **his** touch or input is
detected, pause; after 30 s without any input of his, resume without asking.

- **macOS app.** Compile once (`xcrun swiftc scripts/mac_human_input_gate.swift -o <scratch>/gate`), run `gate watch` in the
  background for the whole automation session and run `gate wait` before **every** action. `wait` prints
  `PAUSED_FOR_OWNER_INPUT`, returns after 30 s without his input, and fails when no watcher is running. The watcher needs
  Input Monitoring for the terminal. It tells inputs apart by the event's source process id (hardware: 0). Do not use
  `HIDIdleTime`: posted keyboard and scroll events reset it (measured 2026-12-13). There is no macOS XCUITest target today.
  Not verified: input arriving through remote-control software (Universal Control, screen sharing), which may carry a
  process id and go unnoticed.
- **16e.** iOS gives the host and XCUITest no notice of a human touch and `devicectl` has no query for the app in front, so
  touches **cannot** be detected. There is no quiet period before a run starts (Pietro, 2026-12-14: by then the phone had
  locked again); after a launch that could not reach the foreground, the workflow waits 30 s. A test already running is
  not paused; the stop rules for a foreign app or alert still apply.
- **Android.** `getevent` on the touchscreen sees only physical touches (`adb input` and UIAutomator bypass `/dev/input`).

## Failure signatures
Map each new device failure to a row here so later runs apply the fix instead of rediscovering it.

| Symptom | Cause | Fix |
| --- | --- | --- |
| Test runner fails at start with a LocalAuthentication error (-1) | UI Automation not enabled/authorized on the phone | Pietro enables Settings > Developer > Enable UI Automation; ask before the build (preflight 1) |
| `WAITING_FOR_UNLOCK`, `passcodeRequired`, or the phone locks during the build | Auto-Lock while the build runs | Leave `xcodebuild` waiting; do not ask for a confirmation. Auto-Lock Never during supervised sessions |
| `CoreDeviceError 10004`, "Failed to get launch progress", "process identifier of the launched application could not be determined" before any touch | `-destination` without `arch=arm64` (`id=` alone). Confirmed 2026-12-01 on the 16e: the same `test-without-building -xctestrun` failed in about 3 s, before and after a reboot and with UI Automation on, and passed once the destination had `arch=arm64`. An app in front can cause the same message on 2026-11-27 runs | Pass `-destination 'platform=iOS,arch=arm64,id=<device>'` (see the `Bad CPU type` row). If it still fails, the workflow waits and launches again (`WAITING_FOR_FOREGROUND`) |
| "The test runner failed to initialize for UI testing (Timed out while enabling automation mode)" | Settings > Developer > Enable UI Automation is off (16e, 2026-12-13) | Pietro turns it on (preflight 1); run again at once |
| UI test stalls on the "Continue from where?" dialog | The resume prompt is an app dialog, not a system alert | Handle it explicitly in the test by accessibility identifier; interruption monitors only cover system alerts |
| UI test taps the wrong Play button | Label query matches more than one control | Query by accessibility identifier, scoped to the intended container |
| Device behavior does not match the Rust change | Stale signed FFI copy in the build products | Rebuild the FFI through the repository task, then rebuild the test bundle |
| Swift 6 actor-isolation errors surface during the device build | Isolation mismatch not caught before the device step | Fix with a Mac or CI build first; the device run is not the compiler check |
| Widget case cannot find the app icon or a widget gallery control | The app's widgets live in the Today View; walking the Home Screen is unnecessary | Run `testHomeWidgetsAreOnTheTodayView` (supervised case below) |
| "Activation point invalid and no suggested hit points" on a SpringBoard element | `isHittable` on an element on another page records a failure on iOS 26 | Decide by the element's frame |
| Every UI test fails at launch with `Bad CPU type in executable`, after xcodebuild warns `Using the first of multiple matching destinations` | The device offers `arm64e` and `arm64` destinations; `id=` alone picked `arm64e`, the products are `arm64` | Pass `-destination platform=iOS,arch=arm64,id=<device>` |
| `!pla` (561015905, `AVAudioSession.cannotStartPlaying`) together with a crash from another app (for example `com.atebits.Tweetie2`) | Another app is in the foreground or interrupting the runner's audio session | Have the device owner close the other app, then repeat only the affected XCUITests |
| `!pla` (561015905) from `AVAudioSession.setActive` in the XCUITest runner before `XCUIApplication.launch()` | The background test runner cannot start its own playback session | Trigger the simulated interruption in the foreground app's isolated test fixture and assert its transport transitions |
| Runner fails to initialize with `com.apple.sharing.authentication` error 12 | iPhone Mirroring is open on the Mac, so the phone refuses the automation session | Close iPhone Mirroring and rerun; report it at once instead of waiting |

## Waiting for the phone
`scripts/device-workflow.sh` never needs a human to say the phone is ready, and it does not poll for the unlock itself
(when it did, the phone locked again between the poll and the launch). Both waits are bounded by `DEVICE_UNLOCK_WAIT_SECONDS`
(default 30 min each):

- **Locked** (`WAITING_FOR_UNLOCK`, printed once): the build runs anyway, then `xcodebuild test-without-building` is
  started and runs the tests the moment the phone unlocks. It gets `-destination-timeout`, without which it gives up on an unavailable phone
  (exit 70, "Timed out waiting for all destinations"). Its timeout includes the unlock wait. During a `test` run the
  heavy native lease is released meanwhile and taken back to collect the evidence.
- **App cannot come to the front** (`WAITING_FOR_FOREGROUND`): `devicectl` is not used to ask which app is in front, because
  we know of no query for it. Instead, when every error of a test launch is "Failed to get launch progress … could not be
  determined" and no test passed, nothing was touched: the workflow waits 30 s, checks the lock again and launches again
  without rebuilding. It deletes the result bundle of that launch unread, because it may hold a recording of another app.
  Any other test failure ends the run at once.

If the timeout ends an `xcodebuild` that was still asking to unlock and no test case started, the workflow launches it
again while the wait budget lasts.

If another job owns the lease, the workflow waits up to `EPUB_NATIVE_WAIT_SECONDS` (one `WAITING_FOR_LEASE` line). When a
wait times out the report says `blocked`; re-enqueue the same run. Tests still touch
only our app, and a case that finds another app or a system alert in front still stops.
Not verified on a device: that the second launch succeeds once the other app leaves the front.

## Supervised case: `HomeWidgetGalleryUITests` (widgets on the Today View)
Facts measured on the 16e (iOS 26, pt-BR) on 2026-11-24 and confirmed by the owner: the EpubToMp3 widgets live on the **Today
View** (the page to the left of Home Screen page 1), not behind Edit Home Screen; the app icon is on Home Screen page 2. The
case `testHomeWidgetsAreOnTheTodayView` goes to the Today View, attaches a screenshot, the SpringBoard hierarchy and the list of
elements labelled "EpubToMp3", and asserts there is at least one. It needs the app already running in the foreground, so the
workflow alone cannot pass it:
1. Export `TEST_RUNNER_EPUB2MP3_WIDGET_GALLERY=1` and `EPUB2MP3_WIDGET_GALLERY=1` and run the workflow once for
   `EpubToMp3UITests/HomeWidgetGalleryUITests/testHomeWidgetsAreOnTheTodayView` (audited as `@ui-test`). It builds and installs,
   then ends with "XCTest did not verify an executed passing test": expected (the supervisor has not launched the app).
2. Run `TEST_RUNNER_EPUB2MP3_WIDGET_GALLERY=1 mise exec -- ruby scripts/native_job.rb build -- xcodebuild test-without-building
   -xctestrun ios/EpubToMp3/.build/Build/Products/EpubToMp3_iphoneos26.2-arm64.xctestrun -destination id=<xcodeDeviceID from
   the report> -only-testing:EpubToMp3UITests/HomeWidgetGalleryUITests/testHomeWidgetsAreOnTheTodayView
   -parallel-testing-enabled NO -resultBundlePath <new>`.
3. As soon as the log prints the test case start, `xcrun devicectl device process launch --device <id> com.pietrocode.epubtomp3`
   (the case waits 12 s for the app to be in the foreground). The phone must stay unlocked and untouched (~1 min).
4. Close the app afterwards (`devicectl device process terminate --pid`).
Lessons from the iterations: on iOS 26 `isHittable` on an icon that is on another page RECORDS a failure ("Activation point
invalid"): decide by frame; Edit Home Screen's former "+" is a button labelled Editar/Edit; a cold device build can exceed the
workflow's 30 min build limit on this Mac (the next one is incremental).

## iPhone Mirroring (the owner had it active)
- Ran fine with Mirroring active: the unit tests (`EpubToMp3Tests`) and the UIKit presentation tests run through the
  workflow: `RemoteButtonModeRowTests` 1/1 and `ModelsLanguagesScreenIOSTests` 2/2.
- Widget case with Mirroring closed: the 2026-11-24 14:50 recording shows the icon visible on Home Screen page 2 while the
  old gallery walk swiped past it into the App Library, so that failure was the test's timing. Whether Mirroring contributed
  to the earlier morning failure was not established. The Today View case passed on 2026-11-24 16:51 (23 s).
- The Today View case proves the widgets are present; it does not check their layout.
- Not verified: whether Mirroring affects `lockState` (`passcodeRequired`) or the wait for an unlock. The waits seen on
  2026-11-24 happened before Mirroring was known to be active.

## On-device logs (bounded)

Every client writes one rotating JSON-lines log, owned by `converter_core::device_log`: at
most 5 files of 2 MiB (`device.log`, `device.log.1` .. `.4`), in a `device-logs` directory
inside the app-private data folder. Lines are `{t, client, component, event, fields}`; book
text, secrets and absolute paths are redacted by the core. Pull it when Pietro reports a bug:

- Script: `ruby scripts/pull_device_logs.rb android <serial> [out]`, `ios <device-id> [out]`
  or `local [out]`.
- iPhone: `xcrun devicectl device copy from --device <id> --domain-type appDataContainer
  --domain-identifier <bundle-id> --source "Library/Application Support/device-logs"
  --destination <dir>`.
- Android: `adb -s <serial> exec-out run-as <package> cat files/device-logs/device.log`
  (needs a debuggable build; a release build exposes the file only through the in-app
  export).
- Mac/Linux: the same `device-logs` folder under the app data directory
  (`~/.local/share/com.epubtomp3.flutter_app/device-logs` on Linux).

FFI for Swift wiring: `converter_device_log_open_v1(dir, client)` once per launch, then
`converter_device_log_append_v1(component, event, fields_json)`, `converter_device_log_flush_v1()`
when backgrounding and `converter_device_log_path_v1()` (free with `converter_string_free`).
