# Nightscout API v3 for follower mode

Settings → Sharing and Services → Nightscout → More → **Use API v3** (follower with Nightscout as the data source only; off by default,
`UserDefaults.nightscoutFollowerUseApiV3`). Port of JugglucoNG `drivers/nightscout/NightscoutFollowerV3.kt`; the
implementation is `NightscoutFollowerV3` at the end of `xDrip/Managers/Nightscout/Endpoint+Nightscout.swift`.

**Uncompiled, never tried against a real Nightscout server.** The expected values in `NightscoutFollowerV3Tests` come from
running the unchanged JugglucoNG Kotlin file on the JVM (URL shapes, response envelope, server messages, and the bearer token
cache, which was exercised against a local HTTP server).

## What goes through v3

| Read | v1 (default) | v3 |
|---|---|---|
| Live glucose, every 15 s (`NightscoutFollowManager`) | `/api/v1/entries/sgv.json?count&find[date][$gte]` | `/api/v3/entries?limit&sort$desc=date&type$eq=sgv&date$gte` |
| History recovery and history import (`NightscoutImportService`) | `entries/sgv.json`, `treatments.json`, `devicestatus.json`, `profile` | `entries` (`date$gte/$lt`), `treatments` and `devicestatus` (`created_at$gte/$lt`), `profile` |
| Device status and profile of the AID follower, remote IOB (`NightscoutSyncManager.nightscoutRequest`, GET only) | `devicestatus?count`, `profile` | `devicestatus?limit&sort$desc=date&fields=_all`, `profile` |

**Stays on v1** on purpose: the treatment sync (it also uploads, edits and deletes, and keys every record on the v1 `_id`, which v3
does not return), every upload, the credentials check of a master phone, and the server status page. JugglucoNG imports treatments
read-only into its own journal and could move them to v3; this app cannot without a second identity scheme.

## How v3 differs, and what the code does about it

- **Paging**: `limit` instead of `count`, no `.json` suffix, newest first with `sort$desc=date`. A default server answers at most
  1000 documents (`API3_MAX_LIMIT`) and can refuse a larger `limit` (400), so every count is cut to 1000
  (`NightscoutFollowerV3.maximumLimit`); the history import judges "page is full, split the interval" against that cut.
- **Envelope**: the answer is `{"status": 200, "result": [...]}`. `unwrappedBody` takes it off; a body that already is an array passes
  through (JugglucoNG `arrayBody`). A deleted document (`isValid: false`) is skipped by the live follower.
- **Credentials**: the access token (the Token field) is exchanged once at `/api/v2/authorization/request/<token>` for a bearer JWT
  (`token`, `exp` in seconds) and sent as `Authorization: Bearer`. One cache slot (`NightscoutFollowerV3.tokens`) shared by every v3
  read, keyed by server and access token, trusted until 60 s before `exp` (30 minutes without `exp`), cleared when the follower
  configuration changes. A 401 on a cached bearer forgets that token and retries once with a new one (a server restart replaces the
  signing key). If the exchange fails the request still goes out with the token as `token` query item and the API secret as
  `api-secret` header, rather than with nothing.
- **API secret**: API v3 does not accept it. Without an access token only an open server (read access for everyone) can answer.
  The footer of the setting says so, and Test Connection answers "needs an access token" on a 401 without a token.
- **Identity**: v3 documents have `identifier`, no `_id` (for a document created through v1 they are the same string).
  `NightscoutProfileResponse` accepts either; the import's entry and treatment documents already read both. A treatment whose
  only time is `date` (milliseconds) is accepted by the import as a last resort.
- **Errors**: a refused read names the permission it wanted ("Missing permission api:entries:read"). `serverMessage` puts that sentence in
  the trace (category Nightscout follower or data management) and in the Test Connection alert; the token needs to be allowed to read
  entries, treatments and devicestatus.

## Test Connection

With the setting active, Settings → Sharing and Services → Nightscout → Test Connection exchanges the token (not from the cache) and reads the newest glucose
entry through v3: 200 is success, 401 "Token is not valid" (or "needs an access token" when the field is empty), 403 shows the server's
message, 404 says the server does not answer v3.

## Not done

- v3 `history` / `srvModified` incremental sync, v3 writes, `/api/v3/status`.
- Treatments through v3 (see above).
- JugglucoNG's "already a header value" secrets (`Bearer ...`, `token=...`, 40 hex digits): the app has separate API secret and token fields.
