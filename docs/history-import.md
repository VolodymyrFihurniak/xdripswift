# Import history from Glucy, Juggluco or CSV

Settings → Data Management → Import Data → **Glucy, Juggluco or CSV file**. For moving from an Android app without losing history.
Port of Glucy's `HistoryImportParser`, with a preview, duplicate rules and Juggluco's amounts added.

**Never compiled by Xcode or tried with a real export.** The parser and the duplicate rules pass their tests with Swift on Linux; the
Core Data writer and the screen were only type-checked against stand-ins.

## Steps

1. Export on the old phone: Glucy's CSV export (with the journal), or Juggluco's TSV exports (stream, scans, history, amounts).
2. Get the files to the iPhone (AirDrop, iCloud Drive or Files).
3. Choose Files. Several files can be picked at once. The screen shows what they hold before anything is written.
4. For a Juggluco amounts file, check what each label means (the app proposes one; "Do not import" leaves it out).
5. Import Data.

Set up Nightscout first if you use it: otherwise entries it already holds can be downloaded a second time.

## What is read

Columns are found by their names in the first row, so their order does not matter.

| File | Recognised by | Becomes |
|---|---|---|
| Glucy CSV | `Timestamp`, `Value`, `Unit` | readings (`CalibratedValue` when present, else `Value`; `RawValue` kept as raw); journal insulin, carbs, activity, fingersticks and notes as treatments |
| Juggluco readings (TSV) | first column `Sensorid` | readings; mg/dL unless the glucose column is `mmol/L`; `Raw` kept |
| Juggluco amounts (TSV) | `Source` and `Label` | treatments by the meaning chosen for each label |
| Any CSV | a time column (or date and time) and a glucose column (`Glucose…`, `mg/dL`, `mmol/L`, `SGV`, `BG`) | readings; the unit comes from the column name or a `Unit` column, else values up to 40 mean mmol/L |

- Times: Unix seconds or milliseconds, `2026-12-29 07:30` or `29.12.2026 07:30`, with or without a zone. `01/02/2026` is refused
  because it can mean two days.
- This app's own readings export (Statistics → the report icon → Export to CSV) is read; its treatments export is not.
- Blood pressure and temporary basal rows are counted and left out. Values outside 10 to 1000 mg/dL are counted as invalid.
- Insulin from a Glucy journal is basal when its preset names a basal or premixed insulin, or a custom preset does not count toward
  insulin on board. Current Glucy writes its preset rows one column to the left of the header (since it added
  `JournalOriginSource`); both layouts are read.

## What is added

- **Readings:** the app's own data wins. A reading within 30 seconds of one already there is skipped, and so is a period the app
  already covers (readings at most 15 minutes apart). Importing the same files again adds nothing.
- **Treatments:** an entry of the same type within one minute and with the same amount is skipped (bolus and basal insulin count as
  one type; notes must have the same text). Deleted entries count too, so they do not come back.
- With automatic deletion on (Settings → Data Management), data older than the retention period is skipped and counted, because it would be deleted
  at the next start.

## Where it goes

- Imported data is not sent to Nightscout or Loop: readings get `file-import:` identifiers (treated like readings imported from
  Nightscout) and treatments are stored as already uploaded.
- Apple Health, Dexcom Share, Tidepool, Nocturne and InfluxDB do not tell imported data apart: they may send what is newer than the
  last thing they sent.
- Imported insulin doses from the last hours count toward insulin on board.

## Code

`ImportDataView.swift` holds everything: `HistoryFileParser` / `HistoryFileRowReader` (files), `HistoryImportPlanner` (what is new),
`HistoryImportWriter` (batches of 1000 through a child context) and the screen. Tests: `HistoryImportTests` in
`DataManagementServiceTests.swift`; numbers from `tools/history_import_reference.py`.
