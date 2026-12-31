# Why the app stopped: gaps in readings at night

iOS can stop xDrip4iOS at any moment, for example to free memory, and it does not tell the app. A gap in
readings then has no explanation. **Settings → About xDrip4iO5 and Help → Activity Log** shows two things about it.

## How the previous run ended

Written right after **App started.**, only when the previous run did not close itself:

- **The phone restarted.**
- **The app was updated.**
- **The app ended without being closed:** iOS stopped it, it crashed, or it was swiped away in the app
  switcher. iOS does not say which.

The entry also gives the last time the app did anything, and how long before this start that was. The time is
saved at most every 30 seconds, so it is approximate. When iOS does tell the app that it is ending (for example
when you swipe it away while it still runs in the background), the log says **App was closed.** and no extra
entry follows.

## Reports from iOS

iOS sends the app a summary of the day before, at most once a day (Apple's MetricKit):

- how many times it ended the app and why: over the app memory limit, to free memory, because it stopped
  responding, too much CPU in the background, a file lock held while suspended, a background task that ran too
  long, a crash, or another abnormal exit;
- freezes of the app, with the longest one.

A report covers the period written in the entry, which need not be the night you are looking at. The Activity
Log keeps 24 hours, so copy or share it soon after a gap. The same lines are in the developer trace that an
Issue Report attaches.

Not yet tried on a phone, and iOS sends these reports on its own schedule, so it cannot be asked for one.
