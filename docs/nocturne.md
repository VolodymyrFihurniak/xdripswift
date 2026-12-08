# Nocturne upload

xDrip4iOS can upload glucose readings, insulin, carbs, BG checks, notes, sensor and site changes (and,
if you switch them on, calibrations and the phone's battery) to a [Nocturne](https://github.com/nightscout/nocturne)
server, the new .NET Nightscout. It follows the Nocturne uploader of xDrip+ (`nocturne/` package). There is
no JugglucoNG counterpart. Nothing is sent until you sign in and switch the upload on.

**Status:** written without a Swift compiler and never tried against a real Nocturne server. xDrip+ talks
to Nocturne through the generated `nocturne-java` SDK; this port builds the same requests by hand from the
server's v4 API (read at commit `bd8f5d9` of `nightscout/nocturne`). The pure parts (address
normalisation, time formats, record bodies, form encoding, requests, the sign-in flow, token renewal, the
treatment planner and the sync engine over a fake transport) have unit tests (`NocturneTests`) whose
expected values come from `tools/nocturne_reference.py`, a Python port of the same logic. The CI is the
first compiler.

## Where

Settings → Sharing and services → **Nocturne**. Type the address of your instance and press **Sign in**.
The screen shows a short code and opens Nocturne's approval page in Safari; approve the code there (you are
signed in to Nocturne in the browser, the app never sees your password). **Upload now** runs a sync at once;
**Send the last N again** forgets the reading cursor and sends the backfill window again.

The address is normalised the way xDrip+ does it: a missing scheme means `https`, and `http` is upgraded to
`https` unless the host is a private, loopback or link-local one (`localhost`, `127.0.0.1`, `10.*`,
`192.168.*`, `172.16-31.*`, `*.local`, `[::1]`, `[fc..]`, `[fd..]`, `[fe80..]`). Cloudflare-fronted
instances refuse form posts whose Origin scheme differs.

## What is sent

