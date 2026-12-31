# LibreView upload (LibreLinkUp followers)

Sends the readings of a Libre 2 / 2 Plus (EU) or Libre 3 / 3 Plus sensor that is connected to this app to your own
LibreView account, so the people you invited in LibreLinkUp can follow them.

**Status: never tried against LibreView, a sensor or a phone.** It is unofficial: it speaks to LibreView the way
Juggluco does, presenting itself as Abbott's Android app. Abbott can change or block it at any time, and it may be
against Abbott's terms of use.

## Setting it up

1. You need a LibreView account, the one Abbott's LibreLink app signs in with. Invite your followers in Abbott's app
   first: switching the upload on may sign that app out.
2. **Settings → Sharing and Services → LibreView**: enter the e-mail and password, then **Save sign-in**.
3. Switch on **Upload to LibreView** and confirm.

## What is sent

- Only readings of a Libre 2 or Libre 3 sensor that this app connects to itself (not through MiaoMiao or Bubble, not in
  follower mode). Readings of any other sensor are never sent.
- The upload starts when you switch it on. Readings from before are not sent.
- After each new reading, the newest one as the current value (if it is at most 5 minutes old) and the sensor's history
  since the last upload: 15-minute averages for Libre 2, a value every 5 minutes for Libre 3. The values are the ones the
  app shows and sends to Nightscout, calibration included.
- The first upload of a sensor makes it the account's active sensor and sends its start time.
- Not sent: insulin, food, notes, fingersticks, ketones, alarms, scans.

## When it uploads

- While the app receives readings, in the foreground or during a Bluetooth wake, at most every 30 seconds (every
  5 minutes while power saving is active and glucose is in your target range). Followers see current values only while
  the phone keeps receiving readings and has a connection.
- Network and server errors are retried with waits growing from 1 to 15 minutes. If LibreView locks the account, the
  app waits as long as LibreView says. A refused sign-in stops the upload until you press
  **Try again at the next reading**.
- If LibreView says the account is used on another device, this app takes it over (as Abbott's app does on a new
  phone), which signs Abbott's app out.

## Take care

- Don't send the same period from two apps (Abbott's app and this one, or two phones).
- The app cannot delete what it has sent.

## Server

For Libre 2, Abbott publishes a configuration per region. **Automatic** takes FR for mg/dL and GB for mmol/L, as
Juggluco does; choose another if the upload is refused. The list is Juggluco's (GB, FR, NL, PL, RU); accounts of other
regions, the US included, may be refused. Libre 3 has a single configuration.

## Privacy

The e-mail, password, token and the device id the app registers are kept in the Keychain of this iPhone (readable after
its first unlock, so a Bluetooth wake can upload) and are not part of backups; for Libre 3 also the name and date of
birth LibreView returns at sign-in, which the sensor registration sends back. What was sent is remembered in the app's
settings, also outside backups. The app's log records only that an upload happened or failed, with LibreView's error
codes. Requests go to Abbott's servers over https and follow no redirect.

## Where the behaviour comes from

`Common/src/main/cpp/net/libreview/` and `Common/src/mobile/java/tk/glucodata/Libreview.java` of
[ctqvva/Glucy](https://github.com/ctqvva/Glucy) (formerly JugglucoNG) at `966b652`. The record numbers, history
averaging and timestamps in the tests come from running its unchanged C++ (`tools/libreview_reference/run.py`).
