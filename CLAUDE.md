# xDripSwift fork — working notes

Fork of `JohanDegraeve/xdripswift` that adds **Sibionics 1 and Sibionics 2** CGM support,
ported from `ctqvva/JugglucoNG` (GPL-3.0, see `THIRD_PARTY_NOTICES.md`). JugglucoNG is the
reference for every Sibionics behaviour: when in doubt, read its code
(`Common/src/main/java/tk/glucodata/drivers/sibionics/`, `.../data/calibration/CalibrationMath.kt`)
and match it rather than inventing. User-facing docs: `docs/sibionics2-troubleshooting.md`.

## Build and verification

**New session? Read `docs/development-notes.md` first**: owner preferences (answer in Ukrainian,
build fixes after a merged PR go straight to `master`), the verification tools, and the mistakes
that broke the CI before. Before every commit: `python3 tools/check_swift.py` and
`python3 tools/check_strings.py`.

- No Xcode in cloud sessions: the app cannot be compiled or tested locally. Build and tests run
  only in GitHub Actions (`.github/workflows/build_xdrip.yml`, macOS). Say so when reporting work.
  Pure logic files can be compiled and their XCTest classes run with Swift on Linux (`docs/development-notes.md`).
- `Sibionics2Core` is a Kotlin Multiplatform XCFramework (vendored JugglucoNG V116A/V115G stock
  algorithms). CI builds it with `gradle -p Sibionics2Core assembleSibionics2CoreReleaseXCFramework`.
- The Kotlin core's JVM target does build here: copy `Sibionics2Core` to the scratchpad, set
  `jvmToolchain(21)` and an absolute fixtures path there, run `gradle cleanJvmTest jvmTest`
  (Maven Central may answer 429 at first; retry). The iOS targets still need macOS.
- Before adding numeric test expectations, verify them with a small Python port of the logic
  (done for calibration math, sensitivity decoding, label parsing). Never guess expected values.
- Avoid new source files where possible: adding files requires hand-editing
  `xdrip.xcodeproj/project.pbxproj`. Extending an existing file (e.g. the scanner lives in
  `SwiftUIViews/Sensor/SensorCodeScannerView.swift`) avoids that.
- Localised strings: update `Texts*.swift` defaults **and** `en.lproj` / `uk.lproj` `.strings`.

## User guide

`docs/user-guide/` is the documentation for the person using the app (install, sensors, features). Every new
sensor or user-facing feature gets a section or a table row there, with menu paths as the app shows them.
The `##` headings of `sensors.md` are the anchors the sensor screens' help buttons open
(`OnlineHelpTopic.fragment` in `Utilities/OnlineHelp.swift`): renaming one breaks the link. The links point
at `master`, so a new section opens only after it is merged.

## Upstream sync

