# Development notes for new sessions

Practical knowledge from earlier cloud sessions: how to verify work without a Swift compiler, the
mistakes that broke the CI build, and how the owner likes work delivered. `CLAUDE.md` holds the
architecture; this file holds the workflow.

## Working with the owner

- The owner writes in Ukrainian; answer in Ukrainian. Code, comments, commit messages and docs stay
  in English. Every user-facing string still needs its Ukrainian translation (see `CLAUDE.md`).
- Do not open a pull request unless asked. When the owner asks for one, a chain of stacked branches
  goes out as one PR from the last branch (it carries every commit).
- After the owner has merged a PR and reports a failing build, fix it **directly on `master`** (the
  owner asked for this explicitly). New features still go on a new branch from `master`.
- Builds run only when the owner starts the workflow (`.github/workflows/build_xdrip.yml`,
  `workflow_dispatch`). The owner pastes the failed job URL; read it with the GitHub MCP
  `get_job_logs` tool. Logs are large: save them and grep for `error:` (see below).
- Codex reviews every PR automatically. Read the threads with `pull_request_read`
  (`get_review_comments`), fix what is right, reply in the thread (with the Claude Code footer) and
  resolve it.

## Verifying without Xcode

The app does not build in a cloud session (no Xcode, no iOS SDK). Before every commit run:

```sh
python3 tools/check_swift.py            # changed .swift files vs origin/master: new parse errors + CI pitfalls
python3 tools/check_strings.py          # every en/uk .strings table: parse errors, en/uk format mismatch
python3 tools/check_strings.py --missing  # also keys translated only in English
```

`check_swift.py` installs tree-sitter into `tools/.tslib` on first run (pip, git-ignored). It is
a parser, not a compiler: it catches unbalanced braces, broken syntax and the known pitfalls
below, never type errors. Read the code you call (signatures, optionality, access level) instead
of guessing, because the CI is the first compiler that sees it.

Numeric test expectations must come from a real computation, never from reasoning:

- logic ported from JugglucoNG Kotlin: run the Kotlin original on the JVM (below) and copy its
  output; that is how the Balanced/Responsive vectors were made;
- other arithmetic: a small Python port (use `numpy.float32` when the Swift code uses `Float`,
  results then match bit for bit); keep the expected values in the test with a comment saying
  where they came from.

### Swift on Linux, for pure files only

Files that use only Foundation can be type-checked, and their XCTest classes run, with the official
toolchain. Take the layers of the `swift` image (`library/swift`, Ubuntu noble) from `mirror.gcr.io`,
check their digests, unpack them into a new, empty directory and run the compiler from the host:

```sh
export LD_LIBRARY_PATH=$ROOT/usr/lib/swift/linux
$ROOT/usr/bin/swiftc -resource-dir $ROOT/usr/lib/swift -sdk $ROOT ...
```

CommonCrypto, CoreBluetooth and `os` do not exist there: compile small stand-in modules with those names
(check a stand-in cipher against a published vector). Compile the app files as module `xdrip` with
`-enable-testing`, then the tests with a hand-written `XCTMain([testCase([...])])`. A driver can be
type-checked (`-typecheck`) against stand-ins of `BluetoothTransmitter` and the delegates, copying the
real signatures; plant one mistake to see that the check fails. This does not replace the CI build.
SwiftUI screens type-check against a small stand-in `SwiftUI` module (a result builder over parameter packs; the stand-in
views need `return fatalError()` in `body`). `NSSortDescriptor(key:ascending:)` and the security-scoped `URL` methods are
missing on Linux: declare them in the `xdrip` module.

### Kotlin core on the JVM

```sh
cp -r Sibionics2Core "$SCRATCH/core"
# in $SCRATCH/core/build.gradle.kts: jvmToolchain(21) and the fixtures srcDir as an absolute path
#   getByName("jvmTest").resources.srcDir(file("/home/user/xdripswift/xDrip Tests/Fixtures"))
cd "$SCRATCH/core" && gradle -q cleanJvmTest jvmTest
grep -l '<failure' build/test-results/jvmTest/*.xml   # gradle -q hides which test failed
```

