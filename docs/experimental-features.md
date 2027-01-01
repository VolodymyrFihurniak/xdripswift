# Experimental features

Settings → **Experimental features**. The screen starts with what is on for you, then up to four simple switches worth trying and
the recommended set, then every theme; the search field looks only through these screens. Everything here is off by default except the chart cursor, the
lowest and highest values and the likely range around readings, and mostly changes the main chart on
the Home screen; where a feature reaches widgets, the watch, alerts or Nightscout, its section says so. AID sharing never gets a different glucose value
(the Trend engine below changes only the trend direction that goes with it). The models are
ported from JugglucoNG (see `THIRD_PARTY_NOTICES.md`).

The list is grouped by theme, one row each, and a row opens a screen where every switch has its own
section and a footer that explains it in full:

- **Recommended set** (a button, see below);
- **Chart and Home**: Glucose on the chart, Chart cursor, Lowest and highest values, Likely range around readings,
  Sensor day counter;
- **Trend**: Trend engine and its causal filter;
- **Glucose prediction** (with Dose hints);
- **Treatments and devices**: Insulins, Insulin pens (NFC), Glucose meters (Bluetooth), IOB and COB
  through Nightscout, Food photo, Dose calculator, Apple Health activity;
- **Alarms** (with Quiet window and Smart alarms), **Restricted mode**, **Power saving**.

The Settings search finds every one of these rows and opens the screen that holds it.

## Recommended set

**Recommended set → Turn on** (`ExperimentalRecommendedSet`, after a confirmation) switches on
what only shows or checks more: prediction with the adaptive forecast, Record accuracy, Combine
by accuracy, Show likely range, the insulin activity, the chart cursor, the uncertainty ribbon,
Consider IOB and recent glucose for the predicted low, and Automatic power saving. Alarms, dose
hints, Nightscout uploads, the chart style, quiet window and restricted mode are left alone.

## Sensor day counter

**Sensor day counter** (Chart and Home → Sensor, `SensorDayCounter`, JugglucoNG `ManagedSensorStatusPolicy`) shows the
sensor's age on Home as "Day N / T" instead of days and hours (not while Home counts down). T is
the lifetime rounded to the nearest whole day, so a Libre 2 Plus (15 days + 12 hours) reads 16
and a Libre 2 (14 days + 12 hours) 15, as in JugglucoNG; the real end is unchanged. A reminder
before the end already exists: Settings → Alerts and Notifications → Alerts → Sensor ending soon (24 hours by default).

## Trend engine

**Trend engine** (Trend, `TrendEngine`, JugglucoNG `TrendEngine`; UserDefaults `experimentalTrendEngine`, off by
default) replaces how the trend slope, and so the arrow, of the readings of **any sensor this phone
reads** is calculated, as JugglucoNG does for every sensor. It does nothing in follower mode.

xDrip's own slope compares a reading with the nearest older one that is at least four minutes
away, which at one reading a minute is one noisy pair. The engine instead fits a line through the
recent readings:

- the window is scaled to the sensor's measured reading interval (median of the last twelve gaps):
  `20 min * cbrt(interval / 5 min)`, kept within 8 and 25 minutes, so about 12 minutes at one
  reading a minute and 20 at five;
- the least-squares fit weights each reading by `exp(-age / (5 intervals))`, so a sharp turn off
  a plateau is not averaged against the plateau it just left;
- a jump of more than 20 mg/dL a minute between neighbours (a calibration step) ends the window;
- readings of 0 or above 600 mg/dL are not readings and are dropped first; fewer than two left
  means no trend, and xDrip's own slope stays.

The velocity (mg/dL a minute) is stored as the reading's slope (`calculatedValueSlope`, per
millisecond) in the same post-processing pass that already recalculates slopes
(`BgPostProcessingManager.recomputeSlopes`), so every surface that shows the arrow (Home, the
notification, widgets, Live Activity, watch, Nightscout and Loop direction) follows it.
Readings the "5-minute readings" option hides keep their own slope but still feed the engine as
measurements. The last 30 minutes of readings are recalculated with the next reading after the
switch is turned on or off, which also replaces those readings' direction in Nightscout once.

What it never touches: the stored glucose value, what is uploaded or shared as a value (Nightscout,
Apple Health, Dexcom Share, Loop, calendar, watch), Fast Drop / Fast Rise (they compare the last
two readings) and the delta. The trend that travels with a reading (the direction in Nightscout,
the trend shared with Loop) is the stored slope, so it follows the engine. The arrow keeps xDrip's
thresholds (a double arrow above 3.5 mg/dL a minute), not JugglucoNG's (above 2): the stored slope
stays a true rate, and Nightscout and Loop read the same direction names as before. JugglucoNG's
rotation of the arrow (`TrendArrowAngle`) is not ported, because xDrip draws arrow glyphs.

**Trend engine: causal filter** (`experimentalTrendEngineCausalFilter`, off by default, needs the
trend engine) is JugglucoNG's `CausalGlucoseFilter`, a level-and-trend Kalman filter that only
looks back one hour: the readings are first replaced by their filtered estimates, and the
engine's regression reads that series. In JugglucoNG the same filter can also replace the
displayed value; here it does not. A filtered value is never stored, shown or uploaded, because
the value is what insulin decisions and every follower read, and a different value for the same
minute on the phone and in Nightscout would be worse than a noisier newest one. xDrip's own
Glucose Smoothing (post processing) already exists for those who want a smoother value. The filter
adds some lag to the trend, which is why it is a separate switch.

Verified against JugglucoNG's Kotlin run on the JVM (see `ExperimentalFeaturesTests`,
`TrendEngineTests`); not yet tried with a real sensor.

## Glucose on the chart

**Points** is xDrip's usual one dot per reading. **Line** joins the readings in their range
colour, as JugglucoNG does. The line breaks where two readings are more than 17 minutes apart
(JugglucoNG `GlucoseChartGap`), so missing data still looks missing.

The choice also applies to the small overview chart under the main chart, the day chart in
Statistics, the alarm screen, the chart in an alarm notification (iPhone and Apple Watch), the
chart Siri shows when asked for the glucose level, the home screen and lock screen widgets, the Live
Activity (Dynamic Island, Smart Stack and CarPlay included), the watch app and the rotated
day-comparison chart (landscape, and the iPad AGP view). Companions pick it up with the next
reading, and an alarm notification uses the choice made when it was raised.

**Likely range around readings** (on by default, as in JugglucoNG) draws a faint band around the
readings of a Sibionics sensor on the Adaptive V2 glucose model: the estimator's 90 % interval for
each minute. It is the model's own probability, not a measured accuracy. The band keeps its width
and follows the reading drawn (so a calibration moves it with the line), breaks where a reading has
no interval or at a 17-minute gap, and is kept for 36 hours. Stock readings and other sensors have
no band. Main chart only; readings, alarms and uploads are unchanged.

## Lowest and highest values

On the iPhone's Home screen the two values stand beside the line, above the highest reading and below the lowest, or next
to it where the line or another label is in the way. The rest of this section is the iPad's chart.