- `git remote add upstream https://github.com/JohanDegraeve/xdripswift.git`, merge `upstream/master`.
- Core Data: the fork keeps its own models `xdrip v33 Sibionics` / `xdrip v34 Sibionics` /
  `xdrip v38 Sibionics` (needed to migrate installed fork builds; the last one was `xdrip v38` until
  upstream added its own v38, so it was renamed: upstream's file names stay untouched and the fork's get
  a suffix, otherwise both sides add the same path and upstream's `xdrip v38.mom` test reads the wrong
  model). The current model is the latest upstream model **plus** the fork entities (`Sibionics2`
  with `sensorVariant` Int16 default 2, `ICan`, `AiDex`, `Anytime`, `MQ`, `Ottai`, `CareSensAir`, `SmartGuide`, `SibionicsGs3`, `SibionicsGs1Pro`, each with a
  `blePeripheral` relationship) and the optional cascade relationships on `BLEPeripheral`. It is
  currently `xdrip v49 SibionicsGs1Pro` (v48 added GS3 China, v49 GS1 Pro); `xdrip v47 Upstream46` = upstream `v46` + those additions, made for the 7.4.0 merge (the previous fork model,
  `xdrip v46 SmartGuide`, was upstream `v39` + the additions; if a parallel branch also added a version, renumber one and merge the
  `XCVersionGroup`). When upstream adds a version,
  create a new fork version = upstream latest + those additions (apply upstream's last diff to the
  fork's current contents), set it current in `.xccurrentversion` and in the pbxproj `XCVersionGroup`
  (new `PBXFileReference` + child entry + `currentVersion`). Never edit an existing shipped model version.
- Upstream ships `uk.lproj` too since 7.2.1, so string tables conflict on merge: keep both sides,
  then drop the fork's copy of any key upstream now defines (duplicate keys: the later one wins).
  The build workflow syncs upstream first and fails on a conflict, so merge upstream by hand.
- After merging, check every `switch` over `BluetoothPeripheralType`, `CGMTransmitterType` and
  troubleshooting sources lists both upstream's new cases and `Sibionics1Type`/`Sibionics2Type`/
  `.sibionics2`. The peripheral-loading loop in `BluetoothPeripheralManager` must
  `break bluetoothPeripheralTypeLoop` after the shared Sibionics entity (S1 and S2 share it;
  without the break each sensor is listed twice and two transmitters fight over one link). Also grep
  `switch` over every enum upstream extended (`LibreSensorType`: the fork's `LibreSensorActivation.plan`
  lists its cases exhaustively and broke the build when upstream added `libre284`).
- Since 7.4.0 (`aa459e4`): upstream's NovoPen reader (`Managers/NovoPen`, Treatments tab, pens registered) and the
  fork's JugglucoNG pen reader (`Therapy/InsulinPenReader.swift`, Experimental features) both stay; a pen read with
  both can be imported twice. A new Libre 2 is started by upstream's NFC setup, the fork's explicit start row stays.
  Like upstream, the build workflows run on the `xcode-27` runner with `/Applications/Xcode_27.1.app`, and the test
  simulator takes its iOS version from the selected SDK. Kotlin 2.5.0 of `Sibionics2Core` is the first to support
  Xcode 27. Tests are ad-hoc signed (`CODE_SIGN_IDENTITY=-`), as upstream does.
- `meterReadingQualifier` (CareSens Dual HI/LO) and `.Ketones` treatments are local only
  (`TreatmentEntry.canSyncWithNightscout`). Every fork uploader or statistic that reads glucose checks must leave
  qualified readings out (backfill, Nocturne, Tidepool, sensor accuracy do).
- Upstream's `InfoPlist.strings` group in `Storyboards` lists every language, `en` and `uk` included: never add a
  second group for the same files.
- Widely shared files are compiled into the Watch app since 7.4.0 (direct Libre): code in them that names a
  phone-only type or constant needs `#if os(iOS)`.

## Sibionics architecture (`xDrip/BluetoothTransmitter/CGM/Sibionics2/`)

- One transmitter `CGMSibionics2Transmitter` for both variants (`SibionicsDeviceVariant`).
  BLE service FF30, notify FF31, write FF32 (prefer acknowledged writes: the 26-byte auth packet
  exceeds a 20-byte ATT payload). Also reads Device Information `180A` and Battery `180F`.
- **V120** (Sibionics 2, EU/Hematonix S1): RC4-encrypted handshake auth → activation → time sync
  → data request → streaming. Key groups Eco/Sijoy/Hematonix rotate when auth gets no answer
  (5 s); the group that produced readings is saved and tried first; order is frozen per connection.
  Streaming is pushed by the sensor — **no polling timer** (the user removed it on purpose).
- **Chinese S1** (AA55 plaintext): must be asked every 60 s (protocol requirement, not a setting),
  every 30 s until the first page. An AA55 07 echo or saved mode confirms Chinese; only the V120
  marker or no answer switches to V120.
- **Bluetooth MAC for auth**: iOS has no MAC API. Sibionics 2 publishes it in Device Information
  serial `2A25` as six raw bytes, least significant first (`32 5B D1 B0 71 C7` = `C7:71:B0:D1:5B:32`).
  Candidates (detected, unverified, zero) rotate one per connection; the one that yields readings
  is saved. A manual override always wins. Auth waits up to 3 s for Device Information.
  Rotation (`Sibionics2ConnectionPolicy.shouldTryNextAuthenticationAddress`): a lost link proves
  nothing, so a confirmed address is only left after 3 sessions in a row without readings. Chinese S1
  says itself whether it accepts the address in the request echo (`AA55 07 01 01` yes, `00 00` no,
  `echoAcceptsAddress`): yes confirms it, no tries the next candidate at once in the same connection
  (after a refusal the sensor sends nothing, so a background app is never woken to try again).
- **New session** (`Sibionics2ReadingBatchProcessor.showsNewSession`, JugglucoNG
  `SibionicsSessionPolicy.restartedSessionStartMs`): a current minute 0/1, or a minute up to the saved one whose
  implied start (time − index minutes) is ≥ 1 h later than the known start and after the last minute held.
  **Never decide it from minutes past the saved one**: a Sibionics 2 stood at one index for about 5 days and then
  counted on, and the old start-shift check took that for a reset and re-read the sensor in a loop (7.4.0 (45)).
  xDrip asks from the saved minute itself, so `lastDeliveredDate` is kept to skip it. The reference never re-sends
  it. Uncompiled by Xcode until CI runs; never tried on the sensor that showed it.
- **Algorithm**: V116A for Sibionics 2 and EU/Hematonix, V115G for Chinese S1. Unusable minutes
  advance the cursor (do not filter by temperature/impedance — that stalled history).
- **Sensitivity**: S2 = probe code (14 chars) → label short code → BLE name → `0316015A`.
  S1 = label short code → `deriveShortCode(BLE name)` → family fallback
  (EU `YMWD016F` 1.58, Hematonix `YEZ1450H` 1.47, Chinese `GEPD802J` 1.27) → 1.27.
  GS1 label scanning (`SibionicsSensorLabel`) follows JugglucoNG `SibionicsRegistry`.
- **GS3** (JugglucoNG `Variant.GS3`): a Sibionics 1 with the device-screen toggle "GS3 sensor"
  (`Sibionics2Configuration.isGS3`, fixes the protocol to V120). V120 with the EU/Sijoy session key, the
  V115G algorithm, fallback `YEZ1450H` (`Sibionics1Family.gs3`), lifetime 14 d + 36 h, name "Sibionics GS3".
- **Lifetime / warm-up**: S1 = JugglucoNG `EXTENDED_CHINESE_LIFETIME_MS` (572 h − 19 min,
  `Sibionics1SensorProfile`), label 14 days; S2 = 23 days. `sensorWarmupDurationInMinutes()` is 0
  (JugglucoNG has no Sibionics warm-up; xDrip's 45-min default hid a new sensor's readings).
- **Name**: S1 and S2 share `CGMTransmitterType.sibionics2` (persisted raw value). Use
  `CGMSibionics2Transmitter.productName` / `SibionicsDeviceVariant.productName` wherever the
  product name is shown (active sensor description, Activity Log source, Loop, reports).
- **Manual sensitivity** (`Sibionics2Configuration.manualSensitivity`, 0.8–2.5) wins over probe code,
  label and name; changing it replays history like a new label code.
- **Glucose model** (`Sibionics2GlucoseModel`, per sensor, `Sibionics2Configuration.glucoseModel`):
  stock (default), JugglucoNG Adaptive V1 (raw 2; vendored Kotlin `SibionicsAdaptiveAlgorithm.kt` behind
  `SibionicsAdaptiveV1Facade`, fed the stock value and the core's `latestChemicalSignal`, snapshot version 6,
  JVM test checks it byte for byte against the unchanged JugglucoNG file in `jvmTest/.../reference`),
  JugglucoNG Balanced (raw 4) / Responsive (raw 6) — Swift ports
  `SibionicsBalancedTracker` / `SibionicsResponsiveEstimator` fed the stock value, no anchors (as in
  JugglucoNG), snapshot versions 4 / 5, tests use vectors from the Kotlin originals on the JVM — or
  JugglucoNG Adaptive V2 (raw 8). The estimator is vendored Kotlin in
  `Sibionics2Core/.../adaptive2` behind `SibionicsAdaptiveV2Facade`; the stock facade feeds it its
  `latestSensorObservation` (`processAdaptiveV2`). A usable estimate replaces the stock value, which
  stays the fallback, at full precision (JugglucoNG e64e3fd3e; only display rounds). Its 90 % interval
  (`Sibionics2ProcessedGlucose.lowerMgDl/upperMgDl`) goes to `GlucoseUncertaintyStore` (36 h JSON) and
  is drawn as JugglucoNG's uncertainty ribbon on the Home chart (`experimentalUncertaintyRibbonEnabled`). Processor snapshot version 3 = version 2 + estimator state; the other
  model's snapshot is refused, so changing the model replays history.
- **Source journal** (`SibionicsSourceJournal`, end of `Sibionics2ReadingBatchProcessor.swift`, JugglucoNG
  `SibionicsSampleJournal` record layout SJR1 + CRC-32): every received raw minute per sensor in Application
  Support/sibionics-source, new session = new journal. `probeCodeDidChange` (sensitivity, model, GS3) replays
  the contiguous journal locally a day per step (`replayFromJournal`), then asks the sensor for newer minutes.
  Backups carry the journals (`BackupPayload.sibionicsSourceJournals`), restored by merge, phone wins.
- **Skin temperature** (`SibionicsSkinTemperatureStore`, end of `Sibionics2ReadingBatchProcessor.swift`, used by every
  sensor that reports one; JugglucoNG `SensorTemperature` + Statistics temperature card; display only, never feeds
  glucose): AiDex records in `deliver` (live `i2` and 0x24 history), Anytime in `flushDeliveries`, Ottai in `deliver`,
  iCan from encrypted history records only (live frames are zero there; its device row shows once one arrived; the
  original-history temperature request is not ported). Sibionics records in `process` for every
  unique minute (live, history, journal replay), one sample per five-minute window (newest wins, keyed by time so replays
  never double count), last 48 h from the newest sample, one JSON per sensor in Application Support/`sibionics-temperature`,
  cleared with the peripheral. Shown as a row in the device info section and as a card in Statistics > CGM data (series of
  whichever sensor reported last). Always °C: the app has no temperature unit setting.
- **Last link problem** (`Sibionics2DeviceStatus.lastLinkProblem`, JugglucoNG "Last BLE status"): set by
  `noteLinkProblem` on lost links, refusals, stalls and auth failures, cleared by a reading; shown on the
  device screen. Home says "no signal" after 3 min for 1-minute sensors (`RootHomeSensorReach`).
- **Bluetooth off** (any Bluetooth CGM, master mode): `BluetoothTransmitter.isBluetoothPoweredOff` (lock-copied in
  `updateSignalStrengthConnection`, false until the first state update). Home shows "Bluetooth is off" instead of the reading age
  (also when `get2LatestBgReadings`' 45-minute window is empty and Home would only say `---`) and in the sensor row;
  `BluetoothPeripheralManager.updateBluetoothOffNotification` posts one notification (fixed identifier) on `.poweredOff` for the
  current CGM transmitter and removes it on `.poweredOn`. Never compiled.
- **Reset**: manual for all variants (S2 encrypted `0x10`, EU/Hematonix `24 E7 6F 34`,
  Chinese `AA 55 10 F1`); automatic only for Sibionics 2. The post-reset session probe is one-shot.
  `Sibionics2ResetReminder` (JugglucoNG `SibionicsResetReminder`, S2 only): scheduled UNNotification 4 h
  before day 22, repeats every 2 h, actions reset / postpone 2 h (`resetPostponedUntil` holds only the
  comfortable reset), handled in `RootApplicationCoordinator`.
- **Calibration** (`xDrip/Calibration/Sibionics2Calibrator.swift`): xDrip+ or JugglucoNG
  `CalibrationMath` (weighted OLS default, median slope, robust, elastic, ensemble) with
  Fresh/Balanced/Stable weighting. Mode raw value 1 must stay weighted OLS. `Sibionics2JugglucoCalibrationMath`
  follows JugglucoNG's unit-invariance fixes of 24-25 Nov 2026 (2accdacd1 ... c603f69dc): distances are divided by
  `referenceScale` (median distance, at least 2 % of the glucose value), the residual floor is a fraction of the
  value, the regression is centred, the ensemble judges spread relative to its prediction, and the anchor snap uses an
  influence-weighted offset of all fingersticks (`blendedAnchorOffset`, no jump when the nearest one changes). The
  result is the same in mg/dL and mmol/L to 1e-13, so `mgDlPerDisplayUnit` is only kept to mirror JugglucoNG. Before
  the fix a fingerstick 10 mg/dL away pulled 1 % in mg/dL and 10 % in mmol/L. Vectors come from JugglucoNG's unchanged
  `CalibrationMath.kt` on the JVM (`tools/juggluco_calibration_reference/run.py`, which also checks its Python port of
  the Swift code on 200 random scenarios). The update itself recomputes no stored reading; new readings, a replay and a calibration
  change (new fingerstick, deletion) use the new maths.

## Sibionics GS3 China

Its own sensor type, not the V120 driver (`docs/sibionics-gs3-china.md`; Glucy, formerly JugglucoNG, `drivers/sibionics/SibionicsGs3*` +
`SibionicsGs1ProStoragePolicy.kt`, commit `689735cd`; **builds and passes its tests in CI (2026-12-28), never tried on a sensor or a phone**):
`xDrip/BluetoothTransmitter/CGM/SibionicsGs3/SibionicsGs3Protocol.swift` (frames `len cmd payload crc`, AES-128-OFB and RC4, builders and parsers,
16-byte records whose glucose fields carry a second AES layer, sensor address from `2A25` or the advertisement), `SibionicsGs3Session.swift`
(handshake with the V3 -> V3 plain -> V2 fallback, reading times and anchor, display-anchored values (the sensor gives one every 5th minute, its
correction is carried between), page processor, per-address state in UserDefaults `sibionicsgs3.deviceState.<address>`) and
`CGMSibionicsGs3Transmitter.swift` (connection; readings newest first, history marked `backfilledAt`, the cursor is written after xDrip has the
readings). Own Core Data entity `SibionicsGs3` (model `xdrip v48 SibionicsGs3` = v47 + entity, only a link to `BLEPeripheral`),
`BluetoothPeripheralType.sibionicsGs3ChinaType`, `CGMTransmitterType.sibionicsGs3China` (`FactoryValueXDripCalibrator`, 1-minute readings, warm-up 0,
15.5 days), discovery-list picker without Sibionics 2 names. A factory-new sensor is activated on connect, which cannot be undone. The international GS3
(US included) is the Sibionics 1 "GS3 sensor" switch; the add screen has a **Sibionics GS3** row that sets it. Vectors:
`tools/sibionics_gs3_reference/run.py <Glucy clone>` runs Glucy's own GS3 tests unchanged on the JVM.

## Sibionics GS1 Pro

Own sensor type, the China GS1 Pro (Glucy's `GS1PRO_CN`; `docs/sibionics-gs1-pro.md`; Glucy `drivers/sibionics/SibionicsGs1Pro*`,
commit `777bbc43a`, which marks it experimental; **never compiled by Xcode or tried on a sensor or a phone**; the pure parts and the
transmitter type-check with Swift on Linux): `xDrip/BluetoothTransmitter/CGM/SibionicsGs1Pro/SibionicsGs1ProProtocol.swift` (V3
commands: auth `0xE2`, sysinfo `0xF0`, activation `0x38`, history `0x39`; frames and ciphers are the GS3 China ones; package label
GS1 Data Matrix `(01)(11)(17)(10)(21)(240)`, advertised name = batch characters 3 to 8 + first 4 of the connection code, sensitivity =
its last 4), `SibionicsGs1ProSession.swift` (auth CN -> EU -> CN plain, clock, activation only for a factory-new sensor with a label that
matches, paging, record times = start + index minutes moved back when the sensor's clock is ahead, held when the phone's went back,
per-address state in UserDefaults `sibionicsgs1pro.deviceState.<address>`) and `CGMSibionicsGs1ProTransmitter.swift`. Values come from
the same `SibionicsGs3StoragePolicy` as GS3 China (record 0 is never forwarded). Own entity `SibionicsGs1Pro` (model
`xdrip v49 SibionicsGs1Pro` = v48 + entity), `BluetoothPeripheralType.sibionicsGs1ProType`, `CGMTransmitterType.sibionicsGs1Pro`
(`FactoryValueXDripCalibrator`, 1-minute readings, warm-up 0, 14 days, battery in %), discovery-list picker, the label is scanned on the
device screen (`SibionicsLabelScannerView` with `variant` nil). iOS gives no MAC: the identity is `2A25` (or the advertisement) and the
label is checked against the advertised name or serial number. Vectors: `tools/sibionics_gs1pro_reference/run.py <Glucy clone>`.

## Calibration of direct sensors

iCan, AiDex, Anytime, Ottai, CareSens Air, Sibionics GS3 China and GS1 Pro deliver the sensor's own mg/dL value and declare `overruleIsWebOOPEnabled()` true, so xDrip's calibration
button is active for them. `getCalibrator` gives them `Sibionics2XDripCalibrator(name: "FactoryValueXDripCalibrator")` (the xDrip+ weighted
curve used by Sibionics 2 in xDrip+ mode; the slope limits hold the slope at 1, so a fingerstick is an offset `bg - sensor value`, nothing
is written to the sensor). Before this they used `NoCalibrator`, whose calibration rows have slope 0, intercept 0 and zero confidences
(`Calibration.isNoCalibratorPlaceholder`): the entered value moved no reading, and `firstCalibrationForActiveSensor` (confidence != 0) never
found it, so the second and later fingersticks were dropped without a message. MQ and SmartGuide keep `NoCalibrator` because their drivers apply the
fingerstick themselves (`calibrate(calibration:)`), and so does an Anytime CT5 set to "Calibrate in the transmitter" (see Anytime below). Rules that came out of that:
- `RootApplicationCoordinator.calibrationsForCurveFitting` hides placeholder rows from a curve-fitting calibrator (old sensors still
  have them); `submitCalibrationValue` falls back to the oldest stored calibration when no calibration has confidence (MQ, Dexcom G7) and
  answers `sensorManagementCalibrationNeedsReadings` instead of "saved" when the calibrator creates nothing.
- Readings stored under `NoCalibrator` have `ageAdjustedRawValue` 0: `Sibionics2XDripCalibrator` copies `rawData` into it before it fits.
- The weighted fit is 0 / 0 when the sensor values it fits are all equal (a flat trace repeats its value): `repairDegenerateFit` replaces
  such a curve (or a NaN one) with the plain offset. Python port of the fit used for the test numbers: see the comment in
  `Sibionics2RegistrationAndDeliveryTests`.
- **Deleting calibrations** (calibration history screen, swipe a row or "Delete All Calibrations"; `CalibrationDeletionActions`,
  available only while the calibrator is `Sibionics2XDripCalibrator` or `Sibionics2JugglucoCalibrator`): `Sibionics2CalibrationRemoval.remove`
  moves every reading off the deleted calibrations (`Calibration.bgreadings` is a **deny** relationship, a reading that still points at the
  calibration makes the save fail), refits the calibrations made after it, evaluates the readings since the earliest deleted one again from their
  stored sensor value (older readings are not touched), then the coordinator runs the same hand-over as a probe code replay (post-processing,
  Nightscout/HealthKit replace, charts). The list shows calibrations of the last 4 days only, but "Delete All" passes `nil` ids and removes every calibration of the sensor (otherwise an older row would still be the first/last calibration).
  Never compiled, never tried on a phone.
- **Calibration data screen** (`docs/calibration-data.md`, Sensor management → the Calibration row, same availability as deletion; other sensors keep `CalibrationHistoryView`): points,
  fit graph and errors (`CalibrationData`), switch off/on and edit without deleting (`Sibionics2CalibrationEditing` over
  `Sibionics2CalibrationRecalculation`, shared with deletion). Switched-off ids live in UserDefaults `disabledCalibrationIds`
  (`CalibrationDisabledStore`, backed up, no model change): **every new reader of calibrations that fits or applies a curve must leave them
  out** (`CalibrationsAccessor.getLatestCalibrations` does unless `includingDisabled`, first/last too). Recalculation now evaluates a reading with
  the calibrations the live pipeline would use (xDrip+ mode: the newest one however old; before, a reading older than the 4-day window after the
  last calibration fell back to the sensor value). Journal offer (`JournalCalibration`, `experimentalJournalCalibrationOffer`, off): a typed,
  dictated or Siri BG check at most 20 min old opens the calibration prompt prefilled, never calibrates by itself. Numbers:
  `tools/calibration_data_reference.py`. Fixed with it: the delete action returned the "unavailable" warning after every successful deletion.

## Fork defaults

- Nightscout uploads every new reading (`storeFrequentReadingsInNightscout` defaults to true;
  toggle "Upload Every Reading" in Nightscout > What to send, the old developer row is hidden).
  Off restores upstream's one reading per 5 minutes.
- Apple Health (`storeFrequentReadingsInHealthKit`) and Dexcom Share (`dexcomShareUploadEveryReading`)
  also take every reading by default, with the same toggle in their settings.

## Experimental features (`docs/experimental-features.md`)

Settings → Experimental features (`SettingsRootSection.experimental`,
`xDrip/SwiftUIViews/Settings/ExperimentalSettingsView.swift`). The screen is `ExperimentalOverview`: what is on,
up to four simple switches (chosen once per visit) with the recommended set, then one row per theme:
Chart and Home, Trend, Glucose prediction, Treatments and devices (insulins, pens, meters, IOB/COB through Nightscout),
Alarms, Restricted mode, Power saving; each opens a screen with a titled section and a footer per setting. A row's `detail` is one
truncated line (beside a toggle it cuts after a few words), so explanations go in `ExperimentalSettingsViewModel.sectionFooter()`,
never in `detail`. Models in
`xDrip/Managers/Therapy/ExperimentalTherapy.swift`: JugglucoNG `GlucosePredictionKernel` +
treatment model, `JournalInsulinCurveCatalogue` (22 insulins), `InsulinActivityStack`.
Drawn only on the Home main chart via `GlucoseChartView.experimentalPlots(_:)`; the chart types
it needs live in `GlucoseChartView.swift` because that file is also compiled into the widget,
watch and notification extensions. A treatment's insulin is named in its `notes`
(`InsulinProfile.matching(notes:)`); every per-dose choice must round-trip through its
`shortName`. All off by default; COB is untouched, and IOB follows the curves only with the insulins on (see the IOB
capsules below). Also: `AlertKind.predictedLow` (raw 16),
prediction periods/body weight/protein-fat/intensity (notes tokens `P:20 F:15`, `intensity:light`),
`TherapyParameterEstimator` (sensitivity / carb ratio suggestions from clean corrections and meals, per
period, applied only on tap), `AlertKind.predictedHigh` (raw 17, `PredictedHighAlert`, JugglucoNG PRE_HIGH + `ForecastIobCoverage`),
`AlertKind.persistentHigh` (raw 18, `PersistentHighAlert`, JugglucoNG PERSISTENT_HIGH: stateless replay of 4 h of readings, run of values
above the alert value for `experimentalPersistentHighMinutes`, quiet while falling ≥ 1 mg/dL/min without ending the run, own group after High),
accuracy recorder (Application Support JSON, 14 days; `PredictionInspector` + `ExperimentalPredictionInspectorView` = JugglucoNG prediction inspector), Nightscout devicestatus forecast
(`openaps.suggested.predBGs.IOB`, only when no AID status is followed), and
`ExperimentalCompanionForecast` for widgets, Live Activity and watch (optional fields).
The line style reaches widgets/Live Activity/watch through optional `experimentalGlucoseLine`
fields, the Home mini chart, the Statistics day chart, the alarm screen, the alarm thumbnail and Siri's
chart through `GlucoseChartExperimentalPlots.styleOnly` (line only, no overlays), the expanded alarm
notification on iPhone and Watch through `experimentalGlucoseLine` in its userInfo
(`AlertNotificationDictionary`), and the landscape AGP chart through
`AGPChartView(drawsGlucoseAsLine:)`. IOB, COB and doses lie under its glucose in `AGPChartView(therapyLane:)`
(`AGPTherapyLane`, filled by `LandscapeTherapy`; every x value there is a Double). A new glucose chart passes the style too; only the BG adjustment
preview still draws points. Chart cursor
(`GlucoseChartCursor`, `GlucoseChartCursorGeometry` reported from the chart overlay, gesture in
`RootHomeMainChartView`) and insulin on board (`InsulinActivityStack.remaining/onBoard`,
`GlucoseChartExperimentalPlots.onBoardNow`) follow JugglucoNG `DashboardChart`/`JournalIobMath`.
Lowest and highest values (`GlucoseChartExtremes` in `GlucoseChartView.swift`, Glucy `DashboardChart.drawIndicator`, key
`experimentalChartExtremesEnabled`, **on by default**, main chart only; uncompiled, never seen on a phone): drawn in the chart overlay over the readings
of the visible window only (Glucy also scans half a window on each side and then drops an off-screen extreme), values at the
left edge with a dashed line, moved off their line only to keep the reading or the other value visible. The cards at the top
left start after `columnWidth`. Numbers from `tools/chart_extremes_reference.py`.
More from Glucy for the Home chart and the treatments list (**uncompiled, never seen on a phone**, user text in `docs/experimental-features.md`):
workout bars and sensor start / site change lines (`GlucoseChartEventMarks` in `GlucoseChartState.swift`, `experimentalChartEventMarksEnabled`);
range colours and dot size (`GlucoseRangeBand` / `GlucoseRangePalette` / `GlucoseDotScale` at the end of `ConstantsGlucoseChartSwiftUI.swift`,
which every target compiles; `experimentalGlucosePalette` is mirrored to the app group and sent to the watch in `WatchStatus.glucosePalette`,
a change posts `.glucoseColoursDidChange`; **a new place that colours a reading must ask the palette**); date jump
(`GlucoseChartScrollCoordinator.jump(to:)`) and a quick log button on the Home chart; undo after deleting a treatment (`TreatmentDeletion` in
`TreatmentsViewModel.swift`; a new deletion path should report one). All on by default.
IOB and COB capsules at "now" (mock-up 5, the owner's choice; `docs/user-guide/features.md` "IOB and COB on Home";
**uncompiled, never seen on a phone**): the grey IOB/COB panel above the Home chart, `ActiveInsulinCard` and
`InsulinActivityLegend` are gone. `RootHomeMainChartView.nowTherapy` (`RootHomeNowTherapy`) feeds `ChartNowMarker`
(`RootHomeChartViews.swift`) through `GlucoseChartView.nowMarker(at:content:)`, which gives the plot, the curve heights
on the line and the rects the capsules must keep clear. The pure `GlucoseChartNowMarker` (`GlucoseChartView.swift`)
places the capsules and picks the IOB: the insulin curves when the experimental insulins are on and no pump, AID or
main phone owns IOB (the owner picked 2.9 from NovoRapid's curve over the general model's 3.79), else what the panel
showed. A tap opens the insulin list, `TherapyMetricDetailsView` or the AID status. The row above the chart stays only
for pump/AID status. With the experimental insulins on, `TherapyMetricsManager` computes xDrip's own IOB on the curves too
(owner: NovoRapid everywhere), so the watch, Live Activity, glucose notification, Outbound `{iob}`, the landscape chart and
Home's IOB series carry the capsule's number: `insulinCurves()` / `curveIOB` = `ExperimentalDoseCalculator.insulinOnBoard`,
`TherapyTreatment.notes` names the insulin, `.BasalInjection` entries are fetched only then (an insulin that counts, e.g.
NPH), and `TherapyMetricState.number` rounds local IOB as the capsule does (Outbound keeps two decimals). The ten-hour model
is left for the insulins off; a pump's, AID's or main phone's IOB is untouched. A new IOB consumer must go through the manager.
Test numbers: `tools/chart_now_marker_reference.py` (`GlucoseChartNowMarkerTests`).
The iPhone's Home (owner's mock-up of 2026-12-31, `docs/user-guide/features.md` "The Home screen on iPhone"; **never compiled by
Xcode or seen on a phone**; its views and chart helpers type-check on Linux against stand-ins, the geometry's tests ran there):
`RootHomeView.phoneContent()` = `RootHomePhoneHeaderView` (pills, "…" menu with every former toolbar action: a new toolbar action goes there
and into `RootHomeToolbarView`, which the iPad and the night layouts keep), `RootHomePhoneGlucoseView`, the chart with
`usesHomeStyle`, the overview with a window frame, `RootHomeStatisticsCard`. `GlucoseChartView.homeStyle(_:)` is the chart's opt-in
(target band, no context labels, `GlucoseChartHomeLabels` places the values beside the line); the iPad, Statistics, widgets and the
watch do not set it. The data source row shows on the phone only for what the sensor pill cannot say
(`RootHomeState.showsPhoneDataSourceRow`): a new icon in that row must be added there. The alarm pill says "none snoozed", not
"on", because the snooze status does not know whether any alarm is enabled. `StatisticsManager.Statistics.hoursOfData` drives
"little data" and hides GMI (`RootHomeStatisticsCoverage`).

Adaptive prediction (`xDrip/Managers/Therapy/AdaptiveGlucoseForecast.swift`): JugglucoNG
`AdaptiveGlucoseForecast` + `AdaptivePredictionStore`; model JSON in UserDefaults
(`experimentalAdaptiveForecastModel`), daily refit on a private-queue context over 29 days of
`BgReading` dictionaries; alerts and Nightscout stay on the standard forecast. Fork extension:
`AdaptiveTreatmentFeatures` (insulin / carbs still to come, 30-minute treatment effect) as features
9–11, kept only when they beat the CGM-only model on the holdout (`usesTreatments`); every forecast
caller passes them, a treatment model without them has no answer. `PredictionAccuracySummary` (hourly, per
recorded model and horizon: RMSE, 10th/90th residual percentiles) feeds `ForecastBlend` (inverse-MSE
mix of adaptive and standard, recorded as model `blend`) and `PredictionRange` (band around the
forecast, `GlucoseChartExperimentalPlots.predictionRange`).
Power saving (`ExperimentalPowerSaving`, mode Off/On/Automatic, never while charging) throttles the
"every reading" uploads, Live Activity/widget refresh (`allowsRefresh`, urgent out of range), the
Home chart minute redraw and the adaptive refit — never readings or alarms. Alarms (`AlertKind.swift`/`AlertManager`):
`GDHDeltaRun` (JugglucoNG GDH delta alarm, replayed statelessly over 45 min of readings, change scaled
to 5 min), `SameDirectionAlertRule` (Fast Drop ↔ predicted low after a snooze) and
`ExperimentalQuietWindow` (sound/vibration held back, lows always break through) — all off by default. `SmartAlerting` (xDrip+ `BgReading.trendingToAlertEnd`, end of `AlertKind.swift`, key `experimentalSmartAlerting`, Settings → Experimental → Alarms → "Smart alarms",
`docs/experimental-features.md` "Smart alarms"): a Low or High alarm is skipped, with nothing snoozed, while glucose rises > 4 mg/dL in 5 min or > 10 in 10 (Low) / falls > 1 in 5 or > 2 in 10
(High); references picked by age and scaled to 5 and 10 minutes so 1-minute sensors match, both references needed, Urgent Low/High never skipped. Hooked in `AlertManager.checkAlertAndFire`
after the same-direction check. One switch for xDrip+'s smart alerting and smart snoozing. Vectors from `tools/smart_alerting_reference.py`; uncompiled. Basal injections
(Nightscout event type Note) always count in `ExperimentalTreatment.fetch`.

IOB and COB through Nightscout (`docs/experimental-features.md`, Settings → Experimental features → "IOB and COB
through Nightscout", UserDefaults `experimentalNightscoutIobUpload` / `experimentalNightscoutIobFollow`, both off;
JugglucoNG `NightscoutIobDeviceStatus` / `RemoteIobSnapshot`): `ExperimentalNightscoutIob` builds the devicestatus
(`openaps.iob.{iob,timestamp}` classic IOB + `jugglucong.{iob,eiob,cob}`, two decimals, device xDrip4iOS), the
cadence (5 min while insulin is on board or values move, 10 min idle — JugglucoNG's 15 would outlast the follower's
window) and the snapshot from this phone's own treatments only (`DataFlowPolicy.localTreatmentsOnly`, rapid insulins,
needs a dose in 24 h); uploaded by `NightscoutSyncManager.uploadExperimentalIobIfDue` next to the forecast upload and
never while an AID's status is followed. Follower: `NightscoutSyncManager.updateRemoteIob` polls `devicestatus?count=10`
(≥ 60 s apart) into `ExperimentalRemoteIobStore`; `ExperimentalRemoteIob` is fresh for 15 min (JugglucoNG 30);
`TherapyMetricsManager.resolve(remoteIob:)` shows it as `TherapyMetricSource.remote` on the Home IOB/COB row only
(`snapshot(includesRemoteIob:)`, labelled "Remote IOB/COB", details sheet shows eIOB), and only when
`DataFlowPolicy.showsRemoteIob` holds and the local treatment window is confirmed empty — a phone with treatments keeps
its own values (JugglucoNG prefers remote), so remote and local never mix. Watch, widgets, Live Activity and chart never see
remote values. Uncompiled, never tried on a real Nightscout or a JugglucoNG phone.

Trend engine (`TrendEngine`, `CausalGlucoseFilter`, `ExperimentalTrendEngine` at the end of ExperimentalTherapy.swift;
JugglucoNG `logic/TrendEngine.kt`, `CausalGlucoseFilter.kt`, `TrendWindows.kt`; keys `experimentalTrendEngine` and
`experimentalTrendEngineCausalFilter`, both off): for every sensor in master mode (JugglucoNG applies it to every sensor) it
overwrites `calculatedValueSlope`/`hideSlope` at the end of `BgPostProcessingManager.recomputeSlopes` (it runs after every new
reading and every replay and replaces the slope `Calibrator.findSlope` gave at creation, which only the Loop-delay minute list
still sees), with a cadence-scaled, recency-weighted regression over the readings before each
one (suppressed 5-minute-cadence readings are input, never written); no engine trend (< 2 readings) keeps xDrip's slope. Arrow
thresholds stay xDrip's (the engine's `stateFor` 0.5/1/2 is ported and tested, not used for the arrow). Values, uploads of values,
Fast Drop/Rise (they compare two readings) and the delta are untouched; the causal Kalman filter feeds only the regression and
never a stored/displayed value. Vectors in `TrendEngineTests` come from the unchanged Kotlin run on the JVM.

