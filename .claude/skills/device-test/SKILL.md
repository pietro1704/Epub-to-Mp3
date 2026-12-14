---
name: device-test
description: Run a physical iPhone test with the preflight checks first, and report red-to-green evidence or one human-only blocker.
---

# Physical iPhone test

Read `docs/agents/device-supervised-runs.md` (preflight and failure signatures) and
the execution policy. Then:

1. Preflight: send Pietro one message listing every one-time human-only setup still
   needed (UI Automation, Auto-Lock Never, Mirroring closed, trust). Do not ask him
   to confirm an unlock.
2. Build and run through `scripts/device-workflow.sh`; rebuild the FFI if Rust
   changed. The build does not depend on the phone.
3. Never poll for the unlock or add a quiet period before the launch: build first, then leave
   `xcodebuild test-without-building` running, which starts the test the moment the phone unlocks. The
   workflow does this (`WAITING_FOR_UNLOCK` is only a notice; `WAITING_FOR_FOREGROUND` still relaunches).
4. Run the focused case (`-only-testing`). On failure, match the failure-signature
   table, apply the known fix and retry; add a row for any new signature.
5. Report the red and green results with log excerpts and the result bundle path,
   close the app on the device, and never leave the phone idle without saying why.