Glucy's min and max indicators (`DashboardChart` `drawIndicator`), on by default. The main chart shows the highest and
the lowest reading of the time range on screen: each value at the left edge of the plot, with a dashed line to the first
reading that had it. They follow panning and zooming. Forecasts, original readings, calibrations and fingersticks do not
count. A flat window where both read the same shows one value.

A value moves off its line, above the highest reading or below the lowest, when the reading would be hidden under it,
and two values of nearly equal lines move apart. The cards at the top left of the chart (warnings, dose hint, Apple Health
legend) and the IOB and COB capsules start to the right of the values. Widgets, Live Activity, the watch and the landscape
view do not show them.

## Workout, sensor start and site change marks

Glucy's activity ribbon and event lines, on by default. Charts that show treatments also show:

- an exercise entry of a minute or more, as a bar near the top from its start to its end. A higher intensity makes a
  thicker, stronger bar, and a long enough bar has its minutes written under it;
- a new sensor, as a dashed line with an icon: the app's own sensor start or a "Sensor Start" treatment (two reports
  within 30 minutes count as one);
- an infusion site change, as a dashed line with its own icon.

## Glucose colours and dot size

Glucy's glucose colours, under **Chart and Home → Colours and dot size**. Choose a palette (Standard, Muted, Vibrant,
Aurora, GDH, or a colour-blind friendly one built from Okabe and Ito's colours), or change any of the five bands (urgent
low, low, in range, high, urgent high). Choosing a palette drops your own colours. Which value falls into which band
does not change.

The colours reach the chart, the current value on Home, the readings list, the contact image, the widgets, the Live
Activity, the notification charts, the watch app and its complication. The **dot size** (50 to 200 %) changes the main
chart only.

## Jump to a date

A calendar button on the main chart, on by default. Pick a day between the first reading and today and the chart shows
the middle of that day. **Now** returns to the current reading.

## Quick log button

A **+** button on Home that opens a new treatment, the same entry as on the Treatments tab. On by default
(Glucy has it off by default). On the iPhone it opens the entry panel.

## Entry panel

On the iPhone a new treatment opens as a short panel at the bottom of the screen. On Home the chart stays visible above it
and can still be moved, and the entry is marked on it with a dashed line, at its time. No setting.

- **Type.** The name at the top is a menu of all seven types. It starts with a bolus. Another type starts an empty entry; a
  time you picked stays.