Every record carries `app` ("xDrip4iOS"), `dataSource` ("xdrip4ios"), `timestamp` (UTC, RFC 3339 with
milliseconds), `utcOffset` (minutes, the phone's offset at that time), `device` and a `syncIdentifier`.
Nocturne upserts on (`dataSource`, `syncIdentifier`), so a record that is sent again replaces itself instead
of duplicating.

| xDrip4iOS | Nocturne collection | Notes |
|---|---|---|
| Glucose reading | `POST /api/v4/glucose/sensor/bulk` | `mgdl` (two decimals), `direction`, `trendRate` (mg/dL per minute), `delta` (per five minutes), `filtered` / `unfiltered` (raw ×1000) when the source has a raw value. A reading with a hidden trend is `NotComputable`. Values of 0 or less, or above 10,000, are not sent. The sync identifier is the reading's own id. |
| Insulin | `.../insulin/boluses/bulk` | `insulin`, `kind` "Manual"; `insulinType` only when the entry's notes name a known insulin. |
| Long-acting injection | `.../insulin/basal-injections/bulk` | `units`, notes. |
| Carbs | `.../nutrition/carbs/bulk` | `carbs`; `proteinGrams` / `fatGrams` from the editor's `P:20 F:15` tokens. |
| BG check | `.../observations/bg-checks/bulk` | `glucose` in mg/dL, type `Finger`. Own switch. |
| Note | `.../observations/notes/bulk` | `text`, `eventType` (the Nightscout event type, else "Note"), `isAnnouncement`. |
| Sensor start, site change, pump battery change | `.../observations/device-events/bulk` | `eventType` `SensorStart` / `SiteChange` / `PumpBatteryChange`, notes. |
| Calibration (off by default) | `.../glucose/calibrations/bulk` | `slope`, `intercept`. A "no calibrator" placeholder row is never sent. |
| Phone status (off by default) | `POST /api/v4/device-status/uploader` | `type` "phone", `battery` 0 to 100, `isCharging`. At most every 5 minutes. |

A treatment's sync identifier is `xd-` plus the first 32 hex digits of SHA-256 of `treatment|` and its Core
Data object URI, so an edit replaces the record in place and a changed Nightscout id does not create a
duplicate. Deleted and temporary entries are not sent.

Never sent: treatments that came from Nightscout or Nocturne (`enteredBy` contains "via Nightscout" or
"Nightscout Loader", otherwise a record would travel xDrip → Nocturne → Nightscout → xDrip), exercise, temp
basal and automatic basal (Nocturne's activity and basal records have no sync identifier, so they could be
neither updated nor deleted), heart rate, steps and motion (xDrip+ reads those from Android sensors).

## When it runs

iOS has no background timer. A sync is started from `RootApplicationCoordinator.processNewGlucoseData`
(foreground, or a Bluetooth background wake, with a background task that is cancelled when iOS asks for the
time back), **at most once a minute** (5 minutes under Experimental features → Power saving). Nothing is
sent while no reading arrives.

- **First run:** the backfill window (1, 3, 7, 14 or 30 days; default 14) in day-long chunks, batches of at
  most 1000 records (Nocturne's bulk limit). The cursor moves after each finished chunk, so an interrupted
  run continues where it stopped.
- **Later runs:** readings from 20 minutes before the cursor (a late reading with an older time is not
  missed; harmless because of the sync identifiers); once an hour from 3 hours before it, for a sensor that
  catches up after a gap. The window never reaches back more than 60 days.
- **Treatments** are compared with a local ledger on every run (below).
- **Calibrations** have no sync identifier at Nocturne: a record sent twice is stored twice. They have their
  own cursor that moves after every batch, "Send the last N again" does not touch it, and nothing is looked
  at twice.

### Edits and deletions

xDrip+ queues add and delete events; xDrip4iOS has no such queue and the Nightscout sync may remove a deleted
entry before this upload sees it. So the app keeps a **ledger** (UserDefaults `nocturneTreatmentLedger`):
for each treatment sent, its kind, a SHA-256 fingerprint of the record body, its date and (for BG checks)
the id Nocturne gave. Each run compares the last 14 days (or the backfill period if longer) with it:

- unknown or changed fingerprint → sent (the upsert replaces the old record);
- changed kind → deleted as the old kind, then sent as the new one;
- in the ledger but gone from the phone → deleted at Nocturne (`DELETE .../by-sync-id?dataSource=…&syncIdentifier=…`;
  BG checks have no such route and are deleted by the id from the write answer; a 404 means "already gone");
- a kind that is switched off is never deleted; entries older than the window are forgotten and their
  records stay at Nocturne.

## Sign-in and tokens

Dynamic client registration (RFC 7591, `POST /api/oauth/register`, one client id per instance, kept) and the
device authorization grant (RFC 8628) with polling of `/api/oauth/token`: `authorization_pending` waits,
`slow_down` adds 5 seconds, `expired_token` and `access_denied` end the sign-in, a lost connection or a 5xx
counts as "not yet" until the code's own deadline (xDrip+ falls back to 5 minutes and a 5 second interval when
the server gives none). Scope `glucose.readwrite treatments.readwrite devices.readwrite`.

Every request carries `Origin` set to the instance address (Cloudflare, and the server builds the approval
page's address from it). The session (access token, refresh token, expiry, client id, instance) is one JSON
item in the Keychain (`kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`).

- A token that ends within a minute is refreshed first (the refresh token rotates); a 401 forces one refresh
  and one retry.
- A refresh answered 4xx with an OAuth `error` (for example `invalid_grant`) means the sign-in is gone: the
  session is cleared and the screen says to sign in again. A proxy's plain-text 403 or a lost connection is
  **not** that: the old token is used while it lasts and the next sync tries again.
- A server that forgot the client (`invalid_client`) is registered with again, once.
- Sign-in to another instance revokes the old one first. Sign out revokes the refresh token (best effort),
  clears the Keychain item and forgets the registration, the cursors and the ledger.

## Errors and recovery

- A batch answered 400, 413 or 422 is halved and sent again. A lone record that is still refused is skipped
  and counted (shown as "refused"); the search is limited to 40 extra requests per run. A refused treatment
  goes into the ledger too, so it is not sent again until it is edited.
- Network errors and 5xx answers keep the cursor and show in the status; the other kinds of data still go on.
- 401 and a refused refresh token end the run.

## Privacy and backups

The sync state (`nocturneState`), the treatment ledger (`nocturneTreatmentLedger`) and the issued client id
(`nocturneRegistration`) are excluded from backups; the session lives only in the Keychain of this phone. The
upload is off by default. Data leaves the phone only for the signed-in instance.

## Not verified (first things to check on a phone and a server)

- The routes that were read from the controllers but never called: `/bulk` for calibrations, BG checks, device
  events, notes and carbs, and `POST /api/v4/device-status/uploader` with an array; the BG-check answer
  carrying `id` and `syncIdentifier` (the ledger's server id depends on it).
- The device flow against a real instance: the `Origin` header being sent by `URLSession` as set, the
  approval page opening from the app, the polling interval the server asks for.
- That `delta` and `trendRate` mean what the server expects (mg/dL per five minutes and per minute) and that
  `filtered` / `unfiltered` (raw ×1000, as xDrip+) are wanted.
- Plain `http` to a LAN address: the app's App Transport Security block is empty (Apple exempts IP addresses
  and `.local` names); whether iOS asks for local-network permission, and a public-looking host name over
  `http`, which the address rule upgrades to `https`.
- Large first uploads (30 days of one-minute readings is about 43,000 records, 44 requests).

## Files

- `xDrip/Managers/Nocturne/Nocturne.swift`: constants, failures, address and time helpers, record builders,
  batching, windows, the treatment ledger and planner, sign-in answer parsers, Keychain session store, settings
  and state stores, requests, client, authenticator, device flow, Core Data source, sync engine,
  `NocturneManager`.
- `xDrip/SwiftUIViews/Settings/NocturneSettingsView.swift`: the settings screen.
- `xDrip Tests/NocturneTests.swift`: unit tests. `tools/nocturne_reference.py`: where their numbers come from.
- Strings: `nocturne.*` keys in `SettingsViews.strings` (en and uk).
- Source of the behaviour: xDrip+ (`NightscoutFoundation/xDrip`, GPL-3.0), see `THIRD_PARTY_NOTICES.md`.
