# Outbound API: Telegram bot, JSON webhook and InfluxDB

xDrip4iOS can send every new glucose reading to a Telegram bot, to a web address of your own, as
a message you design, or to an InfluxDB database. The Telegram bot and the webhook are a port of the
"Outbound API" of JugglucoNG (`OutboundApi.kt`, `OutboundApiSettings.kt`), without the VK and Delta
Chat presets; the InfluxDB destination is a port of the xDrip+ InfluxDB uploader (see "InfluxDB"
below). Nothing is sent until you add a destination and switch it on.

**Status:** written without a Swift compiler and never tried against the real Telegram API, a
real webhook or a real InfluxDB server. The pure parts (template, trigger, interval, message editing,
validation, requests, response parsing, line protocol, the InfluxDB batch, the dispatcher over a fake
transport) have unit tests whose expected values come from a Python port of the same logic
(`tools/influx_line_protocol_reference.py` for InfluxDB).

## Where

Settings → Sharing and services → **Outbound API**. Add a destination with **Add a Telegram bot**,
**Add a JSON webhook** or **Add an InfluxDB database**. Each destination has its own switch, trigger
and interval, so one reading can go to several places.

Every destination has a **Send a test message** button. It sends the newest reading of the last 12
hours at once, whatever the trigger, the interval and the unchanged-value rule say, and shows
whether the server accepted it.

A destination can also receive the message of an unanswered alarm (switch **Send alarm escalations**),
with or without the readings: see `docs/alarm-escalation.md`.

## When a reading is sent

A reading is offered to the destinations when the app stores it: in the foreground, or during a
Bluetooth background wake (the app asks iOS for a few seconds of background time for the request).
The hook is in `RootApplicationCoordinator.processNewGlucoseData`, next to the Dexcom Share upload.
There is **no background timer** on iOS, so nothing is sent while no reading arrives.

For each destination that is on and complete, in this order (JugglucoNG order):

1. The reading must be usable (above 0 mg/dL) and at most 15 minutes old.
2. **Trigger**: *Every reading*, *Only when low* (at or below the low threshold), *Only when high*
   (at or above the high threshold) or *Only when low or high*. Both thresholds are inclusive and are
   edited in your glucose unit; they are stored in mg/dL, clamped to 1 to 600.
3. **Interval** (*At most every*, minutes): the time between the readings that were sent, taken from
   the readings' own time with 10 seconds of slack, so 5 minutes sends every reading of a sensor that
   reads every 5 minutes. 0 sends every reading. A reading already sent is never sent twice.
4. **Power saving** (Settings → Experimental features): while it applies and the value is not
   urgent (out of range), the interval is at least 5 minutes. Readings and alarms are not affected.

A send that fails is not repeated; the next reading is sent as usual (an InfluxDB write also carries
the readings it missed, see below). The state of each destination (last sent, last attempt, last
answer, last error) is shown on its screen.

## Telegram bot

Create a bot with @BotFather, paste its token, write to the bot (or add it to a group or channel)
and enter the chat id: a number (negative for groups and channels) or `@channelname`. Several chats
can be entered, separated by comma, semicolon or new line; each gets its own message.

Requests are `POST https://api.telegram.org/bot{token}/sendMessage` with `chat_id` and `text`
(JSON, text cut to 4096 characters). The token must look like `<digits>:<letters, digits, _ or ->`
so it cannot change the path of the URL.

- **Edit the last message** (default on, for 15 minutes, 1 to 60): inside that window the next
  reading edits the last message with `editMessageText` instead of posting a new one, so a chat does
  not fill with one message per reading. If Telegram answers "message is not modified" this counts
  as done; if the message is gone or cannot be edited, a new one is sent; after a rate limit
  (429) or a server error the message is kept for the next reading.
- **Skip a reading that did not change** (default 1 mg/dL, 0 to 100): inside the window a reading
  that differs from the shown value by less than this sends nothing, but keeps the message fresh.
  A test message is never skipped.