Apple Health activity (`docs/experimental-features.md` "Apple Health activity", Settings → Experimental features → Treatments and devices; keys
`healthActivityWorkoutsEnabled` / `healthActivityShowSteps` / `healthActivityShowHeartRate`, all off; JugglucoNG `HealthConnectActivityImporter`; **uncompiled,
never tried on a phone or an Apple Watch**; read only, nothing is written to Apple Health): `xDrip/Managers/HealthKit/HealthKitActivity.swift`. Workouts:
`HealthKitActivityManager` (created in `RootApplicationCoordinator`, runs on app active, protected data available, a new reading at most every 5 min, and the
settings button) reads the last 14 days with a plain `HKSampleQuery` (no anchor), `HealthWorkoutPlanner.plan` decides, `HealthWorkoutImport.write` creates
`TreatmentType.Exercise` entries (start = workout start, value = whole minutes, `enteredBy` "Apple Health", notes `intensity:<raw>` exactly as the editor writes it,
Nightscout sync requested). Intensity = `HKMetadataKeyAverageMETs` (< 3 light, < 6 moderate) else `HealthActivityAccess.typeIntensity` (not JugglucoNG's duration rule).
A workout is skipped when an Exercise entry overlaps it by ≥ min(120 s, half its length) (hand entries, earlier imports, an iPhone and a Watch recording one session),
and every decided workout id goes into a UserDefaults ledger (`healthActivityImportedWorkouts`, 15 days, excluded from backups) so an edited or deleted entry is
never re-imported; a deletion in Apple Health deletes nothing. Step-record import (JugglucoNG turns ≥ 250 steps into entries) is not ported on purpose: it inflates the
forecast. Steps and heart rate: `HealthActivitySeries.load` (`HKStatisticsCollectionQuery`, bucket 5–60 min from the window, 2-min cache) fills
`GlucoseChartExperimentalPlots.steps/heartRate`, drawn by `GlucoseChartView.activityMarks` in the insulin lane (steps bars, heart-rate line, `heartRateRuns` breaks at
> 3 buckets), legend `HealthActivityLegend`, cursor card line; display only, shown with treatments, main chart only. iOS never says whether read access was
granted (a refusal looks like empty data); no background delivery (needs an entitlement the app lacks). `NSHealthShareUsageDescription` now says reads.
Test numbers: `tools/health_activity_reference.py`.
Body weight from Apple Health (Glucose prediction → under Body weight, key `healthActivityWeightEnabled`, off; Glucy `syncLatestWeight`; **uncompiled, never
tried on a phone**): `HealthWeightImport` in the same file writes the newest weigh-in (10-400 kg, ≤ 30 days old, newer than the one applied last, stored in
`healthActivityWeightSampleDate`/`Kg`, excluded from backups) into `experimentalBodyWeightKg`, so a typed weight stays until the next weigh-in. Read by
`HealthKitActivityManager.syncWeight` with the workouts' triggers; its own permission request (`weightReadTypes`); `ExperimentalBodyWeightSettingsRefresh`
(one modifier in `SettingsListView`) rebuilds the rows when the value arrives. Only Fiasp and Levemir curves depend on the weight.

Blood pressure and resting heart rate (same doc section and file, `// MARK: - Blood pressure`; keys `healthActivityShowBloodPressure` /
`healthActivityShowRestingHeartRate`, both off, each asks for its own types; **uncompiled, never tried on a phone**): Glucy
`HealthConnectBloodPressure` + `pairRestingPulsesToBloodPressure` (same source, ≤ 60 s, one pulse per measurement; ranges 40...300 / 20...200 /
25...250; pulse from `.heartRate` or `.restingHeartRate`). Read live, never stored: rows in the Treatments list (`TreatmentListItem`, read only,
filter chip `healthActivityBloodPressureInList`), marks at 14 % of the chart's domain (`GlucoseChartExperimentalPlots.bloodPressure`, grouped
under 44 pt, main chart, with treatments), cursor card ±5 min. Statistics → CGM data card `StatisticsRestingHeartRateCard` (fork addition:
`HealthRestingHeartRate` window of whole days, comparison needs ≥ 3 days in each period and the earlier ≥ 60 % of the current).

Food library (`xDrip/SwiftUIViews/Treatments/FoodLibrary.swift`, button in the carbs treatment
editor, no setting): JugglucoNG staples embedded as a `key|carbs|protein|fat|portions|en|uk` table,
custom foods and recents as UserDefaults JSON, Open Food Facts search/barcode (network only on
request). It fills the editor's carbs/protein/fat; the foods are kept with the entry as `MealComposition` in its notes
after the `P:`/`F:` tokens (no Core Data change), shown in the Treatments list and the editor's Meal section. Food
keys starting `meal:` are foods rebuilt from a logged meal and never enter the recent list. `FoodLibrary.Recent.uses` counts meals
for "You often take" (nil in older data). The amount field of `FoodIngredientRow` keeps its own text, so the total follows every digit. Nightscout returns notes only
for `TreatmentType.notesRoundTripWithNightscout` types (insulin, basal injection, note): the matcher, the change check and
the history import must not compare or overwrite the notes of the others, or a carb entry with tokens is duplicated.

Custom insulins (Experimental features → Insulins → Custom insulins, `docs/experimental-features.md` "Custom insulins"):
`CustomInsulin` / `CustomInsulinStore` (UserDefaults `experimentalCustomInsulins`, in backups) and the
`InsulinProfile.custom` case in `ExperimentalTherapy.swift`; the curve is the fork's `timingCurve` over onset, peak and end.
`InsulinProfile.bolusChoices`/`basalChoices` are computed (built-in + custom), `allCases` includes archived ones; delete
only archives, a rename keeps `formerNames`, so logged doses keep resolving by whole-word name match. A cache that
depends on curves must include `CustomInsulinStore.signature()`. Tests: `CustomInsulinTests` / `MealCompositionTests`,
numbers from `tools/meals_and_custom_insulins_reference.py`.

