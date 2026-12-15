# Execution policy

This is the current execution and delivery policy. Historical campaign entries
remain in Git history; dates and older permissions are not additional rules.
Current explicit user instructions take precedence. Read the relevant task
before executing it through `mise run`; use managed tools through `mise exec`.

## Scope and platforms

Preserve unrelated edits, app data, books, models, caches and evidence. Record
concrete requests and actual acceptance evidence in local `TODO_APP.md`; keep
session plans, handoffs and private instruction overlays out of published diffs.
Inspect branch/status and the relevant diff before implementation, except when
the user explicitly defers Git until a current app-validation journey ends.

This Mac is for the Apple ecosystem only (macOS, iOS, iPadOS and their tooling):
Apple builds and app validation run here. Everything Flutter (Windows, Linux and
Android/Samsung) builds, tests and generates artifacts on Arch or in GitHub CI,
never on this Mac: do not install or run the Flutter/Dart SDK, Gradle/Android
tooling or a Windows toolchain here. A Flutter edit made on this Mac is validated
by Arch or CI, and reading a CI log is not running that platform locally.
Android work remains paused until the user resumes it. Separately authorized Mac
and Arch work may run concurrently; shared Rust has one named editing owner. Focused CLI/Web
checks may run on Mac; start Web tests with at most two workers. Host scripts are
Ruby; their fixture-only host tests may run on Mac.

Use the smallest check that proves the requested behavior. Reuse artifacts only
after matching source, toolchain, lockfile, target and build flags. Explain a
necessary dependency rebuild before starting it. First audit verified retained
packages in linked worktrees and trusted producer artifacts on GitHub. Retain
the complete authenticated package and receipt outside disposable download
staging; revalidate source/build identity and payload on every reuse. Swift or
documentation changes alone do not require rebuilding an unchanged Rust runtime.
For dependencies, runtimes, libraries and tools, including Piper, first reuse
verified local artifacts or find compatible binaries from trusted publishers.
Verify source, platform and architecture. Pietro does not supply these binaries;
do not ask him whether one exists or request confirmation to compile when no
suitable artifact is available. Build through the guarded project tasks within
the authorized scope, preserving immutable model artifacts.
Final application targets such as EpubToMp3 may also be built within that scope.
A narrow validation request ends after its visible app journey
and focused checks; expand only for a concrete failure or unresolved acceptance
condition.

## CI-first evidence

GitHub Actions is the default place to build and test; the Mac (8 GiB Intel) and
Arch (2 cores/4 threads, 7 GiB) are too weak to be the bottleneck. After pushing a branch,
get build, unit, iOS Simulator, Rust, Flutter and Windows evidence from CI:

```sh
scripts/ci_branch_evidence.sh <branch> [scope] [filter]
```

`scope` is `auto` (default: the PR gate's own diff classification against
`master`), `apple`, `rust`, `flutter`, `android`, `rails`, `all` or `windows`;
`filter` is a comma-separated `EpubToMp3Tests` class list for the iOS Simulator
job. The script dispatches `ci.yml` (`workflow_dispatch`) on the pushed head, so
it runs the same jobs as the PR gate, ends with the `PR gate` job, prints the run
URL and per-job results, test counts and artifact links (also written to the run
summary), and exits non-zero on failure. It needs only bash and `gh`, on Mac or
Arch. The branch must be based on a `master` that has the `scope` input.

- Iterate locally in ONE warm worktree per agent: `git switch` between cards
  and keep DerivedData, `.build` and `target` so builds stay incremental. Test
  on the 16e, macOS or Arch device as fits (visible-app checks, device runs,
  quick single-file iteration). Do not run the whole local suite to collect
  pre-PR test evidence; that is CI's job.