- **Note a gap in the readings**: JugglucoNG posts a "stale" and a "missed" message from a timer.
  iOS has no timer, so the silence is noticed when the **next** reading arrives: if the reading
  before it was received 10 minutes or more ago (*Stale after*) a note "Stale: no reading from
  HH:MM to HH:MM." is posted first, and after 15 minutes (*Missed after*) a "Missed readings" note.
  The reading after a note starts a new message instead of editing the one above the note. A phone
  that is off, or a sensor that never reconnects, therefore sends nothing at all.

## Custom JSON webhook

The reading is sent to the address with `POST`. The address and the headers are secrets (a
webhook URL often contains a key, a header often an `Authorization` value). Headers are one per line,
`Name: value`; a line without a name or value is ignored, and `Content-Type` is always
`application/json; charset=UTF-8`. Use `https`: iOS refuses plain `http` to most servers.

**Standard body** (when the body template is empty), schema `xdrip.outbound.glucose.v1`:

| Field | Meaning |
|---|---|
| `schema`, `type` | `xdrip.outbound.glucose.v1`, `glucose` |
| `destination_id`, `destination_preset` | the destination, `custom_json` |
| `event_id` | `{sensor}:{timestamp}:{mg/dL}`, stable for retries on your side |
| `test` | true for the test button |
| `app`, `sensor_id` | the app name, the sensor id |
| `timestamp` | time of the reading, milliseconds since 1970 |
| `glucose_mgdl`, `glucose_mmol` | rounded mg/dL, mmol/L with 2 decimals |
| `display_value`, `display_unit` | the value in your unit, and its unit |
| `trend`, `trend_arrow` | Nightscout trend name, arrow |
| `status` | `in_range`, `low` or `high` (against the trigger thresholds) |
| `message` | the rendered message template |
| `rate_mgdl_per_min`, `rate_mmol_per_min` | only when the app has a slope |

**Body template** (optional): a raw JSON text with placeholders, sent as it is. Values are escaped
for the inside of a JSON string, so put quotes around text values and none around numbers:
`{"bg": {mgdl}, "text": "{message}"}`. An invalid JSON template is the user's responsibility.

## InfluxDB

A port of the xDrip+ InfluxDB uploader (`influxdb/InfluxDBUploader.java`, NightscoutFoundation/xDrip).
It writes with the InfluxDB 1.x HTTP API, `POST {address}/write?db={database}[&rp={policy}]&precision=ms`,
and keeps the **measurements, tags, field names and field types of xDrip+**, so a database and the
Grafana dashboards that already exist for xDrip+ keep working. InfluxDB refuses a point that changes
the type of a field, so the types matter.

| Measurement | Tags | Fields |
|---|---|---|
| `glucose` | none | floats `value_mmol` (3 decimals), `value_mgdl` (2), `filtered`, `unfiltered` (raw value × 1000, as the Nightscout upload carries it), `delta` (change per 5 minutes, 3 decimals); integers `rssi` (always `100i`) and `noise` (always `1i`); string `direction` (Nightscout trend name, `NONE` when unknown) |
| `meter` | `device=xDrip-<device>`, `type=mbg` | float `mbg`, the fingerstick value in mg/dL |
| `calibration` | `device=xDrip-<device>`, `type=cal` | floats `slope` and `intercept` (`1000 / slope` and `-1000 × intercept / slope`, the same numbers as the Nightscout `cal` record), integer `scale` (`1i`) |

`filtered` and `unfiltered` are left out when a reading has no raw value, `delta` when it has no
slope. A calibration row that carries no curve (slope 0, written by sensors whose own value is used)
gets a `meter` point but no `calibration` point, as in xDrip+. The timestamp is the time of the
reading in milliseconds.