Food photo (`docs/food-photo.md`, Settings → Experimental features → Treatments and devices → Meals, key `experimentalFoodPhotoEnabled`, off;
no JugglucoNG counterpart; **uncompiled, never tried on a phone, a LiDAR frame, Apple Intelligence or the real API**):
`xDrip/Managers/Therapy/FoodPhoto/` = `FoodPhotoVolume.swift` (`FoodVolumeEstimator`: depth map → table-ring plane fit with robust trimming → plate level
by histogram mode → food above plate → mL; fixed ±30 % band), `FoodPhotoComposition.swift` (`FoodPhotoGuessList.sanitised`, `FoodPhotoMealBuilder` matching to
the food-library staples + custom foods, grams = volume × share × density from the library's cup/tbsp/tsp, default 1.0 g/mL flagged; `FoodPhotoPipeline` policy;
`FoodPhotoCloudCodec`), `FoodPhotoEngines.swift` (`FoodPhotoEngine` protocol; on-device engine = Apple Foundation Models, **text only in the iOS 26 SDK**, fed
Vision classifier labels + volume + hint, so it never sees the photo; cloud engine `FoodPhotoCloudEngine` over URLSession, one of `FoodPhotoProvider` anthropic (Messages API, default `claude-opus-5-5`) / openAI (Responses API) /
openRouter / gemini (chat completions) / custom https address, the user's own key per service in the Keychain (`FoodPhotoKeychainKeyStore(account:)`), the model per
service in UserDefaults, a searchable model list `FoodPhotoCloudModelPicker` read from the service at every open: OpenRouter's public list with no key, free models first, `FoodPhotoCloudModelList.entries`) and `FoodPhotoViews.swift` (AVFoundation camera with depth, flow screen, settings screen).
The cloud is an optional fallback only and **every photo is confirmed on a prompt** (`confirmCloud`) before it leaves the phone; the image is re-encoded without
metadata. The result opens in `FoodPickerView(initialMeal:photo:)` and reaches the treatment only after "To the entry"; `FoodPhotoNotice.check` is a card of its own there and must stay visible. Tests (`FoodPhotoTests`) use numbers from
`tools/food_photo_reference.py` (Python port, synthetic depth scenes with an LCG and Float32). A vision-language engine (MLX VLM, or image attachments in a newer
SDK) would be a new `FoodPhotoEngine`; unverified: the `anthropic-version`/fallback-beta values, depth unit/orientation on a real device, Foundation Models availability.
Second on-device engine **vision model** (`FoodPhotoMLX.swift`, picker `experimentalFoodPhotoLocalEngine` apple/mlx, default apple; reads the photo itself, kind `.local`):
`FoodPhotoMLXCatalog` lists eleven MLX vision models with their Hub sizes (Qwen3.5 0.8B/2B/4B, Qwen3-VL 2B/4B, LFM2.5-VL, Ministral 3 3B, Gemma 3 4B, SmolVLM2, Qwen2-VL; default `mlx-community/Qwen3.5-2B-MLX-4bit`, any id can be typed; each carries the vision tower, checked in its `model.safetensors.index.json`) and how each is asked: the small
ones for lines `food name | percent` (`FoodPhotoPrompt.listUser`: instructions in the user turn plus a food list of the library's staple names to copy, so that the answer matches the library; read by `FoodPhotoPlainListCodec`), the large ones for the cloud JSON, both through `FoodPhotoLocalAnswerReader` (it cuts out `<think>` blocks; the session passes `enable_thinking: false`). Each engine's answer goes to the trace file (category `FoodPhoto`).
The files are fetched by `FoodPhotoModelDownloader` (Hub listing `?blobs=true` -> `FoodPhotoModelPlan`, **background `URLSession`** so it survives a locked screen, a lost connection
and a closed app; `AppDelegate` forwards `handleEventsForBackgroundURLSession`) into Application Support/`FoodPhotoModels/<owner>--<name>` (`FoodPhotoModelStore`); analysing makes no network
request and loads the folder (`ModelConfiguration(directory:extraEOSTokens:)`, `FoodPhotoNoDownloader`). `FoodPhotoMemory` refuses a model whose weights + max(512 MB, a third) exceed
`os_proc_available_memory()` (iOS ends an app over its limit silently; the three ~3 GB models are refused on most phones); MLX's cache is limited to 32 MB and cleared after each photo; the
GPU refuses background work, so analysing needs the app on screen. **The app links four Swift packages and its minimum is iOS 17.0** (widget 16.2, notification extension 17.4 unchanged):
`mlx-swift-lm` upToNextMinor 3.32.3, `mlx-swift` exact 0.32.3, `swift-huggingface` upToNextMajor 0.9.0 (**linked but no longer imported**), `swift-transformers` upToNextMajor 1.3.0, no
`Package.resolved`. The pins follow the CI's Xcode 27.1: `mlx-swift` 0.32.3 is the first release that builds with the iOS 27 SDK and still starts on iOS before 26.4 (move Xcode and the two pins together). The package macros are not
used (no swift-syntax/macro trust): the tokenizer bridge is written out (`FoodPhotoTokenizerLoader`) and the file is behind `#if canImport(MLXVLM) && ...` (`FoodPhotoMLXSupport.isLinked`). No
increased-memory entitlement (needs the fastlane `identifiers`/profile setup). Written against package sources read from a clone, **never built**: package resolution, the Cmlx compile and every MLX API
call are first checked by the CI. **Apple Intelligence** is asked in English and is not gated on `supportsLocale` (that is for apps that prompt in the person's language); "model not ready" (what the owner's Ukrainian phone showed, likely because Apple's
languages do not include Ukrainian) names the phone's language, the settings card has Check again and Use the vision model, and `FoodPhotoLocalModel.effectiveEngine` uses the downloaded vision model when Apple cannot answer (and `localChoices` queues it behind Apple when Apple says available, so a refused request still reaches it); the system's error text is shown. Failures are named by engine in the problem list (`FoodPhotoEngine.title`).

Sign in with ChatGPT (`FoodPhotoChatGPT.swift`, provider `.chatGPT`, picker label "ChatGPT plan (Plus or Pro)"; **a ChatGPT Plus or Pro subscription is required** and the settings card says so; **uncompiled,
never tried against OpenAI or on a phone**): OpenAI's "ChatGPT plan usage" route for open-source/local apps (`developers.openai.com/siwc`, notes in `docs/food-photo.md`): authorization code + PKCE, dynamic
registration (`dynamic_agent_client`, persisted `urn:uuid:` host id, one issued client id per verified account in UserDefaults `foodPhotoChatGPTAccounts`: "Sign in as" reuses it, "Use a different ChatGPT account" registers anew), redirect `http://127.0.0.1:<port>/auth/callback` served by `ChatGPTLoopbackServer` (NWListener on 127.0.0.1) while the page
is in an `SFSafariViewController`, tokens as one JSON `ChatGPTSession` in the Keychain item `chatgpt-session` (the provider's `FoodPhotoKeyStoring` store, so "has a key" means "is signed in"), `ChatGPTAccount` actor
(one in-flight refresh dropped when the person signs out or in meanwhile (`generation`), a 401 forces one refresh, only an unusable refresh token signs out, sign-out clears first and revokes), ID token checked (`ChatGPTJWT`, RS256 via `ChatGPTRSA`/JWKS, a missing key is accepted on TLS, a bad signature is not), the
`chatgpt.tokens.use.direct` scope required; the request is a streamed Responses call (`ChatGPTRequest`, `store: false`, `stream: true`, no temperature/limits/schema) read by `ChatGPTStreamReader`; errors are `ChatGPTProblem`
(documented `subscription_sharing_*` codes). Engine kind stays `.cloud`, so every photo is still confirmed. **Claude and Google sign-in is not ported on purpose**: Anthropic's and Google's terms forbid using subscriptions through
another app. The host id, saved accounts and welcome flag are excluded from backups (`BackupService`). Vectors in `FoodPhotoChatGPTTests` come from `tools/food_photo_chatgpt_reference.py`.

Camera depth overlay and scan view (`FoodDepthVisual` at the end of `FoodPhotoVolume.swift`, `FoodDepthFrame`/`FoodPhotoDepthBadge`/`FoodPhotoScanView` in `FoodPhotoViews.swift`): the preview gets a live
distance-coloured **outline** of the objects (`edges`: the nearer of two neighbours whose distances differ by more than 4 %, noise dropped; red 20 cm to blue 80 cm, two pixels wide, turned a quarter turn clockwise for the portrait screen; a full-frame colour wash looked like it floated), a badge with the sensor (LiDAR/dual camera), the median distance of the middle block
and advice (good 30 to 55 cm turns the ring green); while analysing, the photo with the overlay and a sweeping light (still with Reduce Motion). Frames come from `AVCaptureDepthDataOutput` at
about 8 fps. Settings buttons use `FoodPhotoButtonStyle` (primary/secondary/destructive) and model cards instead of blue text links. Form layout rule: rows with a clear `listRowBackground` live only in sections of such rows (`foodPhotoPlainRow`); buttons and notes inside an ordinary card use `foodPhotoInnerRow`, otherwise the grouped card is cut in pieces. Python reference for the new tests: `tools/food_photo_models_reference.py`.

Dose calculator and uncovered insulin warning (`docs/experimental-features.md` "Dose calculator", Settings → Experimental features → Treatments and devices → Meals; keys
`experimentalDoseCalculatorEnabled` / `experimentalUncoveredInsulinWarningEnabled` / `experimentalUncoveredInsulinWarningWithoutCarbs`, all off; Glucy
`JournalDoseCalculator.insulinForCarbs` + `IobCobRisk.classify`; **uncompiled, never tried on a phone**): pure `ExperimentalDoseCalculator` / `ExperimentalIobCobRisk`
in ExperimentalTherapy.swift; editor section `DoseCalculatorSection` + `updateDoseAdvice` (view model, new carb entries only), Home chip `UncoveredInsulinChip`
(`GlucoseChartExperimentalPlots.uncoveredInsulin`). Deliberate deviations from Glucy: never the preset ratio or sensitivity (both keys must exist), rounded down to
the pen step (Glucy: nearest 0.5 U, at least 0.5), nothing below the low mark or for a meal over 15 min from now, nothing while a pump or AID owns IOB, the risk is a
line on screen, not a notification. The paired insulin entry is written only with its toggle on, and an unedited amount is cleared when the suggestion goes away.
Vectors: `tools/dose_calculator_reference/run.py <Glucy clone>` (Glucy's code and tests unchanged on the JVM against the Python port `port.py`); tests
`ExperimentalDoseCalculatorTests` at the end of `ExperimentalFeaturesTests.swift`.
The sum on screen is `DoseCalculation` (mock-up 17): `Suggestion.correctionUnits` already has the insulin on board taken off, so **never list
`creditUnits` beside it as one more part**.

Amount assist (`TreatmentAmountAssist`, JugglucoNG `JournalAmountAssist`, no setting): stepper step and
usual amount in `TreatmentEditorViewModel` from xDrip-typed entries (`enteredBy` nil or the app name).

Entry panel (mock-up 9 of the new-entry set, the owner's choice; `docs/experimental-features.md` "Entry panel"; **type-checked against
stand-ins only, never seen on a phone**): `TreatmentEditorContainerView` shows `.add` and `.new(type)` as `TreatmentEntryPanel` on the iPhone
(end of `TreatmentEditorView.swift`), so every screen that presents it in a `.sheet` gets the panel; `.edit` and the iPad keep the form. One
`TreatmentEditorViewModel` per type (`.id(type)`) is behind both the panel and its form ("More"), so limits, rounding and saving are the form's:
**a new field goes into `TreatmentEditorView`, a new limit into the view model**. The ruler is `TreatmentAmountRuler` (pure, no momentum). Home
alone passes `draftChanged`: it keeps the background usable, marks the draft on the chart (`GlucoseChartView.draftMarker`, `ChartDraftMarker`),
replaces what is under the chart with a spacer of the panel's height (`TreatmentEntryPanelLayout`) and locks the phone upright
(`RootHomeActions.entryPanelChanged`), because turning it would replace Home and lose the draft. Tests: `TreatmentAmountRulerTests`,
`TreatmentEntryPanelTests`.

Glucose meters (`GlucoseMeterGATT`, `VerioMeterSession`, `GlucoseMeterLink` in ExperimentalTherapy.swift,
`GlucoseMeterSettingsView`): own CBCentralManager, readings saved as BgCheck treatments
(`GlucoseMeterImport`), paired meter in UserDefaults `experimentalGlucoseMeter`; Satellite = `SatelliteMeterProtocol`/`SatelliteMeterSession`.
Meter readings as calibrations (`docs/meter-calibration.md`, xDrip+ `bluetooth_meter_for_calibrations(_auto)`, setting Off/Ask me/Automatic in
`MeterCalibrationStore`, default off; **uncompiled, never tried with a meter**): `GlucoseMeterLink.finish` offers the newest new record
(`MeterCalibrationStore.offer`, UserDefaults JSON, handled-until ledger) and posts `.meterCalibrationCandidateAvailable`;
`RootApplicationCoordinator.evaluateMeterCalibration` (also after every new sensor reading while one waits) asks the pure
`MeterCalibration.decide` (numbers verified by `tools/meter_calibration_reference.py`) and either opens the calibration prompt prefilled
(`requestCalibration(meterReading:)`), calibrates through `submitCalibrationValue(valueInMgDl:)`, waits or drops it. Only for the direct sensors
(`MeterCalibration.supports`, not MQ). Because xDrip4iOS calibrates against the latest reading at the current time, a reading is used only in
a 20-minute window (Ask) or the 5 to 15 minute window after the measurement (Automatic), where xDrip+ can pair it with an older reading
(12 h). Automatic needs an earlier calibration and none in the last hour, and a steady trend/noise by `CalibrationReadinessEvaluator`.

GlucoMen Aero 2K NFC meter (`docs/glucomen.md`, xDrip+ `glucosemeter/glucomen`; Settings → Experimental features → Treatments and devices → Glucose → GlucoMen (NFC);
**uncompiled, never tried on a real meter or an iPhone**): `xDrip/Managers/Therapy/GlucoMenMeter.swift` holds everything. Pure parts: `GlucoMenDevice` (identified by the ISO 15693 tag identifier,
`E0 02 26` in its last bytes, either byte order; memory map in blocks: serial 6, index 8, ketone records 9 (max 100), glucose records 209, two blocks a record), `GlucoMenCommand`
(request `02 33 <block> <count-1>`, xDrip+ `T5StRead`), `GlucoMenSerial` / `GlucoMenIndex` / `GlucoMenRecord` (8 data bytes, check digit `d0+d1+d2+d3+10*d4+d5+d6`, value in tenths
of mmol/L, mg/dL records not read), `GlucoMenWalk` (xDrip+ `ProcessingThread` stop rules: first known result unless the memory is full, first result older than 30 days) and
`GlucoMenReader` (serial → index → glucose newest first → ketones, three tries a read, 50 s budget because the NFC session ends at 60 s, over a `GlucoMenBlockSource`). The CoreNFC
`GlucoMenScanner` tries `extendedReadMultipleBlocks` first and, if nothing has been read yet, the raw `sendRequest` bytes xDrip+ sends. Results become BG checks through
`GlucoseMeterImport` (`enteredBy` "GlucoMen <serial>") and ketones Note treatments ("Ketone 2.4 mmol/L"); `defaults.nightscoutSyncRequired` is set. Meters read are in UserDefaults
`glucoMenMeters` (excluded from backups), the ketone choice in `glucoMenReadKetones`. Vectors in `GlucoMenTests` come from the unchanged Java on the JVM
(`tools/glucomen_reference/run.py`). Unverified: how CoreNFC sets the request flags of an extended command, the tag identifier byte order on iOS, a long run of single reads without a
lost tag (an ST forum thread mentions `restartPolling`), the meter's real record count and ordering when its memory is full.

Insulin pens (`xDrip/Managers/Therapy/InsulinPenReader.swift`): Swift port of JugglucoNG
`NovoPen/opennov` (NFC Type 4 `PenT4` → `PenPHD` record → IEEE 11073 `PenMessage`/`PenMachine`,
run by `PenSession` over a `PenTransport`), `PenDoseParser`, `InsulinPenStore` (UserDefaults JSON,
cursor = newest reviewed pen counter) and `InsulinPenImport`. `PenManualMergePlanner` (JugglucoNG): a dose
that confirms a hand-written insulin entry (same insulin, amount, ≤ 15 min, in order) moves that entry to the
pen's time instead of adding it twice; imported doses carry `enteredBy` "Insulin pen". CoreNFC needs the NDEF AID
`D2760000850101` in Info.plist `...iso7816.select-identifiers`. Tested only against the
`SimulatedPen` in the tests (verified with a Python port) — never against a real pen.

Bluetooth insulin pens, InPen and Pendiq 2.0 (`docs/ble-pens.md`, xDrip+ `insulin/inpen` and `insulin/pendiq` by JamOrHam, GPL-3.0; part of Settings → Experimental features → Insulin pens;
**uncompiled, never tried on a real pen**): second half of `xDrip/Managers/Therapy/InsulinPenReader.swift` (`// MARK: - Bluetooth pens`; no new file). Pure value types `InPenProtocol`/`InPenRecord`/`InPenPlan`/`InPenSession`/`InPenPrimeDetection`
and `PendiqProtocol`/`PendiqPacketStream`/`PendiqPacket`/`PendiqSession` take what the pen said and answer with commands (reads, writes, subscribes, fragments to send), so scripted pens drive them in `BluetoothPenTests`; `BluetoothPenLink`
(own CBCentralManager, like `GlucoseMeterLink`) is the only radio code, with an optional pending connection per paired pen ("Keep connecting in the background"; no state restoration, so not after the app is ended).
`InsulinPen` gained `kind`, `peripheral`, `name`, `advertisementFlags`, `readCursor`, `pending`, `battery`, `remainingUnits` (all optional, old JSON still loads; `PenDose` is Codable): `cursor` is how far the person reviewed,
`readCursor` how far the pen was read, `pending` the doses in between (identity = the pen's own counter: the InPen's record index, the Pendiq's dose time). `BluetoothPenInbox` stores a read and, with
"Add doses automatically" (default on, xDrip+'s behaviour), imports it through `InsulinPenImport.review` + `write` exactly like the review's default ticks (also on app activation, for a held dose). InPen: bonding packet = AES-128 of the priming
dose byte keyed from the pen's advertisement bytes 11...13, which CoreBluetooth does not give (**`InPenAdvertisement.reconstructedRecord` is a guess**, traced under category `InsulinPens`; an already authenticated pen needs none);
air-shot detection (`InPenPrimeSettings`, xDrip+'s `inpen*` keys); a counter that went back restarts the read (fork addition). Pendiq: custom service `0783B03E-8535-B5A0-7140-A304D2495CB7` (Java pads the 7-digit group),
CRC-16/CCITT framing, status → PIN check → optional dose to dial → clock (zone's raw offset, no DST) → log newest first until a known dose or two days; a reply that fails its CRC is dropped (xDrip+ ignores the CRC). Vectors from `tools/ble_pen_reference.py`.
Not ported: Pendiq live-report restart, dose preparation from the treatment editor, an InPen rewind note entry.

Outbound API (`docs/outbound-api.md`, JugglucoNG `OutboundApi`, Settings → Sharing and services; no VK / Delta Chat): Telegram bot
(`sendMessage`, then `editMessageText` on the last message inside a window, unchanged values skipped) and custom JSON webhook (standard body
`xdrip.outbound.glucose.v1` or a body template), one trigger (every reading / low / high / outside range) and minimum interval per destination.
`xDrip/Managers/OutboundApi/OutboundApi.swift` (`OutboundApiPlanner`, `OutboundApiDispatcher` over `OutboundApiTransport`, `@MainActor OutboundApiManager`),
`OutboundApiSettingsView.swift`. Hooked in `RootApplicationCoordinator.processNewGlucoseData` beside the Dexcom Share upload (foreground or BLE wake,
with a background task); `ExperimentalPowerSaving` raises the interval to 5 min unless urgent. Token, URL and headers live in the Keychain
(`OutboundApiKeychainSecretStore`, one item per destination), config/state in UserDefaults `outboundApiDestinations` / `outboundApiState`, all excluded
from backups. iOS has no timer, so JugglucoNG's stale/missed message is a note posted before the next reading (`gapNotice`), never on time.
Placeholders `{raw}`, `{iob}`, `{cob}`, `{temp}`, `{battery}` and per insulin (`OutboundApiInsulinTokens`, `OutboundApiExtrasReader`) read only
what a template names; tests `OutboundApiExtraTokenTests` (passed with Swift on Linux, numbers from `tools/outbound_tokens_reference.py`). Not
ported: retries, Activity Log entries. Never tried against Telegram.
Third destination **InfluxDB** (`docs/outbound-api.md` "InfluxDB", port of xDrip+ `InfluxDBUploader`, `OutboundApiPreset.influxDB`, **uncompiled, never tried against a
server**): `OutboundApiInflux` builds line protocol with xDrip+'s measurements/tags/field names AND field types (`glucose`: floats + `rssi=100i`, `noise=1i`, string
`direction`; `meter`; `calibration` with `scale=1i`; an integer field must stay an integer or InfluxDB refuses the point) and `POST <address>/write?db=&rp=&precision=ms`
(path of the address kept, Basic auth from the user name/password, headers override). Unlike the other destinations a write is a **batch**: `OutboundApiInfluxBatchPlanner`
adds the readings after `OutboundApiDestinationState.influxWrittenUntil` (24 h, 1500 max, trigger and interval applied, none on the first write) and
`OutboundApiManager.influxBatch` adds the calibrations since `influxCalibrationsUntil`; both cursors move only on 2xx or 400, never for a test, so a failed write is made up
later. User name/password are Keychain secrets (`OutboundApiSecrets`). Plain http to the local network needs `NSAllowsLocalNetworking` + `NSLocalNetworkUsageDescription`, added to
Info.plist (remove them if the owner objects: then only https works). Test numbers: `tools/influx_line_protocol_reference.py`.

Alarm escalation (`docs/alarm-escalation.md`, xDrip+ Emergency Assist `eassist` ported as unanswered-alarm escalation, Settings → Alerts and notifications → Alarm escalation; off by default;
**uncompiled, never tried on a phone, against Telegram or a webhook**): pure policy at the end of `AlertKind.swift` (`AlarmEscalationSettings`, `AlarmEscalationState` episodes keyed by `AlertKind` raw value,
`AlarmEscalationPolicy` noteRaised / noteConditionEnded / acknowledge / reconcile (9 mg/dL margin through `AlertKind.episodeIsResolved`) / due / record, `AlarmEscalationMessage`, `AlarmEscalationStore` in UserDefaults
`alarmEscalationSettings` / `alarmEscalationState` / `alarmEscalationLastLocation`, all excluded from backups); delivery and location at the end of `OutboundApi.swift` (`AlarmEscalationManager` evaluate / sendTest /
requestAssistance, `AlarmEscalationLocator` CoreLocation when-in-use `requestLocation` 8 s + last place seen with the app open ≤ 6 h + `CLGeocoder` 5 s); screen in `OutboundApiSettingsView.swift`. iOS cannot send an SMS in the
background, so the message goes to the Outbound API destinations with `receivesEscalations` (independent of the destination's `enabled`, which is only about readings): a new Telegram `sendMessage` each time (never an
edit) or the webhook body `xdrip.outbound.escalation.v1` (`OutboundApiRequestBuilder.escalationBody`). Hooks in `AlertManager`: an episode opens when an alarm is raised with delay 0 (`checkAlertAndFire`), ends when the
condition ends or the alarm is off, and is answered **explicitly** (snooze action or picker, picker cancel, notification tap, app foreground, snooze all; a swipe is not an answer: snooze timestamps are not used because
`getSnoozeValue()` wipes expired stamps and the auto snooze at raise time sets one too); answering one kind answers its direction (verylow + low, high + veryhigh). Evaluated only after a fresh reading has been checked
for alarms (`checkAlerts`, foreground or Bluetooth wake): **no timer, nothing is sent while no readings arrive**. xDrip+ rules kept: `since > threshold`, urgent low before low before high, defaults 60 / 60 / 240 min
(low / urgent low on, high off, ranges 5...360 / 5...360 / 5...720). Changed: the 3 h limit is per direction, and starts only when at least one destination was reached; a failed send is retried at the next reading, at most
every 5 min. Not ported: SMS, `DEVICE_INACTIVITY` / `EXTENDED_MISSED_READINGS` (xDrip+ never raises them). `requested_assistance` is the "Ask for help now" button, `testing_feature` the test button (does not use the 3 h limit).
Location is optional (off), "when in use" only (`NSLocationWhenInUseUsageDescription`), used on a phone in master mode only. Test numbers: `tools/alarm_escalation_reference.py` (`AlarmEscalationTests`). Unverified: CoreLocation during a
Bluetooth wake, the delegate/actor code of the locator, the UI.

Time-sensitive alarms and reliability check (`docs/reliability-check.md`, Settings → Alerts and notifications → Reliability check; idea from JugglucoNG `CgmReadiness`; **uncompiled, never tried on a phone,
never signed with the new capability**): the main alarms in `AlertManager.checkAlertAndFire` (and the one-off sensor failure alarm) now get `content.interruptionLevel` from
`AlertKind.notificationInterruptionLevel(policy:)`; `AlarmInterruptionPolicy` (UserDefaults `alarmInterruptionPolicy`, Off / "Lows and urgent alarms" default / All alarms) is at the end of `AlertKind.swift`
with the pure `AlarmReliabilityEvaluator` (inputs `AlarmReliabilityInputs`, findings `AlarmReliabilityItem`, text table `reliability.*` in SettingsViews.strings) and the cache of the last summary; the probe, view model, screen
and the settings row provider are at the end of `AlertsSettingsView.swift`, started from `RootApplicationCoordinator` (`AlarmReliabilityProbe.start()`, Bluetooth state through `bluetoothStatusProvider`).
Entitlement `com.apple.developer.usernotifications.time-sensitive` in both `xdrip*.entitlements`; **the App Store Connect API refuses `USERNOTIFICATIONS_TIMESENSITIVE` as a capability type**
(the "2. Add Identifiers" run failed on it, so the lane no longer lists it): **the owner ticks "Time Sensitive Notifications" on the app's App ID in the Apple Developer portal and runs "3. Create Certificates" once,
otherwise the signed build fails (profile lacks the entitlement).** No Critical Alerts (Apple approval). iOS has no API for the Focus that is on, so that is a note, not a check. Background App Refresh is only a tip
(the app declares no `fetch` mode). Tests: end of `MissedReadingSnoozeTests.swift` (`AlarmReliabilityTests` plus three alarm-level tests with the missed reading harness).

System alarms through Silent mode (`docs/reliability-check.md` "Ring through Silent mode", AlarmKit, iOS 26+, no JugglucoNG counterpart; **uncompiled, never tried on a phone,
scheduling from a Bluetooth wake is unproven**): opt-in per kind (urgent low, missed readings) on the Reliability check screen. Pure rules `SystemAlarmPolicy` / `SystemAlarmStopLedger`
in `AlertKind.swift`; `AlertManager` talks to `SystemAlarmScheduling` (tests pass `TestSystemAlarms`), `AlarmKitCenter` at the end of `AlertManager.swift` keeps one alarm per kind
(UserDefaults `systemAlarmIds`, calls serialised, new alarm set before the old one is removed); Stop = `StopSystemAlarmIntent` in `LiveActivityIntent.swift`, which only writes the
ledger. Urgent low: the notification goes silent and the app's player stops (falls back when iOS refuses); missed readings: the notification keeps its sound. Any new path that
plans or removes the missed reading notification must plan or cancel the system alarm too. Test numbers: `tools/system_alarm_reference.py`.

Tidepool upload (`docs/tidepool.md`, xDrip+'s Tidepool uploader, no JugglucoNG counterpart, Settings → Sharing and services → Tidepool, off until signed in and switched on;
**uncompiled, never tried against Tidepool**): `xDrip/Managers/Tidepool/Tidepool.swift` (pure maths: PKCE, authorization/token/refresh requests, time formats, `TidepoolDatumBuilder`
cbg/smbg/bolus/food, `TidepoolBatcher`, `TidepoolWindow`, response parser; `TidepoolClient` over `TidepoolTransport`, `@MainActor TidepoolSyncEngine`, `TidepoolWebAuthentication`
(`ASWebAuthenticationSession`), `@MainActor TidepoolManager`) and `TidepoolSettingsView.swift`. Signs in as the **xDrip+ OAuth client** (`xdrip`, redirect `xdrip://callback/tidepool`, the owner's
decision; Advanced → Client ID / Redirect address override it), authorization code + PKCE, access token in `X-Tidepool-Session-Token`, session JSON in the Keychain (`TidepoolKeychainSessionStore`),
`invalid_grant` = signed out. One continuous data set with the `org.tidepool.deduplicator.dataset.delete.origin` deduplicator, one `origin.id` per datum (reading id, or a SHA-256 of the treatment's
Core Data object URI so an edit replaces in place). Hooked in `RootApplicationCoordinator.processNewGlucoseData` (no background timer): at most one sync per 15 min (doubled under power saving),
day-long chunks, cursor moved per finished chunk, readings overlap 3 h, treatments look back 24 h, backfill 1/7/14/30/60 days (default 14, never past 60). A 400/413/422 halves the batch, a lone
refused datum is skipped and counted; 401 refreshes once; 403/404 on the data set recreates it once. State in UserDefaults `tidepoolState` / `tidepoolDeviceId` / `tidepoolLastEmail`, excluded from backups.
Skipped on purpose: exercise, basal, notes, trends, wizard, calibrations. Unverified: that Tidepool still accepts the `xdrip` client, the `deviceManufacturers` value, the exact data set answer shapes.

Nocturne upload (`docs/nocturne.md`, xDrip+'s Nocturne uploader, no JugglucoNG counterpart, Settings → Sharing and services → Nocturne, off until signed in and switched on;
**uncompiled, never tried against a Nocturne server**): `xDrip/Managers/Nocturne/Nocturne.swift` (pure maths: address normalisation `NocturneInstance`, `NocturneTimeFormatter`, `NocturneRecordBuilder`
(glucose, calibration, bolus/carbs/basal injection/BG check/note/device-event, phone status), `NocturneEncoding` (sorted-keys JSON + SHA-256 fingerprint), `NocturneBatcher`, `NocturneWindow`, `NocturneTreatmentPlanner`,
OAuth answer parsers; `NocturneStore`, `NocturneClient` over `NocturneTransport`, `NocturneAuthenticator`, `NocturneDeviceFlow`, `@MainActor NocturneSyncEngine`, `NocturneManager`) and `NocturneSettingsView.swift`.
No SDK: the requests are built by hand from the server's v4 API (`/api/v4/.../bulk`, upsert on `dataSource` "xdrip4ios" + `syncIdentifier`, at most 1000 records). Sign-in = dynamic client registration (client id kept per
instance) + RFC 8628 device authorization (code shown on screen, approval page opened in Safari, `Origin` = instance address); session JSON in the Keychain (`NocturneKeychainSessionStore`), a definitive OAuth 4xx on refresh
= signed out, a plain-text proxy 403 or a lost connection is not. Hooked in `RootApplicationCoordinator.processNewGlucoseData` (no background timer): at most one sync per 60 s (5 min under power saving), readings
20 min behind the cursor (3 h once an hour), day-long chunks, cursor moved per finished chunk, backfill 1/3/7/14/30 days (default 14, never past 60). Treatments are compared with a **ledger** (`nocturneTreatmentLedger`: kind,
fingerprint, date, BG-check server id; window max(14 d, backfill)): changed → upsert, gone → `DELETE .../by-sync-id` (BG checks by server id, 404 = done), kind changed → delete + send, a kind switched off is never deleted.
Treatments entered by Nightscout/Nocturne (`enteredBy` "via Nightscout"/"Nightscout Loader") are never sent back; exercise, temp basal and automatic basal have no Nocturne record with a sync identifier and are skipped.
Calibrations (own switch, off) have no sync identifier at Nocturne, so they use a cursor that moves per batch and are not re-sent by "Send again". A 400/413/422 halves the batch, a lone refused record is skipped and
counted. State in UserDefaults `nocturneState` / `nocturneTreatmentLedger` / `nocturneRegistration`, excluded from backups. Test numbers: `tools/nocturne_reference.py` (Python port, zoneinfo/hashlib/urllib).
Unverified: the `/bulk` routes of calibrations, BG checks, notes, carbs and device events, `device-status/uploader` with an array, the BG-check answer's `id`, `Origin` being honoured by `URLSession`, local-network `http`.
Skipped on purpose: heart rate, steps, motion, the Android connect activity/deep link, the add/delete event queue.

LibreView upload (LibreLinkUp, `docs/libreview-upload.md`; Juggluco/Glucy `net/libreview` at 966b652; Settings → Sharing and services → LibreView, off until signed in and switched on;
**uncompiled by Xcode, never tried against LibreView or a phone**; owner's scope: Libre 2 and Libre 3 only, never another sensor's data):
`xDrip/Managers/LibreView/LibreViewUpload.swift` (pure Foundation: record numbers, history planners, request and body builders, reply parsing, `@MainActor LibreViewEngine`;
its 35 tests run with Swift on Linux) and `LibreViewManager.swift` (Keychain sign-in, state in UserDefaults `libreViewState`/`libreViewCountry` excluded from backups,
redirect-refusing transport, hook after Nocturne in `RootApplicationCoordinator.processNewGlucoseData`). Only a connected `CGMLibre2Transmitter` / `CGMLibre3Transmitter`
in master mode, and only the active `Sensor`'s readings (that filter is what keeps other sensors' data out). The sensor start is pinned at the first upload (Libre 2's age is whole minutes).
History starts when switched on. `wrongDeviceForUser` takes the account over (`SetDevice`). **Never send anything to the real server while working on it.**
Vectors: `tools/libreview_reference/run.py <Glucy clone> [ref]` (Glucy's C++ unchanged with g++).

Libre sensor activation (`docs/libre-activation.md`): `LibreSensorActivation` (plan) and
`LibreSensorActivator` (CoreNFC) at the end of `Libre/Utilities/LibreNFC.swift`, row on the Libre 2,
MiaoMiao and Bubble device screens (also while adding). DiaBLE commands: Libre 1 `A0 C2AD7521`,
Libre 2 / 2 Plus EU `A1 1B`+`PreLibre2.usefulFunction(uid, 0x1B, 0x1B6A)`. Sent only when the decrypted
FRAM header crc is valid and the state is not-yet-started; success = state re-read as starting/ready.
Gen2 (patch info byte 2 low nibble ≥ 9), US 14-day and Pro are refused (JugglucoNG uses Abbott's library
for them); Libre 3 has its own upstream setup. Never tried on a real sensor.

Libre 2 link (`CGMLibre2Transmitter`, after JugglucoNG #773 and 3e7789f9e): a connected link without a
complete frame for 150 s is hung up and reconnected 5 s later (an immediate reconnect after the app's
own hangup is never logged in); every link ends with a `Libre 2 link ended:` trace line
(`Libre2LinkSummary`: reason, duration, frames, last frame age).

Libre 2 connection and sensor status (`docs/libre2-connection-and-status.md`; **uncompiled, never tried on a phone or a sensor**): **a user's scan is NFC first**
(`Libre2NFCScanGate`, end of `CGMLibre2Transmitter.swift`): a new transmitter with a stored address would otherwise connect by itself before the scan (hook
`connectsToStoredPeripheralOnPowerOn`), and the NFC session waits for Core Bluetooth's first state (permission prompt of a first use). LibreNFC retries FRAM reads and
enable streaming, reconnecting the tag (a single `Tag connection lost` used to fail the scan). Never touch Bluetooth for Libre 2 while the gate holds it back. The base class calls `restartScanning()`
(default `startScanning()`) where it starts over by itself, because the Libre 2's `startScanning()` is the user's NFC scan and after a timed-out connect it left the transmitter
idle with the screen on "Connecting..."; the Libre 2 overrides it with `connectWithoutNFC` = `requestConnectionToStoredPeripheral()` (pending connect, works in the
background) or, for a sensor that never connected, a scan. Never mix a scan and a pending connect (a scan hit on a `.connecting` peripheral is treated as connected).
`refreshConnectionIfNeeded` runs on app foreground and when the device screen opens (at most once a minute).
**The log-confirmed cause of a long "Connecting..." (owner's traces, 10 Dec 2026) was a replaced sensor on the same entry**: the entry kept the old sensor's Bluetooth name and iOS peripheral
identifier, the pending connect could only reach the dead sensor, and the base class ignores every other peripheral while an address is stored. Background reconnects themselves worked (119 of 119).
Now `Libre2SensorIdentity` compares the stored name (`storedBluetoothName`) with the NFC scan's expected name; on a difference `startBLEScanning` runs `lookForReplacementSensor` (drop identity, scan by name,
foreground only: the sensor needs ~16 s to advertise) and `BluetoothPeripheralManager.adoptReplacementLibre2Identity` stores the new address and name in the same entry on connect. The post-scan message says to keep the
screen open. Numbers: `tools/libre2_sensor_identity_reference.py`. Not handled: a known sensor under a new iOS identifier. The device screen has a Sensor status row and a Last link problem row:
`Libre2SensorHealth`/`Libre2FrameOutcome`/`Libre2SensorStatus`/`Libre2DeviceStatus` at the end of `Libre2BLEUtilities.swift` (JugglucoNG error episode rules, vectors from
`tools/libre2_sensor_health_reference.py`); a sustained error is a temporary sensor health issue (never terminal), a valid reading recovers it.

Statistics → CGM data: "Time in ranges by time of day" (JugglucoNG `StatsRangeFlow` + day-part strip):
`GlucoseReportAnalytics.hourlyRanges` (24 × five bands, `GlucoseReportHourRanges`), blocks
`GlucoseReportDayPart` combine by hour mask, none = whole day. "Patterns" (fork extension, `GlucoseReportInsights`): low (< 70)
and very high (> 250) episodes starting in the same two hours on ≥ 3 days, and the mean rise after
breakfast / lunch / dinner (peak within 3 h − reading at the meal, ≥ 3 meals).

Automatic backup (`AutomaticBackup` in `Utilities/Backup/BackupService.swift`, JugglucoNG
`ScheduledBackupPolicy`; Settings → Data management toggle, off by default): at most once per 20 h on
launch (+60 s) or foreground, settings + readings + treatments without accounts to
Documents/Automatic backups (visible in Files), kept 7 days / 4 ISO weeks / 6 months, notification when
it shrinks below half of the previous one.

Settings root (`SettingsView.swift`, `docs/user-guide/features.md` "The Settings screen"; **uncompiled, never seen on a phone**): one screen
of cards (`SettingsRootView`), one row per `SettingsRootGroup` (order in `SettingsRootGroup.cards`), each opening a screen with that group's
`SettingsRootSection`s (`SettingsListFactory.makeGroupSections`; `makeRootSections` builds only the rows, and `SettingsRow.subtitle` is drawn
only there). View models are created when a group screen opens, so a check that must run when Settings opens belongs in `makeRootSections`
(`validateStoredFollowerSource`). A new section goes into a group's `sections`, a new root row into `SettingsRootGroup` and `cards`
(`SettingsRootTests` checks that every section has exactly one group). Group screen titles are shortened where a large title would be cut off.
Settings search (`SettingsSearchIndex` in `SettingsView.swift`, JugglucoNG 726ad73a8): `.searchable` on the
root; the index walks rows that open a child `SettingsScreen` (depth 5) when a search starts, and a
result pushes the screen chain (`SettingsActionPresenter.show(settingsScreens:)`). Rows inside custom
SwiftUI screens (e.g. `.custom` NavigationLinks) are found only as far as their parent screen.

Settings pages are drawn by the kit in `SettingsSharedUtilities.swift`, not by views of their own: `SettingsRow.subtitle` (one sentence on
what the row does), `.segments`, `.selectionCard`, `.status`, `.buttons`, `.tiles`, and `.interactive` for own content that runs row
actions. A shortcut to a setting that has its own place sets `isSearchable = false`; names inside a drawn row go in `searchTerms`.
`SettingsScreen.searchPrompt` gives a screen its own search field. Help is `HelpOverview`; the last day is `ActivityDigest`
(`TroubleshootingLogView.swift`), built only from the log's entries: a new `TroubleshootingLogKind` must be placed in `ActivityDigest.Builder.add`.
New texts go under `settingsPage.`, `activity.`, `types.` (AlertTypesSettingsView) and `adjustment.` (HomeView) in en and uk.

Settings shown for the sensor (`SettingsRelevance`, end of `DataFlowPolicy.swift`; idea from Glucy's settings screen; **uncompiled, never tried on a phone**):
a new sensor- or source-specific setting goes through it. A setting shows while it applies or once it is set up (so it can be turned off), and Show Advanced
shows everything. `cgmTransmitterType` is stale in follower mode: use `sensor`. Hidden rows stay in the model with `isVisible = false` (tests list row ids);
grouped parent rows use `isRelevant`, evaluated at every reload. Alarms that cannot fire are left out of the alarm list and Snooze (`AlertKind.settingsAlertKinds`).

Quick treatment logging (`AppShortcuts.swift`): `LogCarbsIntent` / `LogInsulinIntent` (Siri, Shortcuts,
Action button; unlocked phone only) save a `TreatmentEntry` like the editor (`QuickTreatmentLog`, app's store
when running, else `CoreDataManager.create`) and request a Nightscout sync. Strings in `Localizable.strings`.
Every intent that saves insulin asks first (`requestConfirmation(result:confirmationActionName:)`, the form iOS 17 has; a no throws, so nothing is saved).

iCan (Sinocare) i3/i6 CGM (`docs/ican.md`, JugglucoNG `drivers/icanhealth`; **uncompiled, never tried on a real sensor**):
`xDrip/BluetoothTransmitter/CGM/ICan/ICanProtocol.swift` (pure maths: key families, AES-128-CBC frames, F3/F4/F6 handshake, live
frames, RACP/SN history, timeline; vectors in `ICanProtocolTests` come from a Python port and JugglucoNG's captured frames) and
`CGMICanTransmitter.swift` (connection; `ICanDeviceStore` keeps per-address state in UserDefaults, cleared with the peripheral).
Own Core Data entity `ICan` (model `xdrip v39 iCan` = v38 + entity, only a link to `BLEPeripheral`), `BluetoothPeripheralType.iCanType`,
`CGMTransmitterType.iCan` (own switch cases everywhere; readings from the sensor's own algorithm, see "Calibration of direct sensors"). Foreground scan with
no service filter, every name that looks like an iCan sensor goes into the add screen's list of nearby sensors (picker, see "Sensor
discovery list" below). A status read that says idle is no "sensor not started" while the counter runs (`ICanLauncherPolicy`), and a live
frame's launcher byte corrects the stored state. Skipped on purpose: vendor cloud and
provisioning, native-library rebuild, finger calibration (CE), battery, original-history import (read only for the skin temperature),
direct 16-bit encoding, ENDED 28-day cap, `0x1A`/`F2`/`F7` writes. JugglucoNG's hyphenated `h6-14/15/7` checks never
match and are ported as they are.
iCan history (Glucy `777bbc43a`, 2026-12-30; Linux tests and a simulation only): `ICanHistoryLedger` (in `ICanDeviceState.history`) is the
account of delivered sequences. The last 24 h come first (readings before `lowest`, holes, the tail after `newest`, `floor`), then the rest of
the session from its first reading (`older`; Glucy asks all at once). Per-slot backoff `slotRetryDelay`, recent holes first. Never go back to
"newest sequence only": that lost history behind live frames, on reconnects and on cut transfers. Modern F1 command only at ATT MTU >= 247;
refusal -> legacy -> one tail retry -> 60 min pause, but a refused request reaching back before the window only makes the older part wait.
Holes older than the window that an answered request did not bring are forgotten. 4 min idle / 15 min max retires history for that link; a
reaching-back transfer is delivered in pieces of 240; history times snap to the delivered phase (`onCoveredPhase`, < 90 s), else xDrip drops
them as duplicates (150 s rule). `RootApplicationCoordinator` skips iCan backfill that repeats an earlier sensor entry's reading (sensor added
again) and writes the Troubleshooting log only for readings of the last 24 h (every transmitter). Kotlin vectors:
`tools/ican_history_reference/run.py <Glucy clone> <ref>`, ledger numbers: `ledger.py`.
iCan skin temperature (`ICanTemperaturePolicy`, Glucy `maybeRequestTemperatureHistory`, display only): the original records of the last
30 min, asked 10-20 s after a live frame, at most every 15 min, modern command only, never while glucose history runs (and a glucose
request waits for it); refusal or no answer (8 s) pauses it 6 h, no answer also retires history for that link. Values go to
`SibionicsSkinTemperatureStore` (`sample(date:celsius:)`, the same as the AiDex branch's).

AiDex X / LinX CGM (`docs/aidex.md`, JugglucoNG `drivers/aidex`; **uncompiled, never tried on a real sensor**):
`xDrip/BluetoothTransmitter/CGM/AiDex/AiDexProtocol.swift` (pure: serial-derived MD5 secret/IV, AES-128-CFB, CRC-8/MAXIM and CRC-16, F001/F002/F003
key exchange, command builder, live/history parsers, `AiDexHistoryMerge`, key-exchange / streaming / history policies; vectors in `AiDexProtocolTests`
come from the unchanged Kotlin run on the JVM, cross-checked in Python) and `CGMAiDexTransmitter.swift` (connection; `AiDexDeviceStore` per-address state
in UserDefaults, `AiDexPairKeyStore` the PAIR key in the Keychain; both cleared with the peripheral). Own Core Data entity `AiDex` (model `xdrip v40 AiDex` =
v39 iCan + entity, only a link to `BLEPeripheral`), `BluetoothPeripheralType.aiDexType`, `CGMTransmitterType.aiDex` (`FactoryValueXDripCalibrator`, see "Calibration of direct sensors", the sensor's own
factory-calibrated values, 1-minute readings). iOS has no bond-state API: "paired here" = a stored key, pairing happens on the first `F001` access, and the
`F001` values bypass `super` (the base class traces every received value). F-series sensors (`AiDEX F-…`, cloud-provisioned keys) are refused with a clear
link problem. **Manufacturer functions** (Glucy 777bbc43a, device screen, uncompiled, never tried): "Calibrate in the sensor" (off by default; then
`NoCalibrator`, the fingerstick goes to the sensor as `0x25` next to a live frame at most 90 s old, within 5 minutes, locked on once the sensor may hold a value;
`AiDexCalibrationPolicy`, statuses `.completed` / `.failed` in Sensor management; meter readings are never written) and "Reset sensor" (CLEAR_STORAGE `0xF3`,
firmware < 1.8.3, `AiDexResetPolicy`: 12 s quiet, reconnect after 5 s, forced activation when the start predates the reset, post-reset history quarantine,
fresh PAIR key with the saved one as fallback). Skipped on purpose: `AiDexCnCloudClient` (China cloud key endpoint, spoofed `X-Forwarded-For`; never port it), default-parameter provisioning,
the wear-profile catalogue beyond each model's rated days, broadcast scan / `0x11` parser and BLE continuity sync, reading the calibration records back / BloodControl, Adaptive V2,
unpair (`DELETE_BOND`), PAIR key backup. History covers the whole session (rows reach xDrip a day at a time; the stored
0x24 cursor waits for them). A re-added sensor sends it all again, so `RootApplicationCoordinator` drops AiDex history rows that another `Sensor`
entry stored (`GlucoseData.repeatsStoredHistory`).

Anytime / Yuwell CGM (`docs/anytime.md`, JugglucoNG `drivers/anytime`; **uncompiled, never tried on a real sensor**):
`xDrip/BluetoothTransmitter/CGM/Anytime/AnytimeProtocol.swift` (pure: frame builders/parsers, CT5 cipher, sensor code `AnytimeQr`, family table and
profiles), `AnytimeSession.swift` (connect/session retry, history gap arithmetic, caught-up cooldown, CT5 live clock and learned current scale,
calibration policy, trend estimator), `AnytimeAlgorithm.swift` (CT2 CT-14 model, CT4 MK4 `AnytimeCalibrator`, CT5 computed by the transmitter; float
arithmetic kept in `Float`, tests compare bit patterns; vectors in `AnytimeProtocolTests`/`AnytimeSessionTests`/`AnytimeAlgorithmTests` come from the unchanged
Kotlin run on the JVM) and `CGMAnytimeTransmitter.swift` (connection, one write slot with priorities, CT2/CT4/CT5 handshakes, history engine, CT5 gap repair
persisted; `AnytimeDeviceStore` per-address state in UserDefaults, `AnytimeCt5SecretStore` the CT5 cipher key in the Keychain, `AnytimeConfiguration`; all cleared
with the peripheral). CT2 gap pulls follow JugglucoNG a6aa5976c / 90b96002b / 06b4d0b8c (`AnytimeHistoryPolicy.ct2EndOfHistoryAction`, `isCt2PullRecordForActiveRequest`,
`shouldStartGapRepair`): the `0xFFFF` sentinel names no id, so in a gap pass it skips only the asked id; after a timed-out pull on the link it pauses the pass until the next
connection; the pending CT2/CT4 gap survives reconnects (memory only). Own Core Data entity `Anytime` (model `xdrip v41 Anytime` = v40 AiDex + entity, only a link to `BLEPeripheral`), `BluetoothPeripheralType.anytimeType`,
`CGMTransmitterType.anytime` (`FactoryValueXDripCalibrator`, 3-minute readings, warm-up held back by the driver itself, `sensorWarmupDurationInMinutes()` 0). Families by BLE name: CT2
(`SN04…`, legacy `FFF0`), CT4 (`SN72…SN90`), CT5 (`Anytime…`, encrypted); **CT2.5, every CT3 family and unknown names are refused** with a link problem (their glucose is
JugglucoNG's `AnytimeNativeAlgorithm`, a decompiled vendor kernel, not ported). The CT5 "estimate from current after the rated life" (JugglucoNG `AnytimeCt5RawScale`) is
an opt-in toggle, off by default, because the estimates look like ordinary readings (`AnytimeConfiguration.ct5EstimatesFromCurrent`). iOS has no bond-state API: "bound" is
the transmitter's own answer. CT5 identity frames (`0x30/0x31/0x38/0x3F`) bypass `super.didUpdateValueFor`. The CT4 box code can be typed or scanned
(`AnytimeQr.checkSensorCode` = JugglucoNG's setup wizard; add screen section, held until a sensor is picked, or device screen; `AnytimeDeviceState.qrEnteredAtMs`; it sets
MK4 `K0` for later records and the voltage mode of an unbound handshake, is never written to the transmitter, and is dropped on a new session entered before the old
session's last reading; scanner is the shared `SensorLabelScannerView` + `SensorLabelScanRequest`, also used by Sibionics). CT5 only, second section of the device screen (Glucy
`pushReferenceBg` / `resetSensor`): "Calibrate in the transmitter" (off by default; `calibratesInSensor` makes `getCalibrator` pick `NoCalibrator` and meter readings are never
written; gates `AnytimeSensorCalibration.refusal`; status through `transmitterCalibrationStatus()` with `.completed`/`.failed`, the same cases as the AiDex branch; locked once the
value may be in the transmitter, until a new session) and "Restart sensor" (`AnytimeCt5EndCycle`, then erase the session and CT5 secrets, reconnect after 15 s; handshake
answers are ignored while it runs). Never tried. Skipped on purpose: CT2/CT4 transmitter calibration and reset/unbind (Glucy offers a restart for CT5 only), CT5 credential export, `tryCt4HandshakeFallback`, the Room import buffer, the older-history
background pass, the persisted interrupted-backfill record of CT2/CT4, periodic telemetry for CT2/CT5.

MQ / Glutec CGM (`docs/mq.md`, JugglucoNG `drivers/mq`; **uncompiled, never tried on a real sensor**):
`xDrip/BluetoothTransmitter/CGM/MQ/MQProtocol.swift` (pure: Nordic UART layout, `5A A5 CMD LEN payload CRC` frames, CRC16-Modbus with inbound mismatches accepted, 6-byte
record parser, captured acknowledgements `MQAckFrames`, `MQResetCommand`, `MQVendorIdentity`, `MQProfile`, name prefixes), `MQAlgorithm.swift` (vendor current → mmol/L
algorithm, K/B truncated to two decimals, `Float` storage recovered through its decimal text, `MQBootstrapSeed` first reference), `MQSession.swift` (`MQSessionTracker`,
burst buffer, session timing/restore/link policies, `MQConfiguration`, `MQInputText`) and `CGMMQTransmitter.swift` (connection; `MQDeviceStore` per-address state and
`MQConfigurationStore` user inputs in UserDefaults, both cleared with the peripheral; no Keychain item, the link is not encrypted; vectors in `MQProtocolTests`/
`MQAlgorithmTests`/`MQSessionTests` come from the unchanged Kotlin run on the JVM, cross-checked in Python). Own Core Data entity `MQ` (model `xdrip v42 MQ` = v41 Anytime +
entity, only a link to `BLEPeripheral`), `BluetoothPeripheralType.mqType`, `CGMTransmitterType.mq` (`NoCalibrator`, `overruleIsWebOOPEnabled()` true so xDrip's calibration
button reaches `calibrate(calibration:)`; 3-minute readings, rated life 16 days, `sensorWarmupDurationInMinutes()` 0). **The vendor cloud is not ported** (`MQCloudClient`,
`MQCloudRecovery`, `MQCloudWorkQueue`, `MQFollowerManager`, `MQBootstrapClient`; no network call to the vendor), so the factory sensitivity, algorithm version, packages and
multiplier are not available: **no value is shown until the user types the sensitivity and its scale (used from packet 19; an unknown scale withholds the seed) or enters a
fingerstick (after packet 8)**, never a guessed slope. Defaults are JugglucoNG's built-ins (version 0, 720, 1.1) while its traces showed 1, 720, 1.0. A changed input bumps
`MQConfiguration.revision` and discards K/B at the next burst or calibration. The session is announced with `newSensorDetected` before the first value (calibration needs an
active sensor); `newSensorDetected` always replaces the active sensor, so call it once per session. A fingerstick on a packet that already has a value is a duplicate timestamp
for xDrip until the next packet. Accuracy was never compared with a reference (JugglucoNG records an unexplained excursion and vendor K/B adjustments it did not port); the
battery byte is raw, not a percentage. Pure cloud timing/restore policies are ported and tested but unused. Skipped on purpose: the cloud, learned CRC variant, frame
reassembly across notifications, source journal/replay, `protocolType` from the server (reset uses the observed Protocol02 marker only), native mirror, battery percentage, a
history beyond what the transmitter replays.

Ottai / Syai CGM (`docs/ottai.md`, JugglucoNG `drivers/ottai`; **uncompiled, never tried on a real sensor**):
`xDrip/BluetoothTransmitter/CGM/Ottai/OttaiProtocol.swift` (pure: BLE layout 180A/181F/E06E1D43, "BLE Auth V2" secp256r1 ECDH + SHA-256 signatures, AES-ECB zero-padded
payloads, 8/9-byte record parser, RPN glucose expression `OttaiFormula`, `OttaiOutputFilter`, `OttaiMaterials` portable JSON), `OttaiSession.swift` (`OttaiTiming`,
stream clock `OttaiArrivalStartCorrection`, `OttaiPipeline`, history window/chain, `OttaiCgmInfo`) and `CGMOttaiTransmitter.swift` (connection; `OttaiDeviceStore`
per-address state and the rejected-address list in UserDefaults, `OttaiMaterialsStore` the keys in the Keychain, one item per address plus a "pending" item the add
screen fills, adopted by the first sensor whose signature matches; all cleared with the peripheral; vectors in `OttaiProtocolTests`/`OttaiFormulaTests`/`OttaiSessionTests`
come from the unchanged Kotlin run on the JVM). Own Core Data entity `Ottai` (model `xdrip v43 Ottai` = v42 MQ + entity, only a link to `BLEPeripheral`),
`BluetoothPeripheralType.ottaiType`, `CGMTransmitterType.ottai` (`FactoryValueXDripCalibrator`, 1-minute readings, `sensorWarmupDurationInMinutes()` 0, the pipeline withholds the first
10 minutes). Cold sensors (Glucy 5961c59cf): no temperature floor (only above 45 °C is refused); a record below 15 °C is believed only from a frame shown to be cut at its record width
(`OttaiPipeline.framingShown`), else neither stored nor settled and, for a notification, polled again in 5 s; warm-up is counter < 10; one pipeline per driver (`beginSession` per link).
Phone clock steps (Glucy b37198219+): `OttaiClockStep`/`OttaiClockStepReanchor` (offset = wall − `CLOCK_MONOTONIC_RAW`), a persisted anchor is first checked against live records (fork addition),
history deferred meanwhile is refetched (`OttaiFrameResult.refetch`), only fresh live records are delivered; tests `OttaiClockStepTests`, `OttaiClockStepPipelineTests`.
Stale session key (Glucy bf5738a38): `OttaiSessionKeyMonitor` holds live counters that do not follow; three in a row drop the link and re-sign after 2/30/120/300 s (`CBConnectPeripheralOptionStartDelayKey`), and only coherent ceiling drops distrust the ceiling. **The six authentication keys and the per-sensor glucose coefficients exist only in the vendor cloud** (account that owns the sensor), so the driver never
contacts it and **shows a sensor as unsupported until the user imports the material** (JugglucoNG's portable JSON v1 from the clipboard, device screen or add screen);
nothing is guessed. Never port the cloud client (`OttaiCloudClient` sends spoofed forwarded-IP headers), `OttaiNetSecurity`, `OttaiRegionalTransport` or the phone-number login. A first signature that does
not match the material rejects the peripheral for good (address kept in `OttaiDeviceStore.rejectedAddresses`, max 20; importing other material forgives it); the manager
still creates a Core Data peripheral for it before the handshake (accepted). iOS has no MAC (the 12-digit sensor id comes from the material), no bond-state API, no way to tell a
read from a notification of `2AA7` (reads in flight counter), and a 185-byte MTU against Android's 247 (history frames may arrive truncated: the largest untested risk). The
transmitter owns its copy of the state: the screen calls `sensorMaterialsDidChange(removed:)` instead of writing the store. Skipped on purpose: the cloud, firmware/OTA,
the NFC wake reminder, ended-sensor history, Room diff / persistent hole ledger,
provisional start from the CGM info, CN V3 server-mediated active authentication, native mirror, fingerstick calibration, battery.
**Activation** (Glucy 777bbc43a, device screen, **irreversible**, uncompiled, never tried): only on the person's confirmed request (`activateSensor`), kept in memory, dropped after 10 min
(`OttaiActivation`), rediscovery, then time → encrypted lifetime (`activationLifetimeCandidatesMs`, a refusal re-signs and offers the next shorter) → retain time (`retainTimeMs`, else 48 h) to
`84C5B711…` → encrypted `0x03`; command status read until 3; a link lost while writing fails it (never retried alone); writes nothing without the needed characteristics. **Wake with NFC**
(`OttaiNfcWake`, CN/Syai sensors) only opens the field. Not ported: ended-sensor reactivation, Syai cloud binding, the woken-sensor rescan.

Sensor accuracy against fingersticks (`docs/sensor-accuracy.md`, xDrip+ `Accuracy.java` / `BloodTest.evaluateAccuracy`, no setting; **uncompiled, never tried on a phone**):
Statistics → CGM data card from `StatisticsManager.makeSensorAccuracy` (`BgCheck` treatments vs the displayed reading 10 min later, nearest within 5 min, derived on every load,
nothing stored per check). Maths at the end of `ReportModels.swift` (`SensorAccuracyEngine`: MARD, mean difference, bias, 15/15 and 20/20 with 100 mg/dL as the absolute/relative switch,
xDrip+'s 90 % bias ratio as tendency); `GlucoseReportAnalytics.sensorAccuracy`. A check that is also a calibration (within 10 min, ≤ 2 mg/dL apart) is left out: the sensor was adjusted to it.
A reading does not say which model made it, so `RootApplicationCoordinator.recordSensorAccuracyLabel` keeps the source, `Sibionics2GlucoseModel` and calibration mode per `Sensor.id`
(`SensorAccuracyLabelStore`, UserDefaults); a model change replays the history, so a sensor is shown under its current model only. Tests: end of `GMIStatisticsTests.swift`, numbers from
`tools/sensor_accuracy_reference.py`. Not in the PDF report or a status line; xDrip+'s side-by-side algorithm evaluation is not ported.
Advanced glucose metrics (`docs/advanced-glucose-metrics.md`, JugglucoNG `ui/stats/StatsAnalytics.kt` + `StatsViewModel.kt`, no setting; **uncompiled, never tried on a phone**): Statistics → CGM data, cards below the
summary (`StatisticsAdvancedMetricsView` in `StatisticsView.swift`, phone `StatisticsCGMDataPage`, iPad `ipadContent`): comparison with the period before (7/30/60/90 days only; needs ≥ 24 readings now and ≥ 60 % of that count before),
GRI (`3.0 VLow% + 2.4 Low% + 1.6 VHigh% + 0.8 High%`, zones A-E per 20), LBGI/HBGI, median + IQR, GVI, PGS, MAGE, MODD, dawn rise, best in-range streak. Pure maths = `GlucoseAdvancedAnalytics` at the end of `ReportModels.swift`
(`GlucoseReportAnalytics.advancedMetrics`, filled by `StatisticsManager.makeAdvancedMetrics`; the previous period is fetched with `fetchSamples` directly, **never through `cachedSamples`**, which would replace the one-window cache of the
current period). **Owner decisions/deviations**: GRI on the fixed consensus bands 54/70/180/250 (owner chose them on a decision card, JugglucoNG uses the user's own bands), exactly 250 mg/dL is high (JugglucoNG: very high),
comparison up to 90 days (JugglucoNG 30), doubles for floats, PGS trend not shown (JugglucoNG's sign reads backwards). Not ported: weekday stats and user-ordered cards (`StatsLayout.kt`), PDF report. Strings `common_statistics_*` (abbreviations are literals).
Tests `AdvancedGlucoseMetricsTests` (end of `GMIStatisticsTests.swift`): numbers from the unchanged Kotlin on the JVM (`tools/advanced_metrics_reference/run.py <JugglucoNG clone> [zone]`, run for UTC and Europe/Kyiv) cross-checked by
`reference.py` (Python port of the Swift code, 0 mismatches); series are integer-only (`datasets.py`) so Swift regenerates them exactly.

## Nightscout "Send history again" (xDrip+ NightscoutBackfillActivity)

Settings → Sharing and services → Nightscout → Upload options → Send History Again (`docs/nightscout-backfill.md`; **uncompiled, never tried against a real server**).
The person picks a start date (default one day back, at most the 365-day retention) and the stored readings, calibrations (`cal` + `mbg`) and
this phone's own treatments are sent again. Everything is at the end of `NightscoutSyncManager.swift`: `NightscoutBackfill` (pure helpers:
spacing `thin`, `chunks`, `treatmentPlan`), `NightscoutBackfillEngine` (`@MainActor`, closure-based `NightscoutBackfillDependencies`, so tests
run it without Core Data or a server), `NightscoutBackfillCenter` (singleton the screen talks to; the manager attaches itself in
`registerNightscoutBackfill()`) and an extension of the manager that supplies the real fetches and uploads; the screen `NightscoutBackfillView`
is at the end of `SettingsViewNightscoutSettingsViewModel.swift`, strings `nightscoutBackfill.*` in `SettingsViews.strings`. Nightscout upserts an
entry by `sysTime` + `type` and a treatment by `_id`, so a second send replaces and never duplicates; entries go without `_id`. Readings are
walked in windows of 300 after a persisted cursor (`BgReadingsAccessor.getBgReadingsOldestFirst`), spacing follows "Upload Every Reading", the
regular upload's cursor is untouched; the progress (UserDefaults `nightscoutBackfillProgress`, excluded from backups) lets a failed, stopped or
killed run continue (`resumeInterruptedRun` on app active, same Nightscout site only). Treatments downloaded from Nightscout (event type set,
except notes and basal injections) are never put back, a PUT would replace them with a poorer record. Test numbers: `tools/nightscout_backfill_reference.py`.
## Dexcom G6 session restart

Optional, **off-label** "Restart session ahead of its end" on the Dexcom G6 device screen (`docs/dexcom-g6-session-restart.md`, xDrip+
`Ob1G5StateMachine.restartSensorWithTimeTravel`, THIRD_PARTY_NOTICES.md; **uncompiled, never tried on a transmitter**). Off for every transmitter
until the user turns it on (confirmation alert); setting per transmitter id in UserDefaults `DexcomG6PreemptiveRestartStore` (prefix
`dexcomG6PreemptiveRestart.`, excluded from backups in `BackupService.isPortableSetting`, cleared in `deleteBluetoothPeripheral`). No Core Data change and
no new Swift file (everything sits in `DexcomTransmitterTimeRxMessage.swift`, `CGMG5Transmitter.swift` and `BluetoothPeripheralDetailState.swift`; tests are
`DexcomG6PreemptiveRestartTests` at the end of `CGMG5SensorSessionDetectionTests.swift`, numbers from `tools/dexcom_g6_restart_reference.py`).
- Pure parts in `DexcomTransmitterTimeRxMessage.swift`: `DexcomG6PreemptiveRestart` (constants and the firmware gate, `isDue`: session older than 9 d and
  younger than 30 d), `DexcomG6PreemptiveRestartRecord` (persisted stage machine stop → start → answered, `nextAction`, lost-link resend, at most 3 start
  commands, one refused-start retry at the present time, 3 h lifetime, `rebinding`), `DexcomG6PreemptiveRestartStore`. The start command is
  `DexcomSessionStartTxMessage(startDate:transmitterTime:)` (11 bytes, no sensor code), the stop is the existing `DexcomSessionStopTxMessage`.
- `CGMG5Transmitter`: requested from `processTransmitterTimeRxMessage` (setting on, firmware in `capableFirmwareVersions`, session of the active
  sensor, nothing pending, ≥ 6 h since the last request), driven by `fireflyMessageFlow` (`continuePreemptiveRestart`, one command per answer). The start
  answer is **not** a user's sensor start (it never reaches `sensorSessionStartResultReceived`), and a `.SessionStopped` status while the restart's stop
  is in effect does not call `sensorStopDetected` (it would stop the xDrip sensor).
- **The restart must not look like a new sensor**: the new session counter is bound to the running xDrip sensor by writing a new
  `DexcomSensorSessionIdentity` (`adoptPreemptiveRestartIfConfirmed`, counter within ±120 s of the clock value sent). Anything else is left to the normal
  new-session handling. A user's start/stop of the sensor drops a pending request; switching the setting off does not (a half-done restart must finish).
- G6 only, extended time travel (3 d 2 h) only for firmware 1.6.5.25, and `maxSensorAgeInDays()` reuses the Anubis override while the restart is on.
## Reminders, treatment dictation and sensor site log

Custom reminders (`docs/custom-reminders.md`, xDrip+ `models/Reminder.java` + `Reminders.java`, Settings → Alerts and notifications → Reminders; **uncompiled, never tried on a phone**):
`xDrip/Managers/Reminders/CustomReminders.swift` (`CustomReminder` + the xDrip+ schedule rules, `CustomReminderPlanner` turns the list into the notifications that will be delivered,
`CustomReminderStore` JSON in UserDefaults `customReminders`/`customReminderSettings`, `CustomReminderScheduler` replaces every pending `customReminder.`-prefixed notification with the plan)
and `xDrip/SwiftUIViews/Settings/CustomRemindersView.swift`. iOS has no timer for a suspended app, so xDrip+'s "alert again every 10 min x alerts" becomes follow-ups scheduled in advance (10, 30, 60,
100, 150 min) for a reminder that needs an answer; Done / Snooze are notification actions handled in `RootApplicationCoordinator.didReceive`; `refresh` runs on foreground and after every change; at most 40 pending
(iOS keeps 64 per app). Weekdays/weekends (stored but unused in xDrip+) are implemented as day skipping. "Mark on chart" queues a `.Note` treatment "Reminder: title" written the next time the app runs. Python port for the test numbers:
`tools/custom_reminders_reference.py` (UTC, now = 1796731200).

Morning summary of the night (fork feature, `docs/custom-reminders.md`, second row of Reminders; off by default; **uncompiled, never tried on a phone**): `MorningSummaryPlanner` (pure: night window, figures, text) and
`@MainActor MorningSummaryScheduler` at the end of `CustomReminders.swift`, `MorningSummaryView` in `CustomRemindersView.swift`, settings JSON in UserDefaults `morningSummarySettings` (backed up). The silent notification
`morningSummary.night` is scheduled for the send time and replaced at every new reading (both paths in `RootApplicationCoordinator`), never by a timer, so it also arrives when readings stop. Range = the Statistics TIR type, at least 1 h of
readings. Test numbers: `tools/morning_summary_reference.py` (`MorningSummaryTests` at the end of `CustomRemindersTests.swift`).

Treatment dictation (`docs/treatment-dictation.md`, Treatments tab microphone button + `LogTreatmentFromTextIntent` in AppShortcuts.swift; **uncompiled, never tried with dictation or Siri**):
`xDrip/SwiftUIViews/Treatments/TreatmentDictation.swift`. One sentence ("30 g carbs and 4 units insulin at 14:30", English and Ukrainian) → carbs / insulin / exercise / glucose check / note entries. Uses the keyboard's own dictation (no speech permission).
The parser never guesses: a number without a unit or keyword, one that two words claim ("bolus for 30 carbs") or two around one keyword ("30 insulin 4") goes to `unrecognised`; the intent refuses it, the sheet asks what it is and blocks saving until then (`TreatmentDictationDraft`, a choice holds only while the text up to its number is the same). The field colours words with views behind the letters (`HighlightingTextView`), never with text attributes, which could end a dictation; every entry is checked against the editor's limits (`TreatmentDictationValidator`, carbs/insulin reuse `QuickTreatmentLog` ranges).
`TreatmentDictationSaver` writes plain `TreatmentEntry` rows like the editor (glucose stored as mg/dL, rounded as the editor rounds). Insulin words, units and number words without an amount are `mentions` / `withoutAmount`: told, never blocking. Python port for the test numbers: `tools/treatment_dictation_reference.py` (change both together).

Sensor site log (`docs/sensor-site-log.md`, Sensor management → Sensor site; xDrip+ `NewSensorLocation`): `xDrip/SwiftUIViews/Sensor/SensorSiteLog.swift`, one entry per sensor start date in UserDefaults `sensorSiteLog` (newest 30),
local only, records and never advises where the next sensor should go.

Sensor history (`docs/sensor-history.md`, Sensor management → Sensor history; fork feature, **uncompiled, never tried on a phone**): second half of `SensorSiteLog.swift`.
`SensorHistoryBuilder` (pure) / `SensorHistoryLoader` over Core Data `Sensor` rows: worked time to the last reading, `SensorAccuracyEngine` accuracy, site, source.
Cleanup removes old readings and checks, so `SensorHistoryStore` (Application Support/`sensor-history.json`) keeps each sensor's compared pairs and last reading;
`HouseKeeper` runs the loader before deleting. Test numbers: `tools/sensor_history_reference.py`.

## JSON address follower (Glucy "API source")

Data source "JSON Address" (`FollowerDataSourceType.jsonURL`, raw 7; `docs/user-guide/features.md#json-address-follower`; **uncompiled, never
tried against a server**). Everything is at the end of `FollowerBgReading.swift` (no new file): `JsonFollowerParser` (pure port of Glucy's
`parseOutboundJson` and GlucoWatch text), `JsonFollowerSettings` (URL + headers in the Keychain, service `<app>.jsonfollower`, never in backups or
logs; `remember` keeps the host and a SHA-256 prefix in UserDefaults for Home and the post-processing context) and `JsonFollowManager` (GET every
30 s to 5 min, calendar follower structure: timer unless heartbeat keep-alive, keep-alive source `.jsonAddress`, last 24 h newest first to
`followerInfoReceived`; a settings change bumps `jsonFollowerRevision`). The sender's IOB/COB go to `ExperimentalRemoteIobStore.jsonFollower`
(Home only, no local treatments, 15 minutes, never watch or widgets). Test vectors in `JsonFollowerTests` (end of `FollowerSettingsTests.swift`) come from
the unchanged Kotlin on the JVM (`tools/json_follower_reference/run.py <Glucy clone> HEAD`). Deviations from Glucy: only http/https, IOB time
read like reading times, sorted keys when texts are collected, COB alone not shown, only the last 24 h, journal entries not imported, no
Telegram or VK presets.

## Nightscout API v3 (follower)

Settings → Sharing and services → Nightscout → Connection → "Use API v3" (`nightscoutFollowerUseApiV3`, off; follower with Nightscout as source only,
`NightscoutFollowerV3.isActive`; `docs/nightscout-api-v3.md`; JugglucoNG `NightscoutFollowerV3.kt`; **uncompiled, never tried on a real server**).
`NightscoutFollowerV3` (end of `Endpoint+Nightscout.swift`) holds the pure parts (query shapes, envelope, server message, bearer token cache, `Authorization`).
Live glucose (`NightscoutFollowManager.downloadLatestEntriesWithApiV3`), the history import and gap fill (`NightscoutImportService`, `usesApiV3`) and the
devicestatus/profile GETs of `NightscoutSyncManager.nightscoutRequest` use it; the treatment sync, every upload and the status page stay on v1 (they need the v1
`_id`). The access token is exchanged for a bearer JWT (cache keyed by server + token, one retry on 401); API v3 does not accept the API secret. Counts are
cut to 1000 (a default server refuses more). Vectors in `NightscoutFollowerV3Tests` come from the unchanged Kotlin on the JVM.

CareSens Air (i-SENS) CGM (`docs/caresens-air.md`, JugglucoNG `CareSensAirGattCallback.kt` + `drivers/caresens`; **uncompiled, never tried on a real sensor or a phone**):
`xDrip/BluetoothTransmitter/CGM/CareSensAir/CareSensAirProtocol.swift` (pure: GATT uuids, CRC-16/CRC-32, AES-256-CBC authentication from the serial, registration for firmware >= 1.5, factory-data
transfer `CareSensAirInfoAssembler`, 84-byte records, `CareSensAirRecordClock`), `CareSensAirSession.swift` (`CareSensAirJournal`: append-only files `config.v1` (factory block) + `records.v1` (raw records,
CRC-32 per entry) in Application Support/`caresens-air/<sha256 of serial>`, kept when the peripheral is deleted; `CareSensAirSession` cursor/gap/duplicate logic; `CareSensAirPolicy` retry arithmetic;
`CareSensAirDeviceStore` per-address state in UserDefaults, cleared with the peripheral), `CareSensAirKotlinEngine.swift` (bridge to the engine) and `CGMCareSensAirTransmitter.swift` (connection:
stage machine with a deadline per stage, 60 s while the person types the PIN, three subscribe retries because the pairing dialog can dismiss the first, record batches, failure backoff 5..80 s). The
**calibration engine is JugglucoNG's open Kotlin engine**, vendored in `Sibionics2Core/.../drivers/caresens` behind `CareSensAirFacade` (also builds the 446-byte factory block from the header and
continuation frames): it is a pure function of the factory block and the record sequence, so after a restart the Swift side **replays the journal** into a fresh engine and persists no engine state.
A reading reaches xDrip only when the engine's output is usable (exact, no error bit, 35 < mg/dL < 505, sequence 1...4608, clock after the legacy sentinel). Own Core Data entity `CareSensAir` (model
`xdrip v45 CareSensAir`), `BluetoothPeripheralType.careSensAirType`, `CGMTransmitterType.careSensAir` (`FactoryValueXDripCalibrator`, 5-minute readings, `sensorWarmupDurationInMinutes()` 0, rated life 15 days).
The transmitter advertises only briefly around each record and is dropped after each batch; the base class reconnects with a pending connection. iOS adaptations: the 6-character PIN is typed into the
system's pairing dialog (no QR scan, nothing stored), the serial is read from the serial characteristic, no MTU request, no alarm-clock wake-ups, no rewrite of smoothed history, no takeover of a sensor
run by Juggluco's native code. Vectors: Swift tests compare the native bridge with golden lines from `CareSensAirSwiftWiringVectors.kt` (JVM), the factory-block vectors come from
`tools/caresens_factory_reference.py` (independent Python port of the native builder), the engine fixtures are JugglucoNG's. Open risks: Kotlin/Native floating point against the JVM (tests allow 1e-9), the
pairing dialog, the handshake timing inside the advertising window, the hand-written pbxproj entries (ids `CA5A1001...`).

Accu-Chek SmartGuide CGM (`docs/smartguide.md`, xDrip+ "GluPro": `libglupro` `GluProBle` + `cgm/glupro`; **uncompiled, never tried on a real sensor or a phone**):
the sensor is a plain Bluetooth CGM Profile device (service `181F`, measurement `2AA7`, status `2AA9`, session start `2AAA`, run time `2AAB`, control point `2AAC`, RACP `2A52`,
Device Information `180A`) that reports its own finished mg/dL value every period (5 min) over a link it keeps open. `xDrip/BluetoothTransmitter/CGM/SmartGuide/SmartGuideProtocol.swift`
(pure: CRC-16/MCRF4XX check `123456789` -> `0x6F91`, SFLOAT, measurement records with trend/quality/annunciation flags, status and session start frames, RACP and control point builders and parsers),
`SmartGuideSession.swift` (pure: session clock and start hysteresis, reading policy, offset ledger + backfill planner + gate, fingerstick policy, connection policy, `SmartGuideDeviceState` JSON per address
in UserDefaults `smartguide.deviceState.<address>`, cleared with the peripheral) and `CGMSmartGuideTransmitter.swift` (connection: a stage machine with a generation guard and a step list, each step with a
deadline; the first subscribe (`2AA7`) is the first protected characteristic so iOS shows its pairing dialog and the person types the PIN, up to 3 attempts 3 s apart, 60 s pairing deadline; records held
until the session start is known; 1 s debounced delivery; silence watchdog max(20 min, 2 x (period + 5) min); failure backoff 5..80 s). Own Core Data entity `SmartGuide` (model `xdrip v46 SmartGuide` = v45 + entity,
only a link to `BLEPeripheral`), `BluetoothPeripheralType.smartGuideType`, `CGMTransmitterType.smartGuide` (**`NoCalibrator`**, like MQ and G7: values are the sensor's, `overruleIsWebOOPEnabled()` true so xDrip's
calibration button reaches the transmitter's `calibrate(calibration:)`, which queues the fingerstick and writes it to the sensor itself over `2AAC`; 5-minute readings, `sensorWarmupDurationInMinutes()` 0, max
age from the sensor's run time). Rules ported from xDrip+: LOW (-inf) stored as 38 mg/dL, NaN / +inf / non-positive / above 600 skipped, a time is the session start + offset and never later than now, the start is
`now - status time offset` (kept within 120 s of the stored one, a jump over 1 h = new sensor), backfill of the newest hole of the last 8 h with 5 min of margin (at most the same range per hour), fingerstick 40...400
mg/dL, at most 1 h old, written within 8 h, next calibration +12 h. **Fork decisions**: a record flagged sensor malfunction or general device fault is withheld (xDrip+ stores it) and counted; the session start is
written to the sensor only with the device-screen switch (`writesSessionStart`, off); holes are found from a ledger of received record offsets (9 h), not from stored readings; the calibration frame uses
type/location `0x11` (xDrip+ `0x01`). Unverified: the pairing dialog, the Nordic status-octet mapping against the specification, the control point and RACP behaviour of the real sensor, the hand-written
pbxproj ids (`5DA5...`). Vectors from `tools/smartguide_reference.py` (Python port).

## Sensor discovery list

Sibionics 1/2, GS3 China, GS1 Pro, iCan, AiDex, Anytime, MQ, Ottai, CareSens Air and SmartGuide list every nearby sensor of their kind on the add screen and connect only to the one the
user picks (`BluetoothPeripheralType.offersDiscoveryList`). The mechanism is in the base class: a transmitter's `didDiscover` (no stored
address) runs its own name checks, then calls `offerDiscoveredPeripheral(_:name:rssi:)` instead of connecting; the add screen
(`BluetoothPeripheralDetailState`, `makeDiscoverySection`, searchable) calls `selectDiscoveredPeripheral(identifier:)`, which connects and
first calls the `willConnectToOfferedPeripheral(name:)` hook (transmitters that keep the advertised name override it). A picked sensor
that does not connect in time is forgotten by the base class, which tells the delegate with `didRestartDiscovery`, so the screen clears its
choice and offers the list again. Rows with the same advertised name (every iCan is "Sinocare CGM") get the last four characters of the
Bluetooth identifier (`BluetoothPeripheralScanResult.rowTitles`). The first-connection scan allows duplicate advertisements (`listsOfferedPeripherals()` makes the base `scanOptions()` return `AllowDuplicates` while no address is stored), so each row's dBm follows the phone; `DiscoveryReportThrottle` lets a changed strength reach the screen at most once a second and `offerDiscoveredPeripheral` returns true only for a sensor not yet on offer (trace "candidate found" then). A new sensor driver with the same first-connection scan should use it
too and be added to `offersDiscoveryList`. Never compiled, never tried with two sensors in range.

Maximum sensor days of the new drivers (`docs/sensor-life.md`, JugglucoNG `ManagedSensorStatusPolicy.resolveLifecycleSummary`: the window is the
expected end, else the official end, else 14 days): `maxSensorAgeInDays()` of iCan is the 28-day advisory horizon of every family
(`ICanConstants.advisoryLifetimeDays`; the rated life is only the device screen's "Rated end"), of AiDex the sensor's own wear time, else the model's
rating (`AiDexWearProfile`: GX-01S 15, GX-02S 10, GX-03S 8, GXXXS 7/14/16), else 15, of Anytime the rated whole days (CT2/CT4) or 16 d 45 min (CT5,
`AnytimeProfile.displayLifetimeDays`), of MQ 16, of CareSens Air 15, of SmartGuide the session run time the sensor reported (hours / 24, default 336 h = 14 d), of Ottai the lifetime the sensor reported, else the material's, else 15, of Sibionics GS3 China 15.5, of GS1 Pro 14. One number feeds Home,
Sensor Management, Loop, watch and the two expiry reminders, so the reminders of an iCan sensor now aim at day 28, not at its rated end.

## Next sensor (sensor handover)

`docs/next-sensor.md`; after JugglucoNG / Glucy `SensorHandoverState`; **uncompiled, never tried with two sensors**. One next sensor
(`BluetoothPeripheralType.canBeNextSensor`: the fork's direct types, not Libre/Dexcom) waits next to the current CGM. Its entry keeps
`shouldconnect = false`, no Core Data change; `NextSensorStore` (Application Support/`next-sensor.json`, UserDefaults
`nextSensorAutoSwitch` / `nextSensorTakeover`, the latter excluded from backups) says which entry it is.
- Pure rules (Foundation only, compiled and tested on Linux): `// MARK: - Next sensor` at the end of `BluetoothPeripheralManaging.swift`
  (`NextSensorState` 24 h of readings, `NextSensorPolicy` switch + carry-over, `NextSensorTakeover`); tests at the end of
  `SensorExpiryReminderManagerTests.swift`.
- Its driver's CGM delegate is `NextSensorRelay` (end of `BluetoothPeripheralManager.swift`): keeps readings and start, drops the rest,
  forwards after `promote()`. **Any new path that creates a CGM transmitter must take its delegate from
  `transmitterDelegate(forPeripheralAt:)` / `transmitterDelegateForScan`**, and anything a driver writes to a global store must skip
  the next sensor (the Sibionics uncertainty ribbon and skin temperature series do).
- The switch: `promoteNextSensor()` + `switchToNextSensorIfDue` (end of `RootApplicationCoordinator.swift`): stop the old session,
  start the new one, feed the kept readings through `cgmTransmitterInfoReceived`; `newSensorDetected` recognises the driver's own
  announcement (`isSessionOfTakeover`). Triggered by the next sensor's readings, the current one's own "stopped", or the button;
  a stop by the person (`handleSensorStopped`) never triggers it.
- UI: "Next sensor" section and "Connect as next sensor" on the device screen, filtered CGM types while the slot is free.
## Screens redrawn on 1 January 2027 (mock-ups 2 to 11)

The owner chose them from pictures; **type-checked against stand-ins only, never seen on a phone**. Shared pieces: `FilterCapsule`, `DayNavigator`,
`DayGlucoseCurve` (`TreatmentsView.swift`), `ActiveSensorStatus`, `SensorStatusLine`, `SensorFactTile` (`SensorManagementView.swift`), used by
Devices, Sensor and the sensor's device screen. One stale age everywhere: 11 minutes.
- Treatments and Glucose readings are one day at a time (`TreatmentListSection` / `TreatmentListCard`, `BgReadingsDay`). Deleting still asks.
- Alarm settings: `AlarmDayLine` is the day diagram; off alarms are folded, **Low and Very low never**. `AlertKind.timesPast` is a count over past
  readings for the editor only, no alarm uses it. Limits, snooze times and stored settings did not change.
- Sibionics device screen: `BluetoothPeripheralDetailGroup.make(from:)` shares the rows out by id. A row it does not know goes to **Sensor data**;
  give a new row a place in `kind(of:in:)`. The device screen and its group pages share one state: `screenAppeared()` / `screenDisappeared()` count
  them, and `openGroup` decides which one shows alerts.
- **Connect again** (`reconnectButtonTapped`): Libre 2 refreshes its link, a connected Sibionics drops it (the transmitter reconnects by itself),
  anything else not connected connects; the button is hidden where a new NFC scan would be needed.
- `Double.minutesToDaysAndHours()` writes the units in the user's language.
Tests: the last five classes of `ExperimentalFeaturesTests.swift` (Python port of the numbers).

## Alarm screen

Full screen of a fired alarm (`docs/alarm-screen.md`, after Glucy's `AlarmScreen.kt`; **uncompiled, never tried on a phone**): `AlarmScreenView` and its
pure parts at the end of `SnoozeView.swift` (value worded by `RootHomeStateModel.landscapeGlucoseState()`, 3-hour `GlucoseChartView`, quick periods for
low / high / other). `RootTabStateModel.presentPicker` shows it instead of the picker sheet when `PickerViewData.alarmKind` is set (only
`createPickerViewData` with a notification sets it, so pre-snoozing from the Snooze screen keeps the wheel) and `preferLargeSnoozeScreen` is on (default).
A newer notification of the same alarm replaces the actions in place (`AlarmScreenModel`), because non-repeating alarms are raised again with every
reading. Snooze and close run the picker's own handlers, so sound, system alarm and escalation behave as before. `LargeSnoozePickerView` is left in
place for upstream merges.

## Alarm voice, sounds and notifications

`docs/alarms-and-notifications.md` (ideas from Glucy; **uncompiled, never tried on a phone**). Rows under Alarms → "Behaviour and voice",
in the alarm type editor, the alarm entry editor and Notifications.
- Spoken alarms: `AlarmSpeaker` (end of `BGReadingSpeaker.swift`), glucose alarms only, 3 s after the sound, ducks the app's player.
- Own sounds: `AlarmSoundFiles` / `CustomAlarmSounds` (top of `SoundPlayer.swift`), `Library/Sounds/custom~<name>.caf`; always resolve an
  alarm type's sound with `AlarmSoundFiles.fileName(forSoundName:)`. Not in backups; AlarmKit does not play them.
- Vibrate first: `AlarmVibrateFirstPolicy`; a sound that does not override mute comes as a second notification (`.delayedSound` identifier).
- Test alarm: `AlarmTestPolicy` / `AlertManager.raiseTestAlarm`, identifiers `testAlarm.<kind>`; it snoozes and records nothing.
- "Repeat only after recovery": `AlarmRearmPolicy` (episodes in UserDefaults, excluded from backups); Urgent Low is never quietened.
- Sensor connect chime: `SensorConnectionSoundPolicy` (end of the Bluetooth transmitter delegate file), pause of 11 min.
- IOB and COB in the reading notification: `TherapyMetricsSnapshot.notificationText`, `TherapyMetricsManager.loadedSnapshot`.
- Car connect announcement: `VehicleModeRules.shouldAnnounceOnCar`, `BGReadingSpeaker.speakOnCarConnection`.
- Time zone: `CustomReminder.follow` (whole-day periods keep their time of day), `CustomReminderScheduler.refreshIfTimeZoneChanged`
  at launch, on the system notification and at every reading.

## Vehicle mode

Settings → Alerts and notifications → Vehicle mode (`docs/vehicle-mode.md`, xDrip+ `VehicleMode` / `ActivityRecognizedService`; no JugglucoNG counterpart;
**uncompiled, never tried in a car or on a phone**): `xDrip/Managers/VehicleMode/VehicleMode.swift` = pure rules (`VehicleModeRules`: motion state machine, snapshot
updates, repeat notice, car audio route match, raised limit; numbers from `tools/vehicle_mode_reference.py`), the static facade `VehicleMode`, `VehicleModeManager`
(Core Motion automotive activity with the "Motion & Fitness" permission, `AVAudioSession` route, notices) and the native Settings screen (`VehicleModeSettingsProvider`).
Keys are `VehicleModeKey` strings in UserDefaults (no `UserDefaults.Key` case); `vehicleModeState` and `vehicleModeCarAudioName` are excluded from backups.
While driving with "Lows sound earlier" (`VehicleModeKey.raiseLow`): Very low, Low and Predicted low use the alarm value + 18 mg/dL (`VehicleMode.lowAlarmValueMgDl`, called by
`AlertKind.alertNeeded`, the Predicted low evidence check and the snooze-ends-when-resolved rule in `AlertManager`); with "Speak readings" `BGReadingSpeaker` speaks even
when Speak readings is off or outside its schedule. Hooks: `RootApplicationCoordinator` (`VehicleModeManager.shared.start()`, `processNewReading()` before the alerts in
the master and the follower path, `.vehicleModeDidChange` republishes Home), `RootHomeDataSourceState.showsVehicleModeIcon` (car symbol). A stop of 5 minutes ends the
mode (fork addition), walking/running/cycling at once, 12 hours without a word from the motion source ends it. New file `VehicleMode.swift` + `VehicleModeTests.swift`
use pbxproj ids `7B1C0DE5...`.

## Statistics periods and day calendar

Glucy `ui/stats` (`StatsScreen.kt`, `CalendarHeatGrid` / `tirHeatColor` in `StatsVisualizations.kt`); **uncompiled, never tried on a phone**.
- Chips: Today, 7/14/30/60/90/180 days, 1 year, **Dates** (`StatisticsRange` in `StatisticsViewModel.swift`; the PDF report picker has 14 days too).
  `GlucoseReportWindow` is the one time window (`GlucoseReportConfiguration.window` overrides `period`). Today and Dates need no coverage
  (fixed periods still need 70 %); Today has no previous-period comparison; custom ranges compare with the same length before (up to 90 days).
  Trend points are daily up to 14 days, 3-day up to 45, weekly beyond; a one-day window shows the Home chart instead of the calendar and trends.
- Under the TIR, TITR and day-part percentages: how long that is per day (`minutesPerDay`), for Today the time so far
  (`GlucoseReportDailySummary.measuredSeconds`: a reading covers up to the next one, at most 330 s, or 1.1 of the interval of a slower sensor).
- Calendar (`StatisticsCalendarSection`, `GlucoseReportCalendarMonth`, `GlucoseReportDayHeat`): months newest first, the locale's first weekday,
  Glucy's thresholds (>= 70 % good, blends between 50-70 and 25-50) in the app's in-range / high / low colours, percentages in the cells only with
  Differentiate Without Color; a tap opens the day (`StatisticsDaySheet`: five ranges, min, average, max, `DayGlucoseCurve` with meals and
  boluses under it, the day's episodes and totals, the Treatments screen on that day; arrows and a swipe change the day).
- Test numbers: `tools/statistics_calendar_reference.py` (Europe/Kyiv); tests `StatisticsDateRangeAndCalendarTests` at the end of `GMIStatisticsTests.swift`.

## Statistics episodes, days of the week, insights and card order

Glucy `ui/stats` (`StatsAnalytics.kt` `detectEpisodes` / `summarizeEpisodes` / `weekdayStats` / `findings`, `StatsLayout.kt`;
the night drift rule is from Glucy's screen before efa1d32e8); **uncompiled, never tried on a phone**.
- Pure parts in `ReportModels.swift`, after `GlucoseReportInsights`: `GlucoseReportEpisodes` (below 70 / above 180 for 15 min or
  more, runs at most 15 min apart are one, more than 30 min without readings ends one, severe past 54 / 250, one median reading
  interval after the last reading), `GlucoseReportWeekday` (shown from three weekdays with data), `GlucoseReportFinding.make`
  (at most 5, in the order of the enum; the recurring lows of `GlucoseReportInsights` replace Glucy's low cluster). Cards and the
  episode screen in `StatisticsView.swift`: `StatisticsEpisodeMap` (last 14 days, an episode over midnight in both), `StatisticsMeal.before`
  (carbs up to 3 h before a high), `StatisticsDayMark` are pure in `StatisticsViewModel.swift` (`StatisticsEpisodeScreenTests`).
- Card order and visibility: `StatisticsCardKind` / `StatisticsCardLayout` in `StatisticsViewModel.swift` (UserDefaults
  `statisticsCardOrder` / `statisticsHiddenCards`, in settings backups), **Arrange cards** in the page's **…** menu.
  Every card draws itself in `StatisticsCardView`; a new card needs a case there, a title and a place in `feed`. The iPad layout draws the same cards, pairing trend with daily pattern; `tightRange` is only a stored name, its card is a switch in the TIR card.
- Test numbers: `tools/statistics_insights_reference.py`; tests `StatisticsEpisodeAndInsightTests` and `StatisticsCardLayoutTests`.

## Detailed PDF report

Nine pages designed for the fork over upstream's report; section choice and the long sections follow Glucy `StatsReportExporter`.
**Never run on a phone**; the pages were drawn on Linux from the same code.
- `GlucoseReportKind` (UserDefaults `reportKind`, in backups): `.doctor` with sections, `.personal` is one page ("My 14 days").
- Sections (`GlucoseReportSections`, UserDefaults `reportSections`, in backups): the summary page with the AGP is always there;
  last 7 days, daily summary and trends, patterns and episodes, closed loop data are on, every day and data tables off.
- `GlucoseReportPage.plan` gives the pages (six calendar weeks of day charts, 35 log rows); every page is laid out in A4 points and scaled
  to US Letter. A new page needs a case there and in `GlucoseReportPageComposer.compose`.
- Drawing is at the end of `ReportPDFGenerator.swift` after `// MARK: - Page drawing`, plain Foundation: the composer returns
  `GlucoseReportMark`s (text, shapes, hatching) and `GlucoseReportPDFGenerator.draw` puts them on the page, so text stays text. Text that can
  grow takes `fit:`; `composer.bottom` must stay under `contentLimit` (`testEveryPageFitsOnItsPaper`). Never draw with `ImageRenderer` again.
- Ranges differ without colour: lows solid, highs hatched. Percentages that belong together are allocated jointly (`wholeShares`).
- The PDF covers whole days that end yesterday (`GlucoseReportWindow.completeDays`), the Statistics chips stay rolling. Columns of the
  summary page are days up to 31, calendar weeks up to 190, months beyond.
- Data capture is time covered by readings (`measuredSeconds`, gap from the sensor's own interval), not readings against 288 a day; the
  Statistics card shows the same. AGP points stand in the middle of their half hours, also on the landscape chart and the watch.
- `GlucoseReportDetail` (day charts of the latest 90 days with readings, thinned for a one-minute sensor; hours, limits, meals, hour grid)
  comes from `StatisticsManager.reportDetail(for:)` and is always needed.
- Words of the pages are written in place with `say(english, ukrainian)`; other report languages mix English with upstream's
  `GlucoseReportText`. Upstream's `GlucoseReportClinicalPageView` is unused and stays only so that merges pass.
- Test numbers: `tools/report_detail_reference.py`; tests `GlucoseReportDetailTests`.

## CSV export

Statistics → Generate Report → Export to CSV (`docs/csv-export.md`; **uncompiled, never tried on a phone**): `GlucoseCSVBuilder` / `GlucoseCSVFormat` at the end of
`ReportModels.swift` (pure rows; `;` and decimal comma follow the region), `StatisticsManager.exportCSV` at the end of `StatisticsManager.swift` (dictionary fetch of readings a
week at a time, then calibrations and treatments, up to three files in `tmp/csv-export`; `NoCalibrator` rows have no sensor value or curve, `raw` is
`BgReading.rawData`, `calibrated` is `calculatedValue`), the date screen at the end of `GenerateReportView.swift`, strings `common_csv_*`, tests
`GlucoseCSVExportTests` at the end of `GMIStatisticsTests.swift`.

## History import (Glucy, Juggluco, CSV)

Settings → Data Management → Import Data → "Glucy, Juggluco or CSV file" (`docs/history-import.md`; **never compiled by Xcode or tried
with a real export**). Everything is in `ImportDataView.swift`: `HistoryFileParser`/`HistoryFileRowReader` (columns found by header
name), `HistoryImportPlanner` (the app's own data wins: 30 s window, periods covered at ≤ 15 min spacing; treatments within 60 s with
the same amount), `HistoryImportWriter` (child context, batches of 1000, main then private save), the review screen. Imported readings
carry `NightscoutImportService.fileImportedBgReadingIDPrefix` (`file-import:`), so `isImportedBgReadingID` keeps them off Nightscout and
Loop; imported treatments are `uploaded = true` with `EmptyId`. Glucy quirk: since commit 33d9f86ce its CSV preset rows are one cell
short of the header (read from the first filled cell after `RecordType`); Juggluco writes mg/dL for every glucose column but `mmol/L`.
Tests `HistoryImportTests` (end of `DataManagementServiceTests.swift`), numbers from `tools/history_import_reference.py`.

## App exit diagnostics (why readings stop at night)

`docs/app-exit-diagnostics.md`; Glucy logs Android's process exit reasons, iOS has no such API; **uncompiled, never tried on a phone**.
`AppRunMonitor` (`Utilities/CrashDiagnostics.swift`): every `trace()` call is a heartbeat (saved at most every 30 s) into
Application Support/`app-run.json` (no file protection, so it works before the first unlock), `willTerminate` marks a normal
close, and `Trace.initialize` writes one Activity Log entry after "App started." when the previous run did not close: phone
restarted (`kern.boottime` after the last activity), app updated, or unexplained (stopped by iOS, crash or swipe). MetricKit:
`applicationExitMetrics` (daily) and `hangDiagnostics` become log entries, reported once (`metricKit*ReportedUntil`, excluded
from backups). The pure logic is between `// MARK: - How the previous run ended` and `// MARK: - Running app values` and the
text in `TroubleshootingLog.swift` under `// MARK: - How a run ended`; numbers in tests from `tools/app_exit_reference.py`.
## Apple Watch: treatments, alarms, readings, calibration

Glucy Wear OS port (#1248 and its Alerts, Readings, Calibration and Sensor screens; `docs/apple-watch.md`; **uncompiled,
never tried on a watch**). Shared types at the end of `Managers/Watch/WatchState.swift` (`WatchTreatment`, `...Command`,
`...Ledger`, `...Journal`, `...Placement`, `WatchAlarm`, `WatchSnoozeCommand`, `WatchReadingRow`, `WatchCalibrationOffer` /
`Command`); `WatchStatus` carries them as optional fields, so either side may be older. The watch never stores a
treatment: an entry stays pending until the iPhone confirms its command id (ledger in UserDefaults `watchTreatmentLedger`,
excluded from backups; resent for 3 days, applied once); `WatchTreatmentRecorder` (end of `WatchManager.swift`) saves plain
`TreatmentEntry` rows. Snooze and calibration go live only (never queued, stale ones ignored): `AlertManager.watchAlarms` /
`apply(_:)` (a watch snooze answers the alarm for escalation), calibration through `submitCalibrationFromManagementView`
with the sensor screen's rules. Main page (mock-up 10): the target band is `GlucoseChartView.homeStyle(true)`, which keeps the urgent limit lines
on the watch; `WatchStateModel.minutesWithoutReading()` is the 11-minute staleness of Home; `showsSourceRow` in `MainView` decides when the
sensor's row is needed, so **anything new that row warns about must be added there**. The watch chart takes marks through `GlucoseChartView.treatmentMarks(_:)`. The pure types
and `WatchTreatmentTests` compile and run with Swift on Linux (cut the sections out of the files, numbers from
`tools/watch_treatment_reference.py`); `WatchTreatmentRecorderTests` (in-memory Core Data) runs only in CI.
## Control Center buttons (iOS 18)

`docs/control-center.md`; Glucy's only quick settings tile is the quiet window (`QuietTileService`); **uncompiled, never tried on a phone**.
Four controls in `xDrip Widget/XDripWidgetBundle.swift` (Log carbs, Snooze all, Quiet window, Speak readings), listed behind
`if #available(iOS 18.0, *)`. `ControlCenterState` (app group, what the controls show), `ControlCenterChange` and the intents are in
`Managers/Widgets/WidgetSharedUserDefaultsModel.swift` (compiled into app and widget). The toggles are `LiveActivityIntent`s and
Log carbs an `OpenIntent`, so they run in the app process; `ControlCenterBridge.handler` is `ControlCenterController` (end of
`AppShortcuts.swift`), registered in `XdripApp.init()`. The controller publishes the state on KVO of the settings, on app active and
from `updateLiveActivityAndWidgets`, and calls `ControlCenter.shared.reloadAllControls()` only when it changed. Silencing toggles need
an unlocked phone; restricted mode can end a quiet window, not start one. Log carbs opens `TreatmentEditorState.new(.Carbs)` as a
root sheet (`RootTabStateModel.quickTreatmentEntry`). Strings: `controlCenter.*` in `Common.strings` (the widget bundles only Common
and HomeView). Tests: `ControlCenterStateTests` (pure) and `ControlCenterControllerTests` (app), both at the end of
`LiveActivityWarmupTests.swift`.

## Adaptive Status widget

`docs/adaptive-status-widget.md` (mock-up 5, the owner's choice; **uncompiled by Xcode, never seen on a phone**; the view type-checks on Linux
against stand-in SwiftUI and WidgetKit). View in `xDrip Widget/AdaptiveStatusWidget.swift`, pure parts in `Managers/Widgets/AdaptiveGlucoseStatus.swift`
(states, 3-hour graph, `AdaptiveDaySummary`, `AdaptiveActiveInsulin`). The app adds to the widget snapshot the last 24 h (Statistics TIR limits, whole
mg/dL) and insulin on board without calculation dates (so the payload changes only when a shown number does): the Home chart's number, i.e.
`ExperimentalDoseCalculator.insulinOnBoard` (rapid insulins) with the experimental insulins unless a pump or AID owns IOB, else `TherapyMetricsManager`.
So therapy changes now republish widgets even with Live Activity IOB/COB off. Tests `AdaptiveGlucoseStatusTests`.

## Localisation

Ukrainian and English are complete; other languages are left as upstream has them. Every new
user-facing string needs an English default in code **and** a `uk.lproj` entry (same format
specifiers). SwiftUI `Text("literal")` looks the literal up in `Localizable.strings`, so add the
literal as a key there (en + uk); a `String` parameter is shown verbatim, so wrap literals with
`String(localized:)` or a `Texts_*` constant. Widgets only bundle `Common`/`HomeView`, the watch
`Common`/`HomeView`/`WatchApp`. PDF reports translate in code (`GlucoseReportText.ukrainian`);
speech uses `uk.lproj/SpeakReading.strings`; permission prompts `InfoPlist.strings`.
A table reaches the app only when a variant group of the Xcode project lists it (upstream ships
`uk.lproj/RootTab.strings` unlisted, so the tabs stayed English); `check_strings.py` fails on an unlisted one.

## Not ported (yet)

Several sensors as sources at once (JugglucoNG `ManagedSensorHandoff`, `MultiSensorSelection`): not ported. xDrip4iOS keeps
one active CGM transmitter and one active `Sensor`; only the handover at the end of a sensor is, as "Next sensor" above.

NovoPen unattended background read: iOS opens an NFC session only on the user's tap (no background
ISO 7816 reading), so a pen is always read from the Insulin pens screen.

## Git

Develop on the session's designated branch; a merged PR is finished — restart the branch from
`master` for follow-up work. Do not push to `master` unless the user asks.