Maven Central may answer 429 at first: retry. The Kotlin/Native (iOS) targets cannot be built
here. To get vectors from JugglucoNG code, put the unchanged Kotlin file in a scratch `jvmTest`
source set and `println` from a test (`gradle jvmTest -i | grep YOUR_TAG`).

## Mistakes that broke the CI build

Each of these passed every local check and failed on macOS. `check_swift.py` detects the first three.

| Mistake | Fix |
|---|---|
| `super.method()` inside an escaping closure (`{ [self] in ... }`): "using 'super' in a closure where 'self' is explicitly captured is not yet supported" | call `super` from a small private method and call that from the closure |
| `%` on a `Double`, e.g. `Date(timeIntervalSince1970: 1_800_000_000 - 1_800_000_000 % 86_400)` ("'%' is unavailable") | precompute the literal, or `truncatingRemainder(dividingBy:)` |
| `data.append(flag ? 1 : 0)` or `data.append(1)` on a `Data`: compiles, but the untyped literal picks `Data.append<Int>` and writes **eight** bytes, so a binary snapshot no longer reads back (failed tests, not the build) | `data.append(UInt8(...))` |
| `UNUserNotificationCenter.add(request)` without `withCompletionHandler:` in a context that is not async | `add(request, withCompletionHandler: nil)` |
| `@State` declared in a struct other than the view that uses it | keep `@State` in the `View` whose `body` reads it |
| a long `[...] + [...] + [...]` chain of array literals in a test ("unable to type-check in reasonable time") | build the array with a helper or `append(contentsOf:)` |
| a one-line `.map { ... }` closure mixing `Int64($0)`, `Float($0 % n)` and several literals inside an `XCTAssertEqual` argument (same error, `AnytimeSessionTests`) | give the closure a typed parameter and return type, and compute each term as its own `let x: Float`, keeping the operation order |
| `CCCrypt` with `kCCOptionPKCS7Padding` to mirror Java `PKCS5Padding` (a wrong key decrypted to a garbage record, test expected nil) | CommonCrypto checks only the last padding byte: decrypt with no padding and strip it by hand, every byte checked (`ICanCrypto.removePKCS7Padding`) |
| a test vector row whose expected value the Kotlin harness hard-codes instead of computing (`out("X", ..., null)`) | read the harness line: if the value is a literal, compute it or assert the property instead of pinning it |
| `Math.PI` in Kotlin common code | `kotlin.math.PI` (no `java.*` in `commonMain`; `java.io` streams likewise, see `V115GSnapshotIO.kt`) |
| merging `upstream/master` with conflicting `uk.lproj` tables | see "Upstream sync" in `CLAUDE.md` |
| merging `upstream/master` when upstream added an enum case (`LibreSensorType.libre284`) that a fork `switch` lists exhaustively (`LibreSensorActivation.plan`) | after every merge grep `switch` over each enum whose `case` list upstream changed; also see the Core Data version-name rule in `CLAUDE.md` |
| a test that stores a secret in the real Keychain (upstream's Watch upload tests): an unsigned CI test host (`CODE_SIGNING_ALLOWED=NO`, used until the 7.4.0 merge; now ad-hoc signed) has no keychain entitlement, so every `SecItem` call fails and the code under test reports "credentials could not be saved" | route the secret through an injectable store (`DirectWatchSecretStorage.current`) and use an in-memory one in the test |
| keeping old MLX pins when the CI's Xcode moves up (or the other way round): `mlx-swift` 0.31.x does not compile its Metal kernels with Xcode 27, older releases built with the iOS 27 SDK crash on launch before iOS 26.4, and a `swift-tools-version: 6.3` manifest cannot be read by Xcode 26.2 | move the CI Xcode, `mlx-swift-lm` and `mlx-swift` together (now Xcode 27.1, 3.32.3 and 0.32.3); the macros `#hubDownloader()` / `#huggingFaceTokenizerLoader()` stay hand-written (`FoodPhotoMLX.swift`) so swift-syntax is never needed |
| a Core Data predicate that compares a stored `Date` with `NSDate(timeIntervalSince1970: date.timeIntervalSince1970)` at a boundary (`>=` / `<=`): the round trip through 1970-based seconds rounds to a coarser grid, so the predicate date is a hair later than the stored one in about 1 of 4 runs and the boundary row is missed (`GlucoseAdjustmentTests.testLegacyOversizedOffsetIsNotSilentlyReplaced` failed in one run and passed in the next on identical code) | pass the `Date` itself (`date as NSDate`), never convert through `timeIntervalSince1970` |
| an upstream test that is wrong for the fork's CI defaults (upstream validates a BG check against 38-400 mg/dL, its tests enter 20 and the simulator is in mg/dL) | fix the test input, not the rule; the xcresult summary names only the failed tests, the CI now prints each failed test's details (`xcresulttool get test-results test-details`) |
| `task.countOfBytesClientExpectedToReceive = ...` on a `URLSessionDownloadTask`: "has no member" in the iOS 26 SDK (the compiler stopped the whole test job at the first file) | do not set a size hint on a task; the plan's sizes are read from the Hub listing and summed by the downloader (`FoodPhotoModelDownloader.status`) |
| a local variable named like a `static func` of the same type, used in its own initial value (`let base = base(from: text)`, `let directory = directory(for: id)`): "variable used within its own initial value" | name the helper and the local differently (`baseURL(from:)` / `folder`) |
| a download that must go on with the screen locked, built on a foreground `URLSession` (it is suspended and the files stop coming) | a `URLSessionConfiguration.background(withIdentifier:)` session, `sessionSendsLaunchEvents`, `handleEventsForBackgroundURLSession` in `AppDelegate`, a `taskDescription` that names the file, resume data on errors (`FoodPhotoModelDownloader`) |
| loading a model that needs more memory than iOS allows the app: the process is ended with no message (a "crash" in TestFlight) | compare `os_proc_available_memory()` with the weights plus overhead first and refuse with a message (`FoodPhotoMemory`); limit MLX's buffer cache (`Memory.cacheLimit`) and keep the GPU work to the foreground |
| a hard `supportsLocale(Locale.current)` gate before an English prompt (it blocks an app set to a language Apple Intelligence lacks, though the prompt is English), and "model not ready" shown as "still downloading" for a phone whose language Apple does not support | ask in English and let the system refuse a typed foreign language (`isLanguageError`); on `.modelNotReady` name the language when `supportsLocale` is false, offer Check again and a fallback to the downloaded vision model |
| a small vision model asked for "food names" with no vocabulary: it names dishes the 232-staple library does not know ("pasta bolognese"), every line is unresolved and the pipeline says "no food that could be used" (build 36, Qwen2-VL 2B) | put the library's English staple names in the prompt to be copied (`FoodPhotoPrompt.vocabulary`, the instructions in the user turn after the photo), say in the problem line what the model did name, and trace each answer |
| picking an MLX Hub conversion by its name alone (`Qwen3.5-9B-4bit` has `vision_config` but no vision tower, and mlx-swift-lm's VLM loader then crashes instead of throwing) | open the repository's `model.safetensors.index.json` and look for `vision_tower.*` tensors before adding a model to `FoodPhotoMLXCatalog`; the `-MLX-4bit` conversions made with mlx-vlm have them |
| `listRowBackground(Color.clear)` on a button or note in the middle of an ordinary `Form` section: the grouped card is cut in pieces (detached backgrounds, square corners, as on the owner's build 34) | clear rows only in sections that hold nothing else (`foodPhotoPlainRow`); inside a card use `foodPhotoInnerRow` (default background) |
| a depth visual that fills every pixel with colour: it looks like it floats over the camera picture | draw edges (the nearer of two neighbours whose distances differ by > 4 %) as an outline (`FoodDepthVisual.edges`) |
| a `NotificationCenter` observer of `UserDefaults.didChangeNotification` with `queue: .main` (`VehicleModeManager`): defaults notifications are delivered on the writer's thread and a `.main` observer makes a background writer (Libre 2's unlock count during a reconnect) wait for the main queue; `DexcomShareUploadTests.testBackgroundLibreUnlockCountWriteDoesNotWaitForSettingsMainQueue` failed with a timeout, reproducibly | register with `queue: nil` and `DispatchQueue.main.async` inside the closure, as `TherapyMetricsManager` and `DexcomShareUploadSettingsRefresh` do |
| a test that seeds `NocturneStore.ledger` (or any state keyed by an owner) without the owner: `NocturneSyncEngine.run` calls `resetData(owner:)` first and wipes it, so the test runs against an empty ledger (and a "nothing happens" assertion passes by accident); also a hand-written time expectation an hour off (`t0` = 1_800_000_000 is 2027-01-15T08:00:00Z) | seed the owner with the data (`seedLedger`) and compute every time expectation (Python `datetime`) instead of reading it by eye |
| Hugging Face and other model hosts are not reachable from the cloud sessions through `curl`/`gh` (the proxy allows only the repository's host) | read the listing with the `WebFetch` tool (`https://huggingface.co/api/models/<id>?blobs=true`) and take sizes from `siblings[].size` |

Also watch for: a new `case` in an enum that some `switch` elsewhere lists exhaustively (grep the
type name), `private` helpers used from another file, `MainActor`-isolated calls from a
`nonisolated` delegate method (wrap in `MainActor.assumeIsolated`), a new file not in
`project.pbxproj` (prefer extending an existing file).

### Reading a failed job

```sh
# get_job_logs(job_id, return_content: true, tail_lines: 4000) saves a large log to a file
python3 -c "import json,re,sys; t=open(sys.argv[1]).read();
t=json.loads(t).get('logs_content',t) if t.startswith('{') else t
print('\n'.join(sorted(set(l[29:] for l in re.findall(r'[^\n]*error:[^\n]*', t)))))" LOGFILE
```

Fix every distinct error in one commit; the compiler stops per file, so also grep your other
changed files for the same pattern before pushing.

## JugglucoNG as the reference

```sh
git clone --filter=blob:none https://github.com/ctqvva/JugglucoNG.git "$SCRATCH/ref/JugglucoNG"
cd "$SCRATCH/ref/JugglucoNG"
git show origin/HEAD:Common/src/main/java/tk/glucodata/drivers/sibionics/SibionicsAlgorithm.kt
git log origin/HEAD --oneline -i --grep='keyword'
git ls-tree -r --name-only origin/HEAD -- Common/src/main/java/tk/glucodata | grep -i keyword
```

`git grep` over the whole tree and an unscoped `git ls-tree -r -l` can hang for minutes on the
partial clone: always pass a path and a `timeout`. JugglucoNG's own unit tests
(`Common/src/testMobile/...`, `Common/src/test/...`) are the best source of test cases to port.
Port behaviour faithfully and say so in a doc comment (`JugglucoNG <ClassName>`); where iOS cannot
do the same (background NFC, Bluetooth MAC address), document the difference.

## Where things stand

The ported features and their files are listed in `CLAUDE.md`. Everything there was written
without a device: none of it has been tried on a real sensor, meter or pen. Worth checking on
hardware first, roughly in order of risk:

1. Sibionics source journal and local recalculation (`replayFromJournal`): changing the glucose
   model on a running sensor should recalculate quickly and keep receiving new minutes.
2. Sibionics 2 reset reminder notification and its two actions, including with the app in the
   background.
3. Bluetooth glucose meters (Glucose Profile, Verio, Satellite): pairing prompt, record cursor.
4. Libre 2 stream watchdog: a hung link is dropped after 150 s and comes back 5 s later.
5. Alarm quiet window: sound held back, lows still breaking through.
6. Predicted High alert and its insulin coverage; Settings search opening the right screen;
   Siri / Shortcuts "Log carbs" and "Log insulin" (entry appears on Home and goes to Nightscout).
7. Outbound API (`docs/outbound-api.md`): Telegram test message and a real reading, the edit-in-place
   message, the gap note after a pause, a webhook with headers, and a send during a Bluetooth
   background wake with the phone locked (Keychain item readable after first unlock).
   InfluxDB destination: a write to a real server (204, then a wrong password and an unknown database, to see
   the cursors stay), the backfill after switching the phone to airplane mode for a few minutes, a database that
   xDrip+ already wrote (no field type conflict), plain http to a LAN address (the local network prompt) and the
   calibration points after a fingerstick on a direct sensor.
8. Tidepool upload (`docs/tidepool.md`): the sign-in sheet with the xDrip+ client (is it still
   accepted?), the data set being created and found again, a first backfill, a later sync after
   an edited treatment (replaced, not duplicated), and a sync during a Bluetooth background wake.
9. CareSens Air (`docs/caresens-air.md`): the system pairing dialog and PIN on the first connection, the handshake
   inside the transmitter's short advertising window, the Kotlin/Native calibration engine against the JVM
   numbers (`CareSensAirEngineBridgeTests` is the first check), and a restart replaying the record journal.
10. Nightscout "Send History Again" (`docs/nightscout-backfill.md`): a run from a date three days back against a real server (are entries replaced, not
   duplicated, are treatments put back under their ids, does a killed app continue), and a run against a freshly wiped Nightscout.
11. GlucoMen NFC (`docs/glucomen.md`): the first scan of a real Aero 2K (is the meter recognised by its identifier, does the
    extended read or the raw `sendRequest` fallback answer, how long a scan of a full meter takes against the 50-second budget),
    a second scan stopping at the first known result, and the BG checks and ketone notes appearing on Home and in Nightscout.
12. Accu-Chek SmartGuide (`docs/smartguide.md`): the system pairing dialog and PIN on the first subscribe (and the retry after
   a dismissed dialog), the Nordic status-octet mapping against the Bluetooth specification, the record access control point
   range for backfill, the fingerstick write on `2AAC` (type/location byte `0x11`, xDrip+ writes `0x01`), the opt-in session
   start write, and the SFLOAT / CRC decoding of real records.
13. Dexcom G6 session restart (`docs/dexcom-g6-session-restart.md`, off by default): does the firmware take a start
    in the past, do the stop/start answers match what `CGMG5Transmitter` expects, and is the new session bound to the
    running sensor (no new-sensor reset, calibrations kept) once the transmitter reports it.
14. Nocturne upload (`docs/nocturne.md`): the device-code sign-in against a real instance (the `Origin` header,
   the approval page opening), a first backfill, an edited and a deleted treatment (replaced and deleted at the
   server, not duplicated), a BG check deleted by its server id, and a sync during a Bluetooth background wake.
15. Alarm escalation (`docs/alarm-escalation.md`): an unanswered Low sends one Telegram or webhook message after the set time, an answered one
   (snooze, tap, opening the app) sends nothing, the location line, and the limit of one message per direction every 3 h.
16. Vehicle mode (`docs/vehicle-mode.md`): the motion permission prompt, the car symbol on Home, raised low limits while driving, speech through the car's
   Bluetooth audio, and the mode ending 5 minutes after stopping.
17. Bluetooth pens (`docs/ble-pens.md`): an InPen and a Pendiq 2.0 against the real pens (the InPen advertisement bytes are a guess), doses imported once.
18. Meter readings as calibrations (`docs/meter-calibration.md`), custom reminders and treatment dictation (`docs/custom-reminders.md`,
   `docs/treatment-dictation.md`): a real meter read offering a prefilled calibration, a reminder notification with Done / Snooze, a dictated sentence.

Not portable to iOS: NovoPen unattended background reading (NFC needs a user tap).