Settings of a destination: **Server address** (for example `http://192.168.1.20:8086`; a path in the
address is kept, so a server behind a reverse proxy works, and a trailing `/write` is not doubled),
**Database** (it must exist; the app never creates one), **Retention policy** (optional; empty writes
to the database's default policy, xDrip+ always names `autogen`), **User name** and **Password**
(optional, HTTP Basic), **Headers** (optional, one per line; an `Authorization: Token ...` header
replaces the Basic one, which is how a v1-compatible endpoint of an InfluxDB 2 server takes its token).
The address, user name, password and headers are secrets (Keychain). The write is not compressed
(xDrip+ turns on gzip), the batches are small.

**What one write carries.** A new InfluxDB destination has no interval (every reading) and trigger
"every reading". When a reading is due, the write carries:

- the new reading, and every earlier reading after `influxWrittenUntil`, the newest reading the server
  has accepted, up to the last 24 hours and at most 1500 readings (the newest ones). The trigger and the
  interval also apply to those earlier readings. The very first write of a destination is the newest
  reading only: nothing is written backwards.
- the calibrations (meter and calibration points) entered since the last accepted write (the first
  write looks 24 hours back).

So a write that failed, or a phone that was offline while the sensor went on, is made up by the next
successful write (xDrip+ queues uploads the same way). Writing the same point again only replaces
it. The cursor moves when the server accepted the write (204) or answered **400** (a point that
cannot be written, such as a field type conflict, would fail again forever; the error is shown on
the destination's screen). A wrong login (401/403), an unknown database (404), a rate limit, a server
error or no connection keep the cursor, so after the setting is fixed the missed readings follow.
**Send a test message** (here "Write the newest reading") writes the newest reading of the last 12
hours (the same point a normal write would make, so it is harmless) and never moves the cursor.

**Plain http.** Most home servers have no certificate. The app's Info.plist now has
`NSAllowsLocalNetworking`, so plain `http` works to an IP address or a `.local` / single-label host name
on your local network, and iOS shows its "local network" permission prompt the first time. Any other
server needs `https`.

**Differences from xDrip+:** no gzip; no `consistency=all`; the retention policy is optional;
`direction` is `NONE` (not `NOT COMPUTABLE`) for an unknown trend; `filtered` / `unfiltered` hold the
single raw value the app has (xDrip+ has two); `noise` is always 1; the readings are written when a
reading arrives (see "When a reading is sent"), there is no background timer. No Influx 2 native
`/api/v2/write` (use the v1 compatibility endpoint with a token header and a database mapped to a bucket).

## Message template and placeholders

Telegram and the webhook have a message template (Telegram: the text; webhook: `{message}`); an
InfluxDB destination has none. A `{name}` is
replaced when it is known; an unknown `{name}` stays as written; inserted values are never scanned
again. A name holds no brace or whitespace.

| Placeholder | Value |
|---|---|
| `{value}`, `{unit}` | in your unit (mg/dL integer, mmol/L one decimal), and the unit |
| `{mgdl}`, `{mmol}` | always mg/dL (integer) and mmol/L (2 decimals) |
| `{trend}`, `{trend_arrow}` | Nightscout trend name and arrow; both empty when the trend is unknown |
| `{rate_mgdl}`, `{rate_mmol}` | change per minute (1 and 3 decimals); empty without a slope |
| `{status}`, `{status_emoji}` | `in_range`, `low`, `high` and a green, red or yellow circle |
| `{time}`, `{timestamp}` | date and time of the reading in your region's short format, milliseconds since 1970 |
| `{sensor}`, `{event_id}`, `{recipient}`, `{test}` | sensor id, event id, the chat id (Telegram), `true` or `false` |
| `{raw}`, `{raw_mgdl}`, `{raw_mmol}` | the value as the sensor delivered it, before calibration, in your unit, mg/dL (integer) and mmol/L (2 decimals); empty without a glucose-like raw value (between 1 and 600 mg/dL: raw counts are left out) |
| `{iob}`, `{cob}` | insulin and carbohydrates on board as on the Home screen, 2 and 1 decimals (also `{journal_iob}`, `{journal_cob}`); `0.00` / `0.0` when nothing was logged, empty when the app cannot tell |
| `{temp}` | the sensor's skin temperature in °C with 1 decimal (Sibionics, at most 30 minutes from the reading), else empty |
| `{battery}` | the transmitter's battery as `87%`, or a Dexcom transmitter's voltage as `3.160 V`; empty when unknown |
| `{message}` | the rendered message template, only in a webhook body template |

Default Telegram text: `{status_emoji} {value} {unit} {trend_arrow} {time}`.

### Per insulin

Every insulin of the app's catalogue has five placeholders, named after its preset as in JugglucoNG: the
English preset name in lower case, every other run of characters replaced with `_` (`{fiasp}`,
`{novorapid_novolog_iob}`, `{lantus_basaglar_semglee_ago}`, `{humalog_mix_50_50_today}`,
`{rapid_acting_generic}`). The names do not change with the app's language. A logged dose belongs to the
insulin its notes name, else to the default rapid or basal insulin of Experimental features.

| Placeholder | Value |
|---|---|
| `{name}` | units of the last dose |
| `{name_time}`, `{name_ago}` | its time of day, and the minutes since it |
| `{name_iob}` | units still to act, from the insulin's own curve |
| `{name_today}` | units taken since midnight |

Without a dose the first three are empty; the last two read `0`. The curve of each insulin is used for
`{name_iob}`. `{iob}` is the value of the Home screen: with the experimental insulins on it comes from the
same curves, else from xDrip's ten-hour estimate, which can differ a little for a single insulin.

Treatments are read only for a template that names them, so a message with none of these costs nothing
extra. The standard webhook body and the InfluxDB points are unchanged: put a placeholder in a body template
to send these values. A message can then carry insulin and carbohydrate data to the server or chat you set.

## Storage and privacy

- The bot token, the webhook or database URL, the headers and the InfluxDB user name and password
  are stored in the Keychain, one item per destination (generic password, *after first unlock, this
  device only*, not synchronised), so a Bluetooth wake with the phone locked can still send.
- Everything else (name, chat id, templates, trigger, interval, InfluxDB database and retention
  policy) is JSON in UserDefaults (`outboundApiDestinations`); the delivery state (including the
  InfluxDB cursors) is in `outboundApiState`. Both keys are excluded from backups, and so are the secrets.
- A stored error text is redacted: the token, the URL, the headers' values, the user name and the password
  are replaced with `***`, because a server may echo what it was called with.
- Readings leave the phone only for destinations that are on. Telegram sees the messages you send
  to it; your webhook sees the body; your InfluxDB server sees the points.

## Code

| File | What |
|---|---|
| `xDrip/Managers/OutboundApi/OutboundApi.swift` | model, template, trigger, interval, planner, requests, parsers, InfluxDB line protocol and batch planner (`OutboundApiInflux`, `OutboundApiInfluxBatchPlanner`), Keychain store, dispatcher, `OutboundApiManager` |
| `xDrip/SwiftUIViews/Settings/OutboundApiSettingsView.swift` | the settings screens |
| `xDrip Tests/OutboundApiTests.swift` | unit tests |
| `tools/outbound_tokens_reference.py` | Python port of the per-insulin and extra placeholder rules |
| `tools/influx_line_protocol_reference.py` | Python port of the InfluxDB rules that produced the test numbers |
| `xDrip/Storyboards/{en,uk}.lproj/SettingsViews.strings` | strings, keys `outbound.*` |

The core types are plain values and thread-safe classes (`OutboundApiStore` takes a lock);
only `OutboundApiManager` runs on the main actor. Sending goes through the `OutboundApiTransport`
protocol, so the tests use a fake one.

## Not ported

- The VK and Delta Chat presets.
- Native InfluxDB 2 (`/api/v2/write`, org and bucket), gzip and `consistency=all`, and a "send history again from a
  date" action for InfluxDB (only the 24 hour backfill after a failed write).
- JugglucoNG placeholders `{auto*}`, `{sensor_gen}`, `{alarm}`, `{journal}` and `{journal_events}`, and its
  extra fields of the standard body.
- The timer-based stale and missed message (replaced by the note before the next reading, see above).
- Automatic retries of a failed send, and an Activity Log entry per send (the result is on the
  destination's screen and in the debug trace).
- Sending from the calibration-accepted path or while live downstream work is paused: only the
  normal new-reading path sends.
- JugglucoNG shows a flat arrow for an unknown trend; here `{trend_arrow}` is empty, because a flat
  arrow for a slope the app could not compute would be wrong.