- **Amount.** Drag the ruler or tap the number and type it. The ruler moves by the step your own entries use (see
  [Amount assist](#amount-assist)), half or whole units for a basal injection and 5 minutes for exercise. It stops where the
  finger leaves it. It ends at 50 U, 150 U for a basal injection, 300 g and 600 minutes. A bolus, carbs or exercise above
  that can be typed. A glucose check, ketones and a note are typed.
- **Chips.** The time (now, 10 to 60 minutes ago, or any other), **Usual**, the insulin, **Food** and **Photo** for carbs, the
  intensity of exercise. They move sideways when they do not fit.
- **The line above the button** tells what to know before saving: carbs without a bolus, the dose calculator's suggestion or
  warning, or why the amount is not accepted. A tap on the calculator's line opens the form, where its insulin can be added.
- **Save** names the type and the amount, as in "Save bolus 3.5 U". It stays grey until the entry can be saved.
- **The microphone** opens [dictation](treatment-dictation.md).
- **More** opens the full form with what is already entered: protein and fat, the food list, the dose calculator, notes and
  who entered it. The arrow at the top left goes back to the panel.

An entry that exists already, the iPad, the largest text sizes and an iPhone on its side use the full form. The phone stays
upright while the panel is open over Home.

## Chart cursor

JugglucoNG's scrub cursor, on by default. Touch the glucose line (within 26 points; JugglucoNG
uses 32 dp), or hold a finger still anywhere on the main chart for 0.4 s, then slide. A thin
vertical line and a ring mark the nearest reading within 15 minutes, or the forecast point to
the right of the newest reading. A card above the chart shows:

- the time (with the weekday when it is not today) and the glucose;
- IOB and every insulin still on board at that moment, with the experimental insulins on;
  otherwise xDrip's own IOB and COB when the Treatments curves are shown;
- the bolus, basal injection and carbs logged at that moment.

The cursor stays after the finger lifts; the next touch, a pinch or a double tap clears it.
Each new reading under the finger gives a light haptic tick.

## Glucose prediction

A dashed line to the right of the main chart, for 1–4 hours (default 2). It is JugglucoNG's
`GlucosePredictionKernel`:

- it starts at the newest reading, and only if that reading is at most 15 minutes old;
- **Follow the trend** adds the recent slope that the logged treatments do not explain
  (least squares over up to 10 readings in the last 45 minutes, at most 3 mg/dL or
  0.16 mmol/L a minute), fading as `t·e^(−t/70)`;
- a slow pull toward the middle of the low/high range: 18 % of the distance over about 4 hours;
- the effect of logged treatments from the last 36 hours:
  - carbs: `grams ÷ carb ratio × sensitivity`, absorbed along a smoothstep over
    `grams ÷ absorption rate` (30 minutes to 6 hours);
  - boluses: `units × sensitivity`, delivered along the insulin's action curve;
  - exercise: JugglucoNG's unknown-intensity drop for the logged duration;
  - basal and premixed insulins are not counted, as in JugglucoNG presets.

Defaults are JugglucoNG's: sensitivity 54 mg/dL (3.0 mmol/L) per unit, carb ratio 10 g/U,
absorption 35 g/h. It is an estimate for orientation, never a dosing tool.

While **Show prediction** is on, the forecast is also drawn on the medium and large widgets, the
Live Activity and the watch chart. It travels as a start time plus five-minute values, so the
Live Activity payload stays small; data from older builds decodes without it. The landscape view
is a day-by-day AGP comparison, not a live chart, so it does not show the forecast.

Model refinements (JugglucoNG `PredictionModelProfile`, `JournalHumanProfile`, `JournalFoodMath`):

- **Time-of-day periods**: up to seven start times after midnight, each with its own sensitivity,
  carb ratio and absorption. Each treatment uses the values in force when it was logged.
- **Body weight** (10–400 kg, optional): the curves of Fiasp and Levemir, the two insulins measured
  per kilogram at more than one dose, are interpolated at `units ÷ weight` instead of the study's
  reference dose. It changes nothing for other insulins.
- **Weight from Apple Health** (off by default, the switch under Body weight; Glucy's Health Connect
  weight import): the newest weigh-in of the last 30 days (10–400 kg) is written into Body weight,
  which then reads "… kg, Apple Health". It is read when the app opens, with new glucose readings at
  most every five minutes, and when the switch is turned on. Each weigh-in is applied once, so a
  weight you type stays until a newer weigh-in; turning the switch off keeps the last value. Only
  the newest weigh-in is looked at, and deleting it in Apple Health changes nothing here. iOS never
  says whether reading was allowed: if nothing appears, open Settings → Health → Data Access &
  Devices → xDrip and allow Weight. Uncompiled, never tried on a phone.
- **Protein and fat**: with the switch on, the treatment editor asks for protein and fat on a
  carb entry (stored in its notes as `P:20 F:15`). They add a delayed carb-equivalent rise:
  fat-protein units `(4·protein + 9·fat) ÷ 100`, 30–65 % of 10 g per unit, starting 50–110 min
  after the meal and lasting 90–480 min.
- **Exercise intensity**: the editor offers light, moderate or intense (notes `intensity:light`),
  scaling the drop by 0.35, 0.65 or 1; not set keeps 0.5.

### On the screen

Settings → Experimental features → Glucose prediction shows the last three hours with the forecast the Home chart draws now,
the forecast length, and **Can you trust it**: the mean error of the drawn forecast at the longest scored time up to that length
(15, 30, 60 or 120 minutes), once at least 36 forecasts were compared. It comes from the hourly summary of Record accuracy,
which is now computed whenever recording is on. Under **More** are learning, body weight and times of day; predicted alerts;
dose hints; and the Nightscout upload.

### Adaptive prediction

JugglucoNG's adaptive ("personal") forecast (`AdaptiveGlucoseForecast`), off by default. It
learns from your own readings what the standard model assumes: how much of the recent movement
tends to carry on, and how strongly glucose drifts back toward your own average.

- One ridge regression (λ = 1) per horizon, every 5 minutes out to 2 hours, predicting the
  change from the current reading. Eight features from CGM history only: the change over the
  last 5, 15, 30 and 60 minutes, the distance from the 24-hour mean, the level and the time of
  day.
- Fork extension: three more features from logged treatments, read through the standard
  model's treatment curves and settings (`AdaptiveTreatmentFeatures`): the insulin effect still
  to come within 6 hours, the carb effect still to come (protein and fat when those are on), and
  every treatment's effect over the next 30 minutes, all in mg/dL. Only treatments logged at or
  before the moment count. On JugglucoNG's data treatments made the model worse, so the model
  with them is kept only when its holdout error beats the CGM-only model's; with less than four
  days, or no treatment in the window, the CGM-only model is kept. Changing the carb ratio,
  sensitivity, absorption, insulins, body weight, periods or macros relearns a model that reads
  treatments. **Learned model** then says "with insulin and carbs".
- Trained on the last 28 days on a 5-minute grid, from the displayed value; it needs 576 rows
  (two days) before it answers. A value is never read across a sensor change or a gap longer
  than 2.5 readings, and the hour behind a reading must be continuous, so a new sensor's first
  hour and the hour after a gap have no adaptive forecast.
- With four days or more, the last two days are held back once: if the model's 30-minute error
  there is more than 2 % worse than assuming no change, it is not used.
- It relearns once a day on a background queue (after a new reading, or when the chart asks);
  a fit that found too little data is retried after six hours. **Relearn now** forgets the model.
  The model is stored in the app's settings; **Learned model** shows learning, learned from N
  days, or not better than no change yet.
- Drawn dotted, at most 2 hours ahead, also on widgets, Live Activity and the watch. When it
  cannot answer, the standard forecast without the trend momentum is drawn instead, as
  JugglucoNG does. The predicted low alert and the Nightscout upload always use the standard
  forecast; the chart cursor reads whichever is drawn.
- With **Record accuracy** on, the adaptive forecast from the same reading is recorded too, and
  **Prediction accuracy** shows the two side by side.
- **Combine by accuracy** (fork extension, needs Record accuracy): the adaptive and the standard
  forecast (with the trend, as recorded) are mixed horizon by horizon, each weighted by the
  inverse of its recorded mean square error (`ForecastBlend`); weights between 15, 30, 60 and
  120 minutes are interpolated, held flat outside. It needs 36 scored forecasts of each at every
  horizon (`PredictionAccuracySummary`, recomputed at most hourly on the recorder's queue and kept
  in UserDefaults `experimentalPredictionAccuracySummary`); until then the adaptive one alone is
  drawn. The combined forecast is recorded as model `blend` and shown in Prediction accuracy.

### Prediction accuracy

**Show likely range** (fork extension) draws a faint band around the drawn forecast: the forecast
plus the 10th and 90th percentile of that forecast's recorded error (actual − forecast) at 15, 30,
60 and 120 minutes, interpolated, growing from zero at the reading and with the square root of
time beyond two hours (`PredictionRange`). Main chart only; needs 36 scored forecasts per horizon.

**Record accuracy** keeps the forecast every five minutes for 14 days (a file in Application
Support) and **Prediction accuracy** compares it with the glucose that followed, as JugglucoNG's
prediction analysis does: for 15, 30, 60 and 120 minutes ahead it shows the mean absolute error,
the bias (positive means the forecast ran high) and the error of simply assuming no change.
Readings are interpolated across gaps of at most 2.5 reading intervals (6–20 minutes). A horizon
needs at least 36 compared forecasts before it says much.

**Past forecasts** (Prediction accuracy → Past forecasts, JugglucoNG's prediction inspector) shows
one recorded forecast at a time over the hour before and the two hours after it: the readings that
followed (solid), the standard forecast (dashed) and the adaptive one (dotted), and a table of what
each said at 15, 30, 60 and 120 minutes against the glucose then (waiting / no reading when there is
none yet). Arrows step to earlier and later forecasts.

### Nightscout

**Upload to Nightscout** sends the forecast every five minutes as an OpenAPS-style devicestatus
(`openaps.suggested.predBGs.IOB`, five-minute steps from the newest reading), the way AAPS does,
so Nightscout's forecast lines show it with the openaps plugin enabled. It is unavailable while
xDrip follows an AID's status from Nightscout, so the AID's own lines stay the only ones. Boluses
upload the chosen insulin as `notes`, carb entries their `protein` and `fat`, exercise its
intensity note.

For IOB and COB as such, see [IOB and COB through Nightscout](#iob-and-cob-through-nightscout).

### Suggest from history

Glucose prediction → Model → **Suggest from history** (`TherapyParameterEstimator`, fork
extension) reads the last 28 days and estimates, per model period, the insulin sensitivity from
clean corrections (a lone bolus ≥ 0.5 U from ≥ 120 mg/dL, no carbs, exercise or other insulin from
3 h before to 4 h after: drop over 4 h ÷ (units × delivered share)) and the carb ratio from clean
meals (carbs within 30 min, bolused within 30 min, nothing else from 3 h before to 5 h after;
solved from the 5-hour change with the period's sensitivity). Readings must be continuous (gaps
≤ 20 min) and stay ≥ 70 mg/dL. A suggestion is the median of at least three events within the
settings' ranges; **Use** writes it into the single value or that period. Nothing changes on its own.

### Predicted low alert

Settings → Alerts and Notifications → Alerts → **Predicted Low** (off by default) warns before a low: it fires when the
forecast falls below the alarm value within the lead time (15–45 minutes, default 20, set in
Experimental features → Glucose prediction → Predicted alerts) while glucose is still above that value. Once glucose
is below it, the ordinary Low alarm takes over. Sound, schedule and snooze work as for every alarm.
The alert uses the prediction model even when the forecast is not drawn on the chart.

### Predicted high alert

Settings → Alerts and Notifications → Alerts → **Predicted High** (`AlertKind.predictedHigh`, raw value 17, off by default;
JugglucoNG PRE_HIGH) is the mirror image: the forecast rises above the alarm value within its own
lead time (default 30 minutes) while glucose is still at or below it. A current High or Very High
wins. **Quiet while insulin covers the rise** (JugglucoNG `ForecastIobCoverage`, factor 1; off by
default as there) keeps it silent while classic IOB (every unit still to act, a bolus before its
onset included) × sensitivity is at least the projected overshoot. It never applies to the predicted
low. Fast Rise and Predicted High share the same-direction rule as Fast Drop and Predicted Low.

## Insulins

Settings → Experimental features → Treatments and devices → **Insulins**. Each insulin has its own action curve from JugglucoNG's catalogue (model version 3): Fiasp,
Lyumjev (dose-dependent), NovoRapid/NovoLog, Humalog, Apidra, regular, NPH, Lantus, Toujeo,
Levemir, Tresiba, Awiqli, U-500, Ryzodeg and the premixes. Without a body weight, curves measured
per kilogram use the study's reference dose (see Body weight under Glucose prediction).

- A bolus or basal injection uses the insulin named in its notes ("Tresiba", "NovoRapid",
  "Humalog Mix 25", Ukrainian names too). With the feature on, the treatment editor offers a
  picker for boluses and a list for basal injections. Otherwise the default bolus insulin
  (initially the Treatments insulin type) or basal insulin applies.
- **Show insulin activity on the chart** draws how fast each insulin is working, in units per
  hour, as coloured layers stacked along the bottom (JugglucoNG `InsulinActivityStack`). One
  dose's layer adds up to the dose. Steady-state curves (Toujeo, Tresiba) are reduced to one
  daily dose as `S(t) − S(t + 24 h)`. A curve ends where its source stopped measuring.
- **Insulin on board** (JugglucoNG `JournalIobMath`): each dose's remaining units are the share
  of its action curve still to come, all of it at the injection and none once the curve ends.
  The shapes are the chart band's, so what is left matches the area still to be drawn. The blue
  [IOB capsule](user-guide/features.md#iob-and-cob-on-home) on the main chart shows IOB of the rapid
  insulins (the ones that count toward the forecast); a tap lists each insulin with its colour, units
  and when its last dose stops acting, with eIOB and the basal insulin still on board. The chart
  cursor shows the same at any moment.
- On the chart, a basal injection sits on the bolus row and is moved sideways when a bolus
  marker would cover it. The treatment editor and the Treatments filters list basal right
  after bolus.
- With the insulin layers on, xDrip's own IOB follows these curves everywhere: the Apple Watch, Live
  Activity, glucose notification, Outbound API `{iob}` and the landscape chart show the capsule's
  number. NPH and regular insulin count in it, long-acting basal insulin does not. The insulin type of
  the Treatments settings then only picks the curve of a dose that names no insulin, until a bolus
  insulin is chosen here. A pump's or AID system's IOB, and COB, are unchanged.

### Custom insulins

Settings → Experimental features → Treatments and devices → Insulins → **Custom insulins** adds
your own insulin: a name, bolus or basal, and when its action starts, peaks and ends (up to 24 hours
for one counted in IOB and the forecast, up to 14 days otherwise). The screen draws the curve as you
type. JugglucoNG builds such curves the same way (`buildTimingCurve`); a basal insulin gets a
flatter shoulder and tail. The curve comes from your three numbers, not from a study, and applies to
every dose size.

- A custom insulin is offered next to the built-in ones: as a default, in the bolus picker, the
  basal list and for a pen. A dose names it in its notes, as with a built-in insulin, and the whole
  name has to be there.
- A change applies to the doses already logged. A renamed insulin still answers to its old names.
- Swipe to delete: it leaves the pickers, and the doses logged with it keep its curve. Adding an
  insulin with the same name brings it back.
- Up to 20 insulins. They are part of the settings backup.

## Power saving

Settings → Experimental features → **Power saving**: Off (default), On, or Automatic (while iPhone
Low Power Mode is on or the battery is at 25 % or less). Nothing is saved while the phone charges.
While it saves:

- Nightscout, Apple Health and Dexcom Share take one reading per five minutes instead of every
  reading (the "every reading" toggles are kept and apply again afterwards);
- the Live Activity and the widgets refresh at most every five minutes, at once when the newest
  reading is at or outside the low/high marks;
- the Home chart redraws xDrip's IOB/COB, the forecast and the insulin layers every five minutes
  instead of every minute (a new reading still redraws the forecast);
- the adaptive prediction does not relearn until the phone charges.

Readings, alarms (the predicted low alert included), the watch and the Nightscout forecast upload
are never slowed down.

## Basal insulin and the chart

A basal injection is stored with Nightscout's Note event type. Before this fork's fix it was taken
for an imported note once uploaded, so Tresiba and the other basal insulins had no activity layer
and no insulin on board. Basal injections now always count. With the insulin layers on, xDrip's
own IOB curve is not drawn (it covered them in the same colour); COB stays.

## Additions from JugglucoNG 1.2–1.3

- **Predicted low: Consider IOB and recent glucose** (JugglucoNG `ForecastLowConfidencePolicy`,
  off by default). The alert then needs a falling trend (at least 0.5 mg/dL a minute over the
  last ten minutes) and carbs on board that do not cover the shortfall. It alerts at once within
  15 mg/dL of the value, when the current rate reaches it within ten minutes, or when insulin
  acting in the next 30 minutes explains half the distance (and 10 mg/dL). With no insulin on
  board, a fall that only returns from a recent rise (quiet five-minute baseline, then at least
  15 mg/dL up in 3–15 minutes) waits while glucose is above baseline − 3 mg/dL. Otherwise two
  readings a minute apart must agree. Low and Very Low are untouched.
- **Alarms** screen: *No High alarm while falling* (High stays quiet while glucose falls by
  0.5 mg/dL a minute or more; Very High always alarms) and *Notify when signal is restored* (one
  silent notification when readings return after a gap as long as the Missed Reading delay, or 30 min).
- **eIOB** in the IOB capsule's list: IOB weighted by how hard each dose is acting now.
- **Nightscout**: the forecast devicestatus also carries `openaps.iob.iob` and `suggested.COB`
  from the logged treatments. IOB, eIOB and COB can also be exchanged on their own, see
  [IOB and COB through Nightscout](#iob-and-cob-through-nightscout).
- **Grouped markers**: boluses (and carbs) closer together than a marker's width are drawn as one
  marker with their total and count, e.g. `7.5 ×3`.
- Sibionics battery level is read and shown for Sibionics 2 only, as JugglucoNG does.

Sensor expiry already has two alarms upstream (Sensor Ending Soon, Expected Expiry), so
JugglucoNG's multiple expiry warnings were not ported.

## Alarm episodes

Settings → Experimental features → Alarms, all off by default (adapted from JugglucoNG's alert
episodes to xDrip's snooze-based alarms):

- **End snooze when back in range** — a snoozed Low, Very Low, High or Very High alarm is unsnoozed
  once glucose is at least 9 mg/dL (0.5 mmol/L) back on the safe side of its value. A second low
  an hour after the first then alarms at once instead of waiting out the old snooze. The margin
  keeps a value hovering on the limit from re-alarming; Snooze All is not affected.
- **Fast change alarms once per episode** — Fast Drop and Fast Rise alarm once, then stay quiet
  until a reading no longer meets their condition.
- **Fast change over 5-minute intervals** (JugglucoNG GDH delta alarm, off by default, 2–6
  intervals) — Fast Drop and Fast Rise alarm only when the change per 5 minutes has passed their
  value for that many 5-minute intervals in a row and glucose is past their trigger level. The
  change is scaled to 5 minutes, so a 1-minute sensor (Libre 2, Sibionics) and a 5-minute sensor
  mean the same; a change in the other direction, a gap over 20 minutes or a slower interval starts
  over. Off keeps upstream's comparison of the last two readings.
- **Fast Drop and predicted low: one alarm** (5–30 minutes, off by default) — the two alarms describe
  the same fall. Once one of them has fired and been snoozed, the other stays quiet for the chosen
  time. Low and Very Low are never held back.

## Smart alarms

Settings → Experimental features → Alarms → **Smart alarms** (`experimentalSmartAlerting`, off by default; xDrip+
"smart alerting", `BgReading.trendingToAlertEnd`). A **Low** or **High** alarm is not raised while glucose is already
moving back out of its zone: it would only announce something that is resolving.

- Low is skipped when glucose has risen by **more than 4 mg/dL in the last 5 minutes or more than 10 in the last 10**;
  High when it has fallen by **more than 1 mg/dL in 5 minutes or more than 2 in 10** (xDrip+'s numbers, strict `>`).
  The High limits are small on purpose, as in xDrip+: a High is skipped as soon as glucose falls at all.
- **Urgent Low and Urgent High always alarm**, like the other alarms that are not Low or High. So does a Low or High
  when there are not enough recent readings: both comparison readings must exist (xDrip+ needs three readings).
- **Scaled for 1-minute sensors.** xDrip+ takes the previous two readings, which are 5 minutes apart. Here the
  references are the newest reading at least 4 minutes older (at most 10) and the newest at least 9 minutes older
  (at most 20), and each change is scaled to exactly 5 and 10 minutes, so Libre 2 / Sibionics and a 5-minute sensor
  mean the same, jittered timestamps do no harm, and a lost packet (a reference 10 minutes old instead of 5) does not
  double the change. Invalid (zero) readings are ignored.
- **Nothing is snoozed.** A skipped alarm leaves no trace: the next reading decides again, so the alarm comes as
  usual when glucose stops recovering. A snooze the user set is respected as before. One switch covers both xDrip+'s
  "smart alerting" (a new alarm) and "smart snoozing" (an alarm that would repeat after its snooze), because here
  both go through the same check; the log says `kept quiet by smart alerting`.
- Works with every source (master and follower): it reads the stored readings. It does not change what other
  alarms do (Persistent High, Predicted High, Fast Drop/Rise and the other experimental alarm settings still apply on
  their own terms). *No High alarm while falling* (JugglucoNG, 0.5 mg/dL a minute, High only) is a separate switch.
- Test numbers: `tools/smart_alerting_reference.py`. Uncompiled and never tried with a real sensor.

## Persistent high alert

Settings → Alerts and Notifications → Alerts → **Persistent High** (`AlertKind.persistentHigh`, raw value 18, off by default;
JugglucoNG PERSISTENT_HIGH): "your correction was not enough". It fires when glucose has stayed
above the alarm value (default 180 mg/dL) for the whole duration set in Experimental features →
Alarms → *Persistent High: Alarm after* (30, 45, 60, 90, 120 or 180 minutes, default 60). JugglucoNG
keeps a timer; here the run is replayed from the last four hours of readings, so a restart of the
app cannot lose it: it begins at the oldest reading of the unbroken run of values above the alarm
value that ends at the newest reading, and a value at or below the alarm value, or two readings more
than 30 minutes apart, ends it.

- While glucose falls at least 1.0 mg/dL a minute (the slope against the nearest reading at least 4,
  at most 15 minutes older) the alert stays quiet, as in JugglucoNG `FallSuppressionPolicy`. The fall
  does **not** restart the count: if glucose stagnates above the value again, the high was continuous
  and the alert fires at once with the full time above ("for 75 min").
- It is a separate alert with its own sound, schedule and snooze, checked right after High and Very
  High, so a snoozed High does not hold it back. While High itself is raising its alarm, High wins.
- Not ported: JugglucoNG's adjustable fall limit for this alert (fixed at its default, 1.0 mg/dL a minute).

## Quiet window

Settings → Experimental features → Alarms → Quiet window (JugglucoNG "quiet mode"). Start it for
30 minutes to 3 hours; it always ends, after 24 hours at the most, and posts a silent notification
when it starts and when it ends. During the window alarms are still raised, shown and snoozable,
only their sound is held back: *Vibrate only* keeps the vibration, *Notification only* drops it
too. An alarm that stays raised for the break-through time (5–30 minutes, default 10) sounds
anyway: Low and Very Low always, the others with *Every alarm*, only Very High with *Lows and Very
High only*. A silenced alarm that has not come back for 30 minutes starts a new episode.

## Dose hints

Settings → Experimental features → Glucose prediction → **Dose hints** (off by default). A port of
JugglucoNG's `StateDoseHintCalculator`: one line above the Home chart, read off the current state.
**It is arithmetic, not medical advice.**

- *Carbs*: glucose is falling (recency-weighted slope over 30 minutes at or below −0.3 mg/dL a
  minute, no rise in the last five minutes), insulin is on board, and at this rate glucose is
  below the dose target within 45 minutes. Amount = the gap between the 45-minute projection and
  the target ÷ sensitivity × carb ratio, rounded up, at least 5 g.
- *Correction*: glucose is above the range (or, with *Also correct inside the range*, more than
  25 mg/dL above the target) and has not been coming down for 20 minutes. Amount = (current −
  target) ÷ sensitivity − all IOB, rounded **down** to 0.5 U.
- Nothing within 20 mg/dL of the target. Dose target 70–180 mg/dL, default 90.

## Dose calculator

Settings → Experimental features → Treatments and devices → Meals → **Dose calculator** (off by
default). A port of Glucy's (formerly JugglucoNG) `JournalDoseCalculator` and `IobCobRisk`, with
stricter rules. **It is arithmetic on your own numbers, not medical advice.**

Turn on *Calculator under carb entries* and set **your own** carb ratio and insulin sensitivity under
*Your numbers* on the same screen. The forecast and the dose hints use the same numbers, and
time-of-day periods apply. The preset values are never used: until both are set, no dose is
suggested.

A new carb entry then has a **Dose calculator** section:

- *Food* = the carbs (plus the protein and fat share when *Protein and fat* is on) ÷ carb ratio.
- *Correction* = (glucose − dose target) ÷ sensitivity, never below zero, and only with a reading from
  the last 15 minutes. Without one, only the food is counted.
- *Insulin on board* (still to act, long-acting basal not counted) is subtracted from the
  correction, never from the food.
- The total is rounded **down** to your pen step (the step your own insulin entries use, 0.5 U until
  the app has learned it). Glucy rounds to the nearest half unit and suggests at least 0.5 U.

The section shows this as a sum: the food, the correction in full, the insulin on board taken off it, what is left of the
correction, and the total. The food and what is left of the correction add up to the dose before rounding. The entry
panel says the same in one line. A warning about insulin that food does not cover has a card of its own above the sum.
Below the low value the section shows the glucose, the low value and the insulin on board, and no dose.

Nothing is suggested below the low value (treat the low first), for a meal more than 15 minutes from
now, while a pump or loop system owns insulin on board, or when the treatments cannot be read. A
result over 50 U is refused.

*Also log this insulin* saves the amount, which you can change, as an insulin entry with the carbs
when you tap Save. It is off each time, records what you say you took and sends nothing to a pen or a
pump. If the suggestion is withdrawn before you typed an amount of your own, the amount is cleared.

**Uncovered insulin warning** (its own switch, off): when the insulin acting in the next 30 minutes is
more than the carbs absorbing then cover, and the rest times your sensitivity would take glucose below
your low value, a line appears above the Home chart and in the carbs entry (orange, red below the
urgent low value). It looks only while carbs are on board, unless *Also without logged carbs* is on:
use that only if you log all your food. It is not shown while a pump or loop system owns insulin on
board. Glucy tints the IOB text of its ongoing notification; here nothing notifies or sounds.

Both see only the treatments xDrip has (logged here, or downloaded where your setup does that);
unlogged food or insulin, exercise and illness are invisible to them. Neither has been tried on a
phone yet.

## Restricted mode

Settings → Experimental features → **Restricted mode**: with a 4–8 digit PIN set, the Settings and
Devices tabs open only after it is entered, and lock again when the app goes to the background.
Readings, alarms, the chart and treatments stay available. The PIN is kept in the app's settings
unencrypted; reinstalling the app removes it.

## Amount assist

In the treatment form (bolus, basal injection, carbs), as JugglucoNG's journal does, with no
setting: − and + buttons, and the [entry panel](#entry-panel)'s ruler, move the amount by the step your own entries use (1, 0.5, 0.25 or 0.1 U;
15, 10 or 5 g, learned once 85 % of at least 8 entries of the last 60 days sit on it), and a
**Usual** button fills in what you most often log within two hours of this time of day. Only
amounts typed in xDrip count, not pump or Nightscout entries. While adding a bolus, carbs of the last
90 minutes that no dose has answered yet are shown. Nothing is estimated or dosed for you.

## Food library

A carbs entry has a **Food library** button in the form and **Food** in the entry panel (no setting needed). It opens
the **Meal** screen:

- One search field. **You often take** holds the foods of your most meals, and the library is listed by name with its carbs
  per 100 g. The barcode scanner and, when Food photo is on, the camera are at the top.
- **On the plate** has each food with its carbs. Change the amount with − and +, by typing, or with a portion such as
  "+ piece". A tap on the name changes the food (the amount stays) or takes it off the plate; a swipe removes it too.
- The meal's carbs, protein and fat stay at the bottom. **To the entry** fills in the carbs, and the protein and fat when
  *Protein and fat* is on. Nothing is filled in before that.

The amount last used for a food is remembered.

The foods stay with the entry, each with its grams, carbs, protein and fat. The Treatments list
shows them under the entry with the protein and fat totals, and the editor has a **Meal** section;
**Food library** opens with those foods so that you can change them, and **Remove the food list**
leaves just the totals. Changing the carbs by hand keeps the list. It is written into the entry's
notes (`P:6 F:2 Meal: Apple 182g C20.7 P0.5 F0.4; …`), so backups and the CSV export include it.
Nightscout gets the carbs, protein and fat totals only, and a meal logged on another device has
no food list.

- **Staples**: JugglucoNG's 232 common foods with values per 100 g, named in Ukrainian or English.
- **Your own foods**: *New food* under the search results, from a nutrition label (per 100 g, optional portion weight).
  Swipe to delete.
- **Open Food Facts**: packaged products by name (*Find on the internet* under the search results, on a button — the
  project asks apps not to search on every keystroke) or by barcode (*Scan a barcode*, iOS 16
  devices that support live scanning). A product you pick is kept with your own foods, so it works
  offline next time. Products without a carbohydrate value are left out.

Nothing is sent anywhere until you search or scan: a search sends the typed words, a scan sends the
barcode, to `openfoodfacts.org`. Open Food Facts is filled in by volunteers — check the figures
against the package.

## Food photo

Settings → Experimental features → Treatments and devices → **Meals** → **Food photo** adds an **Estimate from a photo**
button to the carbs entry of the treatment editor. The depth camera measures how much food is on the plate, a model
says what it is, and the result opens on the **Meal** screen of the Food library, so every amount is checked before
**To the entry** fills in the carbs. The photo, what was measured and **Take again** are at the top, and the warning that
this is an estimate stays above the amounts. The model runs on the phone by default and you choose which: Apple Intelligence (iOS 26; it
reads the image classifier's labels, not the photo itself; when Apple cannot answer and a vision model is downloaded, that model is used) or a
**vision model** that does look at the photo. Seven vision models are offered as cards with their download size and the memory
they need (one is recommended, any Hugging Face MLX model id can be typed); the download runs in the background, so it goes on with the screen locked, and a model that
would not fit in the app's memory is refused instead of crashing the app (needs iOS 17, which is now the app's minimum). A cloud
model with your own API key is an optional fallback that asks before every photo: Anthropic, OpenAI, OpenRouter, Google Gemini or
another OpenAI-compatible service at an https address, each with its own key and model (a searchable list reads the service's models each time it opens; OpenRouter's has free models first and needs no key). On a phone with a depth
sensor the camera draws a live distance-coloured outline of the objects and tells you when the distance is right. It is rough (20 to 30 % off or more) and **has not been compiled or tried on a phone**; see
`docs/food-photo.md`.

## Glucose meters (Bluetooth)

Settings → Experimental features → Treatments and devices → Glucose meters (after JugglucoNG's meter support). One meter is
paired: search, tap it, and iOS asks for its PIN when the meter needs one. Its finger-stick readings
are logged as **BG checks** (entered by the meter's name), so they show on the chart and go to
Nightscout like any BG check; by default they are not used to calibrate (see "Calibrate from meter readings" below). Supported: meters with the standard
Bluetooth Glucose Profile (service 0x1808: Contour Next One, Accu-Chek Guide/Instant, CareSens and
others) through the Record Access Control Point, OneTouch Verio (vendor protocol ported from
JugglucoNG `VerioSession`: at most 15 records per connection, newest first). Only records newer than
the last one read are fetched (a read cut short keeps the cursor below records it did not get), and a reading already logged within a minute with the same value is
skipped. The meter is read with **Read now** and when xDrip comes to the foreground at least 30
minutes after the last read; it has to be switched on (most meters enable Bluetooth for a while after
a measurement). ELTA Satellite (Сателлит+, Nordic UART, JugglucoNG `SatelliteMeterProtocol`) asks for
the code printed on the meter (or its three-digit PIN) when paired; it sets the meter's clock and
reads up to ten records, newest first, converting capillary to plasma (×1.12) as JugglucoNG does.
Never tried on a real meter.

### Calibrate from meter readings

Settings → Experimental features → Treatments and devices → Glucose meters → **Calibrate from meter readings**: Off (default),
Ask me, Automatic. Port of xDrip+'s `bluetooth_meter_for_calibrations` (Ask me) and `bluetooth_meter_for_calibrations_auto`
(Automatic, `BloodTest.opportunisticCalibration`). Details and the places where this differs from xDrip+: `docs/meter-calibration.md`.
Only the newest new reading of a meter read is considered, and only for Sibionics 1/2, iCan, AiDex, Anytime, Ottai and CareSens Air in
master mode. **Never compiled, never tried with a real meter or sensor.**

## IOB and COB through Nightscout

Settings → Experimental features → Treatments and devices → **IOB and COB through Nightscout** has two switches, both off by
default. They follow JugglucoNG ("exchange IOB/eIOB/COB through devicestatus in both roles",
`NightscoutIobDeviceStatus`, `RemoteIobSnapshot`), so a JugglucoNG phone and an xDrip phone can read
each other's numbers. Both are code in `ExperimentalTherapy.swift` (`ExperimentalNightscoutIob`,
`ExperimentalRemoteIob`, `ExperimentalRemoteIobStore`), the upload and the poll in
`NightscoutSyncManager`, the Home source in `TherapyMetricsManager.resolve`.

**Upload IOB and COB** (the phone that logs the treatments) posts a devicestatus to
`/api/v1/devicestatus`:

```json
{"device": "xDrip4iOS", "created_at": "2027-01-15T08:00:00.000Z",
 "openaps": {"iob": {"iob": 1.8, "timestamp": "2027-01-15T08:00:00.000Z"}},
 "jugglucong": {"iob": 1.8, "eiob": 1.5, "cob": 24}}
```

- Classic IOB goes in `openaps.iob.iob`, the container Nightscout's IOB plugin and loop followers
  read as insulin still on board. eIOB (what is acting now, never more than IOB) and COB go in the
  separate `jugglucong` object, which Nightscout stores and serves back unchanged. There is no
  `activity` or `basaliob`: the model computes neither. Values have two decimals, in units and grams.
- The numbers are the Home IOB capsule's: the rapid insulins only (`countsTowardPrediction`;
  basal injections are not part of IOB), from the model's curves (`InsulinActivityStack.onBoard`), and
  COB from `PredictedLowEvidence.carbsOnBoard`. They need a logged dose of a rapid insulin in the last 24
  hours, otherwise nothing is uploaded (a finished dose still uploads zeros, as JugglucoNG does). COB is
  left out until a meal is logged in that window.
- Only treatments logged on this phone count (`DataFlowPolicy.localTreatmentsOnly`): one imported from
  Nightscout or CareLink is never uploaded again with a new timestamp, which would keep another
  source's numbers alive as an echo.
- Cadence: at most every five minutes while insulin is on board or a value changed (two values within
  0.01 are unchanged), every ten minutes while everything is zero. JugglucoNG's idle cadence is 15
  minutes; ten keeps an idle upload inside the 15-minute window a follower accepts. It is sent along
  with new readings, so it needs the phone to upload glucose to Nightscout, and it is skipped while xDrip
  follows an AID's status from Nightscout (`importsStatusFromNightscout`), where the AID's own IOB and
  COB must stay the only ones. A Nightscout follower uploads no glucose and so never uploads these.
- It is separate from **Upload to Nightscout** under Glucose prediction (the forecast document also
  carries IOB and COB, as before); either, both or neither can be on.

**Show the main phone's IOB and COB** (a phone that follows Nightscout) asks Nightscout for the ten
newest devicestatus documents with each foreground sync (at most once a minute) and keeps the newest
one that has a `jugglucong` object with a plausible `iob` (0 to 500 U; eIOB the same, COB 0 to 2000 g;
documents of loops, battery and the forecast have no such object and are ignored). Its time is
`openaps.iob.timestamp`, else `created_at`, else `mills`.

- **Where it shows.** On the Home IOB and COB capsules only, marked with an antenna icon; tapping one opens
  the details with the source, the time of the upload and eIOB. The watch, widgets, Live Activity and the
  chart curves never get remote values (`snapshot(includesRemoteIob:)` is Home only).
- **When.** Only for a phone that reads glucose from Nightscout (not a master), is not following an AID's
  status and has the switch on (`DataFlowPolicy.showsRemoteIob`), while the newest document is under 15
  minutes old (JugglucoNG uses 30; a document stamped more than a minute ahead of this clock is not trusted).
  Older, or none: Home behaves exactly as without the switch.
- **Never mixed with local values.** Remote numbers stand in only when this phone has no treatments of its
  own to work them out from: the treatment window has been read and is empty (a pending or failed read does
  not count). A phone with treatments of its own keeps its own IOB, COB and curves; JugglucoNG instead
  prefers the remote document while it is fresh. IOB and COB always come from the same document; a COB the
  document lacks is hidden, not filled from anything else. A phone that follows Nightscout for treatments
  too (the therapy source Nightscout) has local treatments whenever the main phone uploaded some, so this
  mostly serves a phone whose therapy source is None.
- Held in memory only: after a restart the row is local until the next poll.

Tested against hand-computed values and a Python port only. Never tried against a real Nightscout, nor
against a JugglucoNG phone.

## Insulin pens (NFC)

The **Insulin pens** screen also pairs an **InPen** and a **Pendiq 2.0** over Bluetooth, see `docs/ble-pens.md`.
Below is the NFC reader.

Settings → Experimental features → Treatments and devices → **Insulin pens** reads the dose log of a **NovoPen 6** or
**NovoPen Echo Plus** and adds the doses you confirm to the treatments.

> This reader is a port of JugglucoNG's (itself from xDrip+'s OpenNov) and has **not yet been
> confirmed on a real pen from an iPhone**. Its protocol code is tested against a simulated pen
> only. Check the first imports against the pen's own display.

1. **Scan a pen** and hold the top of the iPhone against the pen's dose display until the system
   sheet says the pen was read. A long log takes several seconds; if the read is cut short, what
   arrived is still offered (the pen sends its newest doses first) and the next scan gets the rest.
2. A new pen is listed under **Pens** by its serial number. Choose its insulin: a pen with a basal
   or premixed insulin logs basal injections, any other pen logs boluses named after the insulin,
   so the insulin curves and insulin on board use the right profile.
3. The review lists the doses newer than the last import, newest first. Ticked doses become
   treatments. A dose of 2 U or less within a minute before another is taken for an air shot and
   starts unticked; so does a dose that already has a treatment of the same size within five
   minutes. Unticked doses are not offered again, unless **Read the whole log next time** is on.

The pen has no clock, only a counter: dose times are that counter set against the phone's clock at
the moment of the scan. Doses older than 100 days are ignored. Nothing is imported without the
review, and iOS only reads a pen while this screen's scan is running.

A dose that confirms an injection you wrote down yourself before reading the pen (same insulin and
amount, at most 15 minutes apart, matched in order as JugglucoNG does) is shown as "confirms your entry
at …" and starts ticked: adding it moves that entry to the pen's exact time and names the pen's
insulin in it, instead of logging the injection twice. iOS cannot read a pen in the background (an
NFC session always starts from a tap), so JugglucoNG's unattended import has no counterpart here.

## Apple Health activity

Settings → Experimental features → Treatments and devices → **Apple Health activity** reads your **workouts, steps, heart
rate, blood pressure and resting heart rate** from Apple Health (JugglucoNG's counterpart is the Health Connect journal activity
sync; blood pressure follows Glucy). It only reads: nothing is written to Apple Health, and the glucose export in Settings → Sharing and services
→ Apple Health is a separate feature. Body weight from Apple Health is a separate switch, under Glucose prediction.

> Written without a compiler and never tried on a phone or with an Apple Watch. The first workout is worth comparing with the
> Fitness app: start time, length and the intensity written to the notes.

**Workouts as exercise** (off by default). When the app becomes active, and when a glucose reading arrives (at most every five
minutes), the finished workouts of the last 14 days are read, and each new one becomes an **Exercise** treatment: it starts when
the workout started, lasts the workout's length in whole minutes (at least one), and is entered by "Apple Health". Its notes carry
`intensity:light|moderate|intense`, the token the treatment editor and the forecast already read, so the forecast's exercise
effect (and, with Glucose prediction, the editor's Intensity picker) work on it like on a hand-written entry.

- **Intensity**: the workout's average METs when it has them (an Apple Watch workout does): under 3 light, 3 up to 6 moderate, 6
  or more intense (Compendium of Physical Activities). Otherwise the kind of activity: yoga, Pilates, stretching, tai chi,
  walking, golf and similar are light; running, HIIT, swimming, rowing, boxing, martial arts, jump rope, stair climbing, team
  ball sports, cross training and mixed cardio are intense; everything else is moderate. JugglucoNG decides by length alone
  (25 minutes moderate, 75 intense); METs and the activity type are better information, so they come first here.
- **Not twice**: a workout is left out when an exercise entry already covers its time (it overlaps the workout by at least two
  minutes, or half of a shorter workout): a hand-written entry, an earlier import, or the other of an iPhone and an Apple Watch
  that recorded the same session (the earlier one is imported). Back-to-back workouts are both imported.
- **Your edits stay**: every workout the importer has decided on is remembered (by its Apple Health id, for 15 days), so an entry
  you edit keeps your edit and one you delete is not brought back. A deletion in Apple Health does not delete the treatment
  (JugglucoNG: "a source deletion is not authorization to delete local journal data").
- Imported workouts are treatments like any other: they go to Nightscout with the others, and Apple Health's own steps and heart
  rate are not uploaded anywhere.
- JugglucoNG also turns every step record of 250 steps or more into a journal entry. That is **not** ported: such entries make the
  forecast over-count a day of walking (its own code comments say so), and a workout already covers the exercise that matters.

**Steps on the chart** and **Heart rate on the chart** (off by default) draw along the bottom of the Home chart, in the lane the insulin
activity uses: steps as faint green bars (steps per minute, scaled to the busiest bucket of the window, at least 60 steps a
minute), heart rate as a red line from 40 bpm (bottom of the lane) to 180 bpm (top), broken where more than three buckets have no
data (the watch was off). The bucket width follows the window: 5, 10, 15, 20, 30 or 60 minutes, so a window has at most about 150
buckets. A small legend shows which colour is which, and the chart cursor card adds the heart rate and the steps per minute of the
bucket under your finger. They are shown with the treatments (hiding treatments on the chart hides them too), only on the main chart,
and are never stored, uploaded or used for the forecast. Apple Health is asked again every two minutes at most.

**Blood pressure in list and chart** (off by default) shows the blood pressure measurements in Apple Health (saved by a cuff's app or
entered in Health), read only, as Glucy does with Health Connect. In the **Treatments** list they stand between the treatments of the
day, newest first, with the time, "systolic/diastolic mmHg", the pulse and the app that recorded them; they cannot be edited or swiped
away (change them in that app or in Health), and the heart chip above the list hides them. On the **Home** chart each one is a teal
mark at a fixed height above the activity lane, labelled "124/80". Measurements too close to draw apart become one mark with the newest
value and their number ("124/80 ×3"), and the cursor card lists the ones taken within five minutes of the finger. They are drawn with
the treatments, only on the main chart. The pulse is the heart rate or resting heart rate that the same app saved within one minute of
the measurement, and one pulse is never counted for two measurements (Glucy's rule). Values outside 40 to 300 / 20 to 200 mmHg, or a
diastolic at or above the systolic, are ignored. Nothing is stored in the app, uploaded or used for the forecast.

**Resting heart rate in Statistics** (off by default) adds a card at the end of Statistics: the average resting heart rate
of the period (one value a day; a day with several values counts as their average), the lowest and highest day, the number of days with
a value, a chart of the days, and the change against the period of the same length before it. The change is shown only when both periods
have at least three days with a value and the earlier one at least 60 % as many as this one. The period is as many whole days as the
one selected, ending today. Display only.

**Permissions.** Switching workouts, steps or heart rate on shows Apple Health's permission sheet once, for those three together.
Blood pressure asks on its own for blood pressure, heart rate and resting heart rate, and the resting heart rate switch for resting
heart rate alone. iOS never tells an app whether reading was allowed, so a refused read looks like an empty Health: if nothing
appears, open Settings → Health → Data Access & Devices → xDrip and allow Workouts, Steps, Heart Rate, Blood Pressure and Resting
Heart Rate. iOS 26.5 can leave Blood Pressure out of the permission sheet; turn it on there. Apple Health cannot be read while the
phone is locked, so a pass then does nothing and the next one (unlock, app opens, new reading) catches up. **Read workouts now** on the
screen forces a pass.

**What it cannot do.** A workout reaches the forecast only when it has finished (Health saves it then), so there is no effect while it
is still running. iOS does not wake an app for new Health data without the background-delivery entitlement, which this app does not
have; workouts arrive the next time the app opens or a reading comes in.

Code: `xDrip/Managers/HealthKit/HealthKitActivity.swift` (rules and planner, ledger, Core Data write, HealthKit access, importer,
chart series, blood pressure and resting heart rate), `GlucoseChartExperimentalPlots` (`steps`, `heartRate`, `bloodPressure`) and
`GlucoseChartView.activityMarks` / `bloodPressureMarks` for the drawing, `TreatmentListItem` and `BloodPressureRowView` in the
Treatments screens, `StatisticsRestingHeartRateCard` in `StatisticsView.swift`, and the screen in `ExperimentalSettingsView.swift`.
Test numbers: `tools/health_activity_reference.py`.
