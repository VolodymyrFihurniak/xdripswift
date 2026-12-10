# Send history again (Nightscout backfill)

Settings → Sharing and services → Nightscout → Upload options → **Send History Again**. Port of xDrip+
`NightscoutBackfillActivity`: the person picks a date and everything stored on this phone since then is sent to Nightscout once
more. Use it after the Nightscout database was cleared or moved to a new site, or to fill a gap the regular upload never covered.

**Uncompiled, never tried against a real Nightscout server.** The expected values in `NightscoutBackfillTests` come from
`tools/nightscout_backfill_reference.py` (a Python port of the spacing and window logic).

## What is sent

| Stage | What | How |
|---|---|---|
| Glucose readings | every stored reading from the start date up to the moment the run started | POST `/api/v1/entries`, 300 per request, oldest first |
| Calibrations | the `cal` and `mbg` record of each calibration in range (not the placeholder rows of direct sensors) | POST `/api/v1/entries`, 100 calibrations (200 records) per request |
| Treatments | treatments typed or imported on this phone (notes and basal injections included), not deleted | new ones POST `/api/v1/treatments`, the others PUT again under their Nightscout `_id`, one request each |

The start date can be as old as housekeeping keeps data (365 days at most); xDrip+ starts the picker one day back and so does this.
Readings and calibrations go only where the regular upload would send glucose (master with the Nightscout upload on, or a follower of
another source with "Upload data to Nightscout" on). Where it would not (a follower of Nightscout itself), only treatments are sent
and the screen says so.

## Why nothing is duplicated

Nightscout replaces an entry posted again that has the same `sysTime` and `type`, and a treatment put again under the same `_id`
(`lib/server/entries.js` `upsertQueryFor`, `lib/server/treatments.js` `save`: `replaceOne` with `upsert: true`). Entries are sent without
`_id`, as the historical replacement does: a stored entry keeps its own `_id`, and an older server would refuse a different one for the
same timestamp. A PUT of a treatment whose `_id` the server does not know creates it, so a wiped Nightscout gets its treatments back
under their old ids.

## What is not sent

- Readings imported from this same Nightscout site (copies of what is already there) and readings the Apple Watch uploads itself.
- Readings hidden by the five-minute cadence setting.
- Spacing follows "Upload Every Reading": on, every reading (at least 45 s apart); off, one reading per 285 s or more, measured from the
  last reading sent, also across the 300-reading windows. Power saving does not slow a run the person started.
- Treatments downloaded from Nightscout (a Loop or AAPS "Meal Bolus", a "Temp Basal"): they carry fields the app does not model and a
  PUT would replace the record with a poorer one. Notes and basal injections are the exception (their upload keeps every field they have).
- Treatments marked deleted. Exercise from Apple Health and pen doses count as this phone's own treatments and go.
- Insulin or carbs the regular sync has not uploaded yet are sent as new records, like the regular sync would.

## How a run works

`NightscoutBackfillCenter` (one per app, attached by `NightscoutSyncManager` at start-up) holds the persisted
`NightscoutBackfillProgress` (UserDefaults `nightscoutBackfillProgress`, JSON, excluded from backups) and runs `NightscoutBackfillEngine`
as a `Task`. The engine fetches a window of readings after a cursor (`BgReadingsAccessor.getBgReadingsOldestFirst`), thins it, sends it
through `NightscoutSyncManager.uploadDataAsync` (the regular upload's HTTP code), saves the progress and moves on; then the calibrations,
then the treatments (`uploadTreatmentsToNightscout` / `updateTreatmentToNightscout`, the regular sync's own calls, so ids and the
uploaded flag are kept up to date). The regular upload's cursor `timeStampLatestNightscoutUploadedBgReading` is not touched.

- A request that fails is tried once more after a pause; a second failure ends the run as **failed**. The cursor is kept, and
  **Continue** carries on where it stopped. The calibration and treatment stages have no cursor and start over on a continued run
  (harmless, Nightscout replaces).
- **Stop** ends the run after the request in flight. A run that was still going when the app was closed continues the next time the app
  becomes active (`resumeInterruptedRun`), provided the Nightscout address is unchanged; a run never continues against another site.
- There is no background task: keep the app open for a long range (30 days of one-minute readings is about 145 requests). iOS may
  suspend the app; the saved cursor makes that harmless.
- The treatments stage runs next to the regular sync, which may put the same treatment at the same time. Both write the same content.

## Known limits

- The regular sync hides a treatment from the last 24 hours locally when Nightscout no longer has it (`reconcileRemoteTreatmentDeletions`).
  After a Nightscout wipe, send the history before that sync has run, or those recent treatments are already hidden.
- Never compiled: the first compile and the first real run are the checks (`NightscoutBackfillTests` cover the engine, the planner and
  the center with a fake server).