- Focused pre-push check (Pietro, 2026-12-10). Before every push, run only the
  tests of the code you changed: the Dart/Rust/web test file or crate on the
  Arch (`flutter test test/<file>_test.dart`, `cargo test -p <crate>`), and on
  the Mac only the touched `EpubToMp3Tests` class (`-only-testing`), under the
  heavy lease. It must compile and pass before the push. CI still holds the
  proof. Two 20-minute red CI rounds on 2026-12-10 came from a test file that
  did not compile (#2445) and a regression in the same screen's test class
  (#2447).
- The exact-head `PR gate` is the build/test evidence (Pietro, 2026-11-25): do
  not repeat the same jobs in a branch run before opening the PR. Dispatch a
  branch-evidence run only to prove a regression test red before its fix
  (narrowest `scope` and `filter`; cite the run URL in the PR body), or for
  evidence the gate does not produce, such as an iOS Simulator test class
  outside the default list or visual evidence required before opening.
- Branch-evidence runs use their own concurrency group and never cancel PR-gate
  runs. A pushed branch still ends in a PR or is deleted; drafts stay forbidden.

### Throughput and scheduling

Pietro, 2026-11-24: maximum speed on the Mac and the Arch without so much
parallelism that context switches and swap slow things down; no agent, terminal
or device stays idle.

- One heavy job per host at a time: the heavy lease on the Mac, and on the Arch
  one `cargo`/`flutter`/`gradle` build by convention. Compiler jobs inside it:
  - Mac (4 cores, 8 threads, 8 GiB): 3, passed as a flag (`cargo -j 3`,
    `xcodebuild -jobs 3`), or 2 when swap passes 3 GiB or available memory falls
    below 1.5 GiB. `CARGO_BUILD_JOBS=3` has no effect through
    `scripts/native_job.rb`, which overrides it (see
    [Native safety](#native-safety)).
  - Arch (i5-5200U: 2 cores, 4 threads, 7.6 GiB): 3 compiler jobs, the default
    `scripts/native_job.rb` gives any local Linux host (Pietro, 2026-12-03; the
    Flutter Linux build left 4.9 GiB free). The Flutter desktop, Android JNI and
    CMake runtime drivers take it from `NativeJob.local_build_jobs`. Gradle
    `--max-workers=2`, `flutter test --concurrency=2`.
  Hyperthreads and a second heavy job lose more to swap and context switches
  than they gain.
- Priority: (1) a device step while Pietro holds the device; (2) work that blocks
  a PR; (3) the next card. Prepare device runs first (build-for-testing,
  install, prerequisites such as Developer Mode and UI automation), and ask
  Pietro to unlock only for the on-device step.
- GitHub Actions is the parallel compute. Open the PR ready with auto-merge and
  start the next card in the same turn; there is no cap on your own PRs waiting
  on CI (Pietro, 2026-11-28). Remove a PR's worktree only after its CI passed and
  it merged.
- Agents never wait for CI (Pietro, 2026-12-10). Commit every file, open the PR
  ready with `gh pr merge --auto --squash`, report it and end the turn; do not
  poll or sleep on checks. Only the coordinator watches open PRs, with one
  background loop that reports each new failure once per PR head and keeps
  watching the others while the fix is under way; it fixes the failure or sends
  the exact failing line to the PR's author.
- Notify the coordinator through herdr (Pietro, 2026-12-10). When an agent on
  either host finishes a card, a PR or a delegated step, it prompts the
  coordinator's pane (`herdr agent prompt <pane> '...'`, with
  `herdr --machine mac` from the Arch) with the PR, head SHA and local test
  result. The coordinator does not wait on or poll other panes.
- Batch device installs (Pietro, 2026-12-10). Install `master` on the 16e,
  tablet, A8, macOS and Linux once per batch of related merges, when the PRs
  that belong together have merged, not after every single merge. Install at
  once when Pietro needs a merged fix on a device or a device run needs it.
- Light work (editing, `gh`, reviews, docs) runs next to the heavy job and never
  starts a second compiler.
- Other projects' background jobs on these hosts (for example course
  transcription) run only while the heavy lease is free, at background
  priority, with at most two threads, and pause under memory pressure.
- Usage caps win over every never-idle rule (Pietro, 2026-11-25): when the
  usage guard or tier says pause, `RED` or `STOP`, an idle agent or device is
  correct.
- Devices never idle: the tablet runs the device-farm loop (regression, playback
  soak, monkey) whenever no worker holds it, and the A8 joins when Pietro is
  not using it. Each device shows exactly one EpubToMp3 app; test builds leave no
  second launcher icon and are closed after each run.
- Every agent is proactive (Pietro, 2026-12-10). When its current step ends,
  an agent on either host takes the next open `TODO_APP.md` card it can do on
  its own host, claims it on the board and starts, without waiting to be
  assigned or asked. It also runs automated tests on the real devices (16e,
  macOS, tablet, A8, Linux) as soon as a device is free and a merged change
  needs device proof, following the device and safety rules above. It asks
  Pietro only for a decision or a human-only step, and meanwhile continues
  with other cards.
- The coordinator keeps each worker's board queue at least two cards deep, so a
  worker takes its next card without waiting. It does not poll for idle workers
  ([token economy](mac-arch-collaboration.md#token-economy)).

### Cache policy

The repository's GitHub Actions cache limit is 10 GB and eviction is LRU, so a
flood of one-off entries pushes the hot master caches out.

- Seed on master: only master writes the Rust (`rust-build-v1-*`, per target
  namespace), Simulator library, Flutter and apt caches. Other refs restore
  master's through the `rust-build-cache` action and never save. The scheduled
  `CI cache seed` workflow and post-merge validation keep the macOS caches warm.
- Keep keys stable and shared: key on toolchain identity and lockfiles, not on
  source hashes, and give every key a `restore-keys` prefix. A new key family
  needs a size estimate in its PR; keep total usage under 9 GB.
- `Cache cleanup` deletes caches of closed PRs and deleted branches when a PR
  closes (and on a schedule); `scripts/ci_cache_cleanup.sh [--dry-run]` does
  the same by hand. It never touches master. Check usage with
  `gh api repos/<owner>/<repo>/actions/cache/usage`.

### Rust build reuse

Three layers keep a host from recompiling `converter-ffi` on every install.

- **Prebuilt FFI.** `.github/workflows/ffi-prebuilt.yml` builds macOS x86_64,
  iOS device and iOS Simulator x86_64 (best effort) and publishes them to the
  rolling `ffi-prebuilt` release as `ffi-<target>-<profile>-<key>.tar.gz` plus a
  `.sha256`, with the eSpeak data as `espeak-data-<key>.tar.gz`. The key hashes
  `Cargo.*`, `.cargo`, `crates/`, `native/`, the Rust pin in `mise.toml`, the
  recipe constants, features and profile (not docs or crate tests). The mise
  tasks `converter-ffi:build`, `converter-ffi:ios-device` and
  `converter-ffi:ios-simulator` (Intel) run `scripts/ffi_prebuilt.rb ensure`
  first: it downloads with `gh`, verifies the sha256, the manifest, per-file
  hashes and the Mach-O CPU, installs atomically and writes a `.prebuilt.json`
  stamp. A miss, offline run or failed check exits 1 and the task compiles
  locally as before. `EPUB2MP3_FFI_PREBUILT=0` skips it. Assets hold no secrets;
  only master publishes. Linux and Android are not published yet.
- **sccache.** Opt in by presence: install it per host with
  `mise use -g sccache@latest` (not a project tool; `brew install sccache`
  compiles Rust on the Mac). `mise.toml` sets `RUSTC_WRAPPER` and
  `SCCACHE_CACHE_SIZE` (10G macOS, 20G elsewhere) through
  `scripts/rust_cache_env.sh`; `EPUB2MP3_SCCACHE=0` disables it for one command
  and a caller's own `RUSTC_WRAPPER` wins.
- **One `target` per host.** `mise run worktree:add -- PATH BRANCH [BASE]` (or
  `worktree:link-target` in an existing worktree) makes the worktree's `target`
  a symlink to the primary checkout's `target`. Compilers still serialize under
  the `native_job` lease and Cargo's own directory lock. Workspace crates may
  rebuild per worktree; dependencies are shared. A non-empty `target` is never
  replaced.

### Actions event policy

GitHub began blocking `pull_request_target` by default on public repositories
on 2026-12-02. Cache cleanup and Merge eligible pull requests execute scripts
from the trusted default branch. The active repository policy allows their
triggers using exact workflow paths. See the
[GitHub default policy](https://docs.github.com/en/actions/reference/security/securely-using-pull_request_target#default-policy-for-pull_request_target).

Keep the policy in repository settings in sync with
[`pull-request-target.json`](../../.github/policies/pull-request-target.json).
An administrator can list policies with
`gh api repos/{owner}/{repo}/actions/policies` and create this policy when absent.

```sh
gh api --method POST 'repos/{owner}/{repo}/actions/policies' \
  --input .github/policies/pull-request-target.json
```

To update it, use `PUT` on the same endpoint with the policy ID appended.
Verify the active policy with the API and look for jobs on the next
`pull_request_target` run for each workflow.

## Apple toolchain

Use Xcode 26.3 for the physical iPhone 16e by default, as explicitly requested
by Pietro. Set `IOS_DEVICE_ID=44B2CFBD-2193-5086-8E8D-BF7A2876C321` before
invoking managed device build, run or test commands; `scripts/xcode_build_paths.rb`
then selects `/Applications/Xcode-26.3.0.app/Contents/Developer`. This is a
persistent device-specific choice. Reuse the verified iOS Rust package when its
source/build inputs match; selecting the app toolchain does not authorize a
dependency rebuild, runtime download or Simulator execution.

Required reader Simulator acceptance uses iPhone SE (1st generation), iOS 15.2
and Xcode 26.3, as explicitly selected by Pietro on 2026-11-05. Since 2026-11-23,
any SE1 run (boot, install or test) needs Pietro's explicit permission for that
run and happens only while he is actively using the Mac, because it can crash
the host. Without it, record the SE1 part as a question for Pietro and accept
on macOS meanwhile. The Arch host, the Galaxy A8 and the Galaxy tablet (SM_X620)
stay powered with the Mac. Use them freely for Android, tablet, Linux and
Windows checks; adb reaches them from the Arch host outside ai-jail. Keep only the
iOS 15.2 and 26.2 runtimes. Local macOS and iOS builds default to Xcode 26.3
through `DEVELOPER_DIR` and `scripts/xcode_build_paths.rb`. Hosted CI stays on
Xcode 16.4, which its prebuilt artifact receipts require. Preserve any installed
Xcode 16.4 and do not change the global selection.

The system Command Line Tools selection uses Xcode 26.3 for terminal and
Homebrew compatibility. Preserve that selection. `DEVELOPER_DIR` overrides it
inside a project command; inspect the global selection with
`env -u DEVELOPER_DIR xcode-select -p` when distinguishing the two.

## Native safety

Pietro ordered on 2026-11-22 ("remova todos os guards. pode deixar isso
definitivo") that every native host guard on this Mac (Intel i5-8259U, 8 GiB) be
removed, permanently. Host load, memory pressure, thermal limits, foreign
compilers, swap, the compressor, free-space floors and Simulator/SimMetalHost
state no longer refuse, delay or stop any native job, and the former Intel
Simulator quarantine no longer exists. They remain readings: they are written to
the job's log and to the flight recorder as notes ("advisory, not a refusal"),
and never change an exit status.

What remains is correctness, not host protection:

- Every Mac compiler invocation still goes through `scripts/native_job.rb build`
  (or the task wrapper that calls it). Off GitHub-hosted runners the wrapper sets
  `CARGO_BUILD_JOBS` and `CMAKE_BUILD_PARALLEL_LEVEL` to the host default,
  replacing the caller's values: 1 on the Mac and in self-hosted or copied CI
  environments, 3 on a local Linux host (Arch). `EPUB_NATIVE_BUILD_JOBS=<n>`
  overrides that default off hosted runners, and an explicit `-j`/`--jobs` flag
  is not refused; use either for the job count in
  [Throughput and scheduling](#throughput-and-scheduling). Hosted runners keep
  their allowance (up to 4, or a lower `CARGO_BUILD_JOBS`).
- One host lease, `/tmp/epub2mp3.heavy-job.lock`, serializes jobs that write the
  same DerivedData, Cargo target, `.build` and ONNX Runtime trees for all
  worktrees and sessions: compiler, Simulator and heavy host-suite jobs. It stays
  because two writers in one output tree corrupt or lock each other (Xcode's build
  database, CMake trees, packaging output), not to protect the host. A busy lease
  is the only refusal left (exit 75); `--wait SECONDS` or
  `EPUB_NATIVE_WAIT_SECONDS` (whole seconds; any other value fails) queues for it,
  and never poll it in a loop. Every job keeps the lease's open file description,
  so the lock lasts as long as the load does. `mise run native:status` prints the
  holder record (PID, phase, state, program, task, start, checkout, session, job
  process group; never arguments or paths), the processes that keep the file open
  and one host reading with its notes; it never takes the lock. A reboot empties
  `/tmp` and the next job recreates the file.
- `config/mac-build-budget.json` holds the advisory thresholds and the readings
  behind them (`advisory`), and `warn_free_gib` (5). `mise run build:storage --
  /path/to/output` prints the free-space note for a destination. `mise run
  clean:build` still removes only superseded Mac DerivedData and still refuses
  while a job holds the lease or a compiler runs, because deleting a cache under a
  running build corrupts it. Keep compatible caches across worktrees. Verify with
  `mise run build:storage:test`.
- Children start at niceness 10 (a judgment call, not measured). While a job
  runs, one line every 30 seconds (load, swap, compressor, memory pressure,
  thermal limits, notes, top three processes by CPU, the holder) goes to
  `.reports/native-flight-recorder/flight.jsonl` in the main checkout, at most
  five files of 1 MiB, readable by their owner only and without arguments or
  absolute paths. The first line of a job records boot time, the EFI
  `StartupPowerEvents` value and the newest panic report, the baseline a later
  incident is compared with.
- Simulator work runs through `native_job.rb simulator` or the
  `ios:simulator:supervised` session in [Simulator safety](../simulator-safety.md).
  The session keeps its own bounds (identity checks, heartbeat, stage and session
  deadlines, verified shutdown) and records resource readings as notes.

The host had an x86 CPU CATERR on 2026-11-19 (history below) and recurrent
`SimMetalHost` / `IGGuC.cpp:2913` kernel panics before that. The removed guards
were never proven to prevent either, and removing them is not proven to cause
more. Neutrally: that risk is now accepted by Pietro. After any new host kernel
panic, report it, preserve the Apple report and execution evidence (copy them out
of `/tmp` first) and say which jobs ran before it. Stopping other work is
recommended, not enforced; the flight log and `mise run native:status` give the
state.

Operational pitfalls observed in the November 2026 campaign:

- Run supervisors and host tools with the managed Ruby from mise. macOS system
  Ruby 2.6 lacks `filter_map` and fails before boot.
- Keep queue variables such as `EPUB_NATIVE_WAIT_SECONDS` on the outer guard
  only; fixtures that inherit them time out.
- After a second identical lease refusal, diagnose the holder with
  `mise run native:status` instead of queueing the same attempt again.
- Report disk from `df` or `diskutil`. Finder counts purgeable space. A
  supervised SE1 run consumed about 3 GiB.
- When storage is low, the agent may prune only reproducible caches under the
  lease and must verify retained artifact hashes before and after.
- A locked 16e never aborts a device run. The workflow polls `lockState` every
  5 s (at preflight and again before the test step) for up to
  `DEVICE_UNLOCK_WAIT_SECONDS` (default 1800), prints one
  `WAITING_FOR_UNLOCK device=<id> since=<UTC>` line to stderr, reports
  `waiting_for_unlock`, and continues by itself once the device unlocks; only
  the timeout marks the run `blocked`. When that line appears, alert Pietro once;
  do not relaunch. Run the command in the background, not under `nohup` or `&`.
  The device unified log requires root (exit 77); record it as unobservable.

### Host incident of 2026-11-19 21:35 BRT (2026-11-20 00:35 UTC): x86 CPU CATERR

Each time below is BRT (UTC-3) on 2026-11-19 followed by UTC; from 21:00 BRT on,
the UTC date is 2026-11-20. Established from the Apple report, the unified log
and session transcripts (retained in the local incident evidence directory, not
in Git):

- The Apple report is stamped 21:35:04 BRT (00:35:04 UTC). The T2's own clock in
  it reads 21:34:29 BRT (00:34:29 UTC) for `x86 CPU CATERR detected`. There is
  no macOS panic log; the report describes bridgeOS only and names no macOS
  process.
- The last persisted macOS activity is 21:33:34 BRT (00:33:34 UTC). No
  thermal-pressure change was logged after 21:12:14 BRT (00:12:14 UTC) and no
  memory-pressure event after 20:53 BRT (23:53 UTC); the kernel log of the last
  seven minutes shows no storage or driver error.
- No native build was running. The last guarded job, a full Mac test suite,
  ended at 21:10:31 BRT (00:10:31 UTC); an iOS build started at 21:11:14 BRT
  (00:11:14 UTC) exited with an error after 1.7 seconds and its watcher did not
  notice. OS thermal pressure was Nominal from 21:12:14 BRT (00:12:14 UTC) on.
  Its only Heavy reading after 20:30 BRT (23:30 UTC), at 21:00:06 BRT (00:00:06
  UTC), fell while a complete host contract suite from another session
  overlapped the Rust step of a guarded Mac test run.
- The next boot, at 21:36:22 BRT (00:36:22 UTC), logged
  `Previous shutdown cause: -63` and EFI `StartupPowerEvents 0x4f` (PWROK,
  SYS_PWROK, THRMTRIP#, SYS_RESET#, general reset). No earlier boot is retained
  for comparison, so the THRMTRIP# flag is not attributed.
- The T2 report of 2026-11-18 20:03 BRT (23:03 UTC) was a forced power-off after
  a stalled shutdown, not a CATERR.
- A report with the same panic string was supplied on 2026-10-16. It is no
  longer retained on this host; the two reports were not compared, so a
  recurrence is unconfirmed. `ARM64/T8010` in such a report is the T2 chip that
  writes it on an Intel Mac, not a second machine.

Not established: any cause. Hardware or firmware (logic board, CPU, power
delivery, battery), a thermal trip and a driver fault all remain open; the load
of the campaign is not shown to be the cause, and no guard is shown to prevent
another CATERR.

## Real-app acceptance

Native macOS execution and physical iOS verification are authorized within the
requested task. Keep the shipping macOS GUI open, visible and frontmost during
validation so Pietro can watch normal flows. XCTest supplements the visible
journey. Retain screenshots/logs, source/build identity and observed results;
report runtime acceptance pending when the affected app was not exercised.
Host-tooling or documentation changes require their own focused checks, not an
unrelated app campaign. If the user explicitly chooses manual Xcode validation,
report that handoff as pending until their result is received.

Run one native app target at a time. Stop the previous app before switching;
use the reviewed route for authorized Simulator work. Close the app when active
validation ends and verify shutdown, except when the user requests its window remain open for review;
close it after that review ends. Audible checks show the app and identify any
deliberate non-Edge fixture audio before playback. Model downloads, service
changes and new benchmarks require their own task scope.

Evidence captured in the real app uses isolated test data: settings, library,
imported books, caches and reading state. It never imports into or changes the
real installation. Several running copies of the app, or a copy left open after
the check, count as a policy failure: check with `pgrep` after each use.

Code that runs only on iOS (UIKit presentation, `#if os(iOS)` paths, alerts and
action sheets) needs an iOS execution before its PR is opened ready. macOS tests
plus an iOS compile do not cover it. On 2026-11-23, #1353 passed that evidence
and crashed on the iPhone 16e at the first tap, because UIKit rejects two cancel
actions. The PR gate now includes `iOS Simulator UIKit tests` (an iPhone Simulator on a hosted
runner, selected by the `apple` scope), which runs the UIKit controller/alert test
classes listed in `.github/ios-simulator-test-classes.txt` (one per line, sorted). Add a
new iOS-only test class to that file; code with no test there still needs a device run and
a place in the device plan.

Attach the visual evidence for a visible change before opening its PR ready,
because ready PRs merge automatically.

Every bug Pietro reports gets a regression test written first, with no
exception, in every client that has the bug (iOS, macOS, Flutter, web). Run it
and show it failing while the bug is present; then fix the code and show the
same, unchanged test passing. Record both runs in the PR. The test stays in a
suite CI runs (Rust, Flutter widget, web, or a class in
`.github/ios-simulator-test-classes.txt`), so the same bug cannot come back
unnoticed; a device-only test is extra proof, not the regression test. If a bug
can only be reproduced on a device, say so in the PR and add the closest CI test
(Pietro, 2026-12-14, after the iOS swipe broke again with no CI test failing).

Before each push, run the checks CI will run:
- Rust: `cargo fmt --all -- --check`, `cargo test --workspace --locked`, and
  `cargo check -p converter-core --target wasm32-unknown-unknown` when the core
  changes.
- Swift: add each new production or test file to the explicit lists in
  `ios/EpubToMp3/Package.swift`, then run the package build.

## Git and publication

Use one feature branch and one PR per coherent change. Start independent changes
from current `master` and continue them while earlier PRs are open.

Worktrees and disk (Pietro, 2026-11-23, after the Mac fell to 3.8 GiB free):
- Keep one warm worktree per agent and `git switch` between cards; do not create
  a new worktree per card. Keep DerivedData, `.build` and `target` warm for
  incremental builds. Create another worktree only for genuinely parallel work
  and keep at most six per agent; remove an extra one when its PR merges or
  closes (`git worktree remove`).
- An extra worktree idle for more than 24 hours keeps no build output: delete
  `ios/EpubToMp3/.build` and `tools/DeviceWorkflow/.build` (Flutter: `build/`
  and `.dart_tool/`).
- Every pushed branch ends in a PR. Do not push branches only to host files.
- `mise run clean:worktrees` applies these rules: it removes merged or closed
  worktrees without tracked changes and the build output of idle ones. It
  refuses while a compiler job holds the lease. Before removing a worktree with
  tracked changes, save `git diff HEAD --binary` and its untracked sources under
  `~/Developer/epubtomp3-logs/worktree-backup-<date>/`, and keep the branch.
- Reclaim is the automatic upkeep. `scripts/native_job.rb` runs
  `mac_build_budget.rb reclaim-if-low` after every host build or heavy job (not
  Simulator, not nested; `EPUB_NATIVE_AUTO_RECLAIM=0` opts out), and it acts
  only below `warn_free_gib`. `mise run clean:reclaim [-- --dry-run]` runs it
  directly. It removes superseded DerivedData of clean worktrees, diagnostic
  bundles (`.xcresult`, `.logarchive`, `.app`, `.ipa`, `.dSYM`) older than 7 days
  under `~/Developer/epubtomp3-logs` and each worktree's `.reports`, and, through
  `clean_worktrees.rb --auto`, `.build` and Rust debug profiles of worktrees idle
  for 72 h. It never removes a worktree, release libraries or the prebuilt
  runtimes under `target/`. It never touches a locked worktree (`git worktree
  lock --reason ...` protects one entirely) or one with uncommitted files. It
  also skips `library-backup-*`, `worktree-backup-*`, `*.bundle`, books, and any
  directory holding a `.retain` file. Each step refuses while a job holds the
  lease. `build:storage` reports the diagnostics' size.
- The coordinator alerts below 10 GiB free, and `warn_free_gib` warns at 15.

Never open or leave a PR in draft. Open every PR ready; work that is not ready to
merge stays local on its branch. A draft is never the way to mark a dependent or
unfinished change. Merging follows the automatic-merge rules below.

For a dependent change, use GitHub's native Stacked PRs (preview) through the
official `gh stack` extension (`gh extension install github/gh-stack`; update
with `gh extension upgrade stack`; requires `gh` 2.0+ and Git 2.36+). The bottom
PR targets `master` and each PR above it targets the branch below, so a reviewer
sees only that layer's diff. Typical loop: `gh stack init` (or `init <branches>`
to adopt existing branches), commit, `gh stack add <branch>` for the next layer,
`gh stack submit --open` to push every branch atomically and create the PRs as
ready (`submit --auto` creates drafts unless `--open` is passed, and the editor's
default for new PRs is ready, so never toggle draft). After editing a lower
layer run `gh stack rebase`, then `gh stack push`. After a lower PR merges,
`gh stack sync --prune` fetches, fast-forwards the trunk, rebases the remaining
layers (it switches to `--onto` mode for a merged PR, which handles the squash
merge) and pushes with `--force-with-lease`. `gh stack merge [<pr-number>]`
merges everything up to a PR atomically; it checks only that the PRs are open
and not draft, GitHub still enforces branch protection, and a merge queue takes
over the merge method. Record in each description the prerequisite PR and its
exact head SHA and keep that SHA current when restacking.

Observed on this repository (first real use, 2026-11-18): `gh stack init
<branches>` adopts existing branches locally, and `gh stack submit --auto --open`
pushes atomically and creates ready PRs with the right base; the stack was
created as a PR on `master`. Two things to know. `submit` is rejected as a stale
atomic push if a branch of the stack changed on the remote after your last
fetch (for example a merge-refresh of the PR), so fetch first. `gh stack sync`
after the bottom PR was squash-merged tried to rebase the merged bottom branch
onto `master` and conflicted (the stack had never been submitted, so it did not
know the PR had merged); the branches were restored unchanged. When that
happens, run `gh stack unstack --local`, transplant the remaining layers with
`git rebase --onto origin/master <merged-bottom-branch> <top-branch>`, then
`gh stack init` and `gh stack submit --auto --open` again. Still unverified: a
stack of two or more open PRs submitted together, whether the required `PR gate`
and the `Merge eligible pull requests` workflow merge a layer whose base is not
`master`, and `gh stack sync` after a bottom PR of a submitted stack merges. The
standing automatic-merge authorization covers ready PRs that target `master`;
any other target needs task-specific authorization. Update this paragraph after
each of those is observed. If `gh stack` is unavailable, keep the dependent
change local until its prerequisite merges, then branch from current `master`
(transplant the child-only commits using the recorded base SHA when the work
already exists), review the resulting diff, rerun affected checks and open the
PR ready. The updated head must pass its own required CI before merging. A hold
or explicit acceptance requirement still applies to the change it covers.

Observed on 2026-11-30 (#2008 with #2009 on top): `gh stack submit --auto
--open` disabled the auto-merge already enabled on the bottom PR ("incompatible
with stacked PRs"), and `gh pr merge --auto` on the upper layer failed with
"Auto-merge is not supported for stacked pull requests". `gh stack unstack`
removed the stack on GitHub and kept both PRs; auto-merge could then be restored
on the bottom PR. While the upper PR's base is the lower branch, leave its
auto-merge off: it would merge into that branch, not into `master`. After the
lower PR merges, set the upper PR's base to `master`, transplant its commits with
`git rebase --onto origin/master <merged-bottom-branch> <top-branch>`, then
enable auto-merge. After any `gh stack submit`, check `autoMergeRequest` on every
PR of the stack.

Finish the authorized local checks and any requested real-app journey before
commit; build/test evidence comes from the exact-head `PR gate`, plus the branch
runs that CI-first evidence still requires. Commit/push and PR creation are authorized by default for verified
scoped changes; incomplete work stays local. When the owned branch is behind
`origin/master`, preserve edits, fetch, rebase, resolve conflicts and rerun affected
checks. Publish a rebased branch with an explicit expected-tip `--force-with-lease`
and verify its remote tip; a failed lease requires reassessment.

The required pre-merge check is the exact-head `PR gate`; comprehensive validation
runs after merge and publishers require the integrated, validated SHA. A pending
optional check does not expand the pre-merge gate. All ready PRs targeting
`master`, from any author including forks, have standing user authorization for
automatic merge after successful exact-head CI and its required `PR gate`.
Enable squash auto-merge on every such PR when opening it or marking it ready,
and keep it enabled while the required checks run; any user request to hold a
particular PR takes precedence.
Branch protection on `master` does not require an up-to-date base: the owner
turned the `strict` setting off on 2026-11-19, because every merge sent the next
PR back through the 10-18 minute Apple job. A PR merges as soon as its own
exact-head `PR gate` passes. Two PRs that pass separately can still break the
integrated result; post-merge validation is the check for that, and publishers
require its validated SHA. So post-merge validation must stay reliable: a red or
stale validation blocks publication and is fixed before new work piles up on it.
The merge workflow runs a local queue (`scripts/merge_queue.mjs`; GitHub's native
queue is unavailable here). Order: P0, then P1, then oldest PR number. Before
merging a green PR it takes the master commit its passing CI tested
(`pull_requests[].base.sha` of that workflow run) and the files master changed
since. If those touch an area the PR also touches (apple: `ios/`, `macos/`; core,
flutter, web, ci by path; `crates/` and `.github/` count as every area; docs-only
touch none), it does not merge: it refreshes the branch (`update-branch`) so CI
reruns on the new base. Otherwise it merges at once. At most one refresh runs per
pass, and a PR whose `PR gate` is pending blocks further refreshes but not merges
of non-overlapping green PRs.
Keep repository auto-merge enabled and the `Merge eligible pull requests`
workflow active. It uses the trusted master merge helper to verify the current
head, mergeability and server protection before squash merging. Drafts,
conflicts, requested changes and unverified heads remain blocked;
resolve the blocker and validate the new head before merging. Other targets
require task-specific authorization. `--auto` alone is not proof of deferred,
validated merging. Administrative bypass requires explicit approval for that PR.
Release, website/Hugging Face publication and issue closure retain their own
authorization boundaries.
The merge workflow merges any ready PR whose gate passed, even with auto-merge
off; to hold work, keep it on a pushed branch without a PR. iOS-only UIKit
code runs on a CI iOS Simulator (`ios-simulator` job), not in a local iOS build.
The PR gate runs the default class list; run other classes with
`scripts/ci_branch_evidence.sh <branch> apple <TestClass>`. After a rebase, earlier test results carry
over without a rerun only when `git patch-id --stable` or the tested subtree
bytes are unchanged; record that identity with the evidence.

The one exception to not waiting on CI is `scripts/ci_branch_evidence.sh`, which
waits for the single run it dispatched. Continue available work while GitHub CI
and merges run. Inspect relevant PR
state and CI in one bounded pass in response to a new message from Pietro, then
defer further status queries until his next message.
A push, PR creation, elapsed time, local task completion or CI notification does
not authorize another query. The one standing exception is a coordinated
multi-pane round (Pietro, 2026-11-25): the coordinator watches PRs and post-merge
validation through an event-only watcher, without status-polling turns, and sends
conflicts, failures and a red `master` to their owner. Keep protected automatic merge active and report
pending/unobserved results precisely. When a user-triggered inspection confirms
an authorized merge, verify its SHA and ancestry, fast-forward local `master`,
and delete only branches confirmed integrated, preserving concurrent work and
private overlays. When the requested final state is master-only, verify local
and remote branch inventories during that user-triggered inspection.
