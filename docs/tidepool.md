# Tidepool upload

xDrip4iOS can upload glucose readings, insulin, carbs and finger-stick checks to a Tidepool account.
It follows the Tidepool uploader of xDrip+ (OAuth sign-in plus the Tidepool data model). There is no
JugglucoNG counterpart. Nothing is sent until you sign in and switch the upload on.

**Status:** written without a Swift compiler and never tried against the real Tidepool servers (they
were not reachable from the cloud session that wrote it). The pure parts (PKCE, authorization and
token requests, time formats, datum building, batching, response parsing, the sync engine over a
fake transport) have unit tests (`TidepoolTests`) whose expected values come from a Python port of
the same logic. The CI is the first compiler.

## Where

Settings → Sharing and services → **Tidepool**. Sign in with **Sign in to Tidepool** (a system web
sheet opens on Tidepool's own login page; the app never sees the password). **Upload now** runs a
sync at once; **Send everything again** forgets the cursor and uploads the backfill window again.

## What is sent

One continuous Tidepool data set per account (deduplicator
`org.tidepool.deduplicator.dataset.delete.origin`, device tags `bgm`, `cgm`, `insulin-pump`),
created on the first upload and found again afterwards. Each datum carries `origin.id`, so a datum
that is sent again replaces itself instead of duplicating.

| xDrip4iOS | Tidepool `type` | Notes |
|---|---|---|
| Glucose reading | `cbg` | Whole mg/dL (`units: "mg/dL"`); values outside 20 to 600 mg/dL are not sent. Origin id is the reading's own id. |
| Blood glucose check | `smbg` (manual) | Whole mg/dL. Only with "Upload treatments". |
| Insulin | `bolus` (normal) | Units, at most 100 per datum. |
| Carbs | `food` | Net carbohydrate in grams, at most 1000. |

A treatment's origin id is a SHA-256 hash of its Core Data object URI, so editing an entry replaces
it in place and a changed Nightscout id does not create a duplicate. Deleted and temporary entries
are not sent.

Skipped on purpose: exercise, basal and temporary basal, notes, trend arrows, the bolus wizard,
calibrations and pump or Loop data.

## When it runs

iOS has no background timer. A sync is started from
`RootApplicationCoordinator.processNewGlucoseData` (foreground, or a Bluetooth background wake, with
a background task that is cancelled when iOS asks for the time back), **at most once every 15
minutes** (30 under Experimental features → Power saving). Nothing is sent while no reading arrives.

- **First run:** uploads the backfill window (1, 7, 14, 30 or 60 days; default 14) in day-long
  chunks, batches of at most 1000 datums. The cursor moves after each finished chunk, so an
  interrupted run continues where it stopped.
- **Later runs:** readings from 3 hours before the cursor (overlap, harmless because of the origin
  ids), treatments from the last 24 hours (edits and late entries).
- The window never reaches back more than 60 days.

## Sign-in and tokens

OpenID Connect (Keycloak) with authorization code and PKCE (S256) in `ASWebAuthenticationSession`,
scope `openid offline_access`. The session (access token, refresh token, expiry, user id) is one JSON
item in the Keychain (`kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`); the user id is the
`sub` of the userinfo answer, with the ID token's `sub` as fallback. The access token goes in the
`X-Tidepool-Session-Token` header, as xDrip+ does it.

- An expired token is refreshed before the request; a 401 forces one refresh and one retry.
- A refresh answered with `invalid_grant` means the sign-in is gone: the session is cleared and the
  screen says to sign in again. Other failures keep the session and are retried at the next sync.
- Sign out clears the Keychain item, forgets the cursor and revokes the refresh token (best effort).

### Which OAuth client

The app signs in as the **xDrip+ client** (`xdrip`, redirect `xdrip://callback/tidepool`), chosen by
the owner so that no separate registration with Tidepool is needed. Consequences to know about:

- Tidepool's consent page and the account's list of connected apps show the client xDrip+ registered,
  not this app. Tidepool could change or restrict that client at any time, and nothing here can
  detect it beforehand: the sign-in would simply be refused.
- If that happens (or the owner registers a client of their own), Advanced → **Client ID** and
  **Redirect address** override both values without a new build. An empty field means the default.
- Advanced also holds the **Server** (Tidepool, or the Tidepool test server for trying things out
  with a test account).

## Errors and recovery

- A batch answered 400, 413 or 422 is halved and sent again. A lone datum that is still refused is
  skipped and counted (shown in the status as "refused"); the search is limited to 40 extra requests
  per run, then the run stops and keeps its cursor, so the next run tries again.
- 403 or 404 on the data set (deleted on the Tidepool side) creates a new data set once.
- Network errors and 5xx answers keep the cursor; the status shows the last error and time.
- Response parsing accepts both a plain object and a `data`-wrapped one, because the exact shape of
  the data set answers could not be checked against the real service.

## Privacy and backups

The sync state (`tidepoolState`), the device id (`tidepoolDeviceId`) and the last e-mail
(`tidepoolLastEmail`) are excluded from backups; the session lives only in the Keychain of this
phone. The upload is off by default. Readings and treatments leave the phone only for the signed-in
Tidepool account.

## Not verified (first things to check on a phone)

- That Tidepool still accepts the `xdrip` client with the `xdrip://callback/tidepool` redirect.
- The `deviceManufacturers` value `xDrip4iOS` and the datum field names against Tidepool's current
  data model (the tests check what the code builds, not what the server accepts).
- That `X-Tidepool-Session-Token` with the OIDC access token is still accepted by `api.tidepool.org`.
- Large first uploads (60 days of one-minute readings is about 86 000 `cbg` datums, 87 requests).

## Files

- `xDrip/Managers/Tidepool/Tidepool.swift`: environments, time formats, datum builder, batching,
  PKCE and token maths, session and state stores, requests and response parser, client, sync engine,
  web authentication, `TidepoolManager`.
- `xDrip/SwiftUIViews/Settings/TidepoolSettingsView.swift`: the settings screen.
- `xDrip Tests/TidepoolTests.swift`: unit tests.
- Strings: `tidepool.*` keys in `SettingsViews.strings` (en and uk).
