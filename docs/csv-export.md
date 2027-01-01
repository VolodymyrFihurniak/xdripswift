# Export to CSV

Statistics > the report icon at the top > CSV. Pick the first and last day (the last 14 days by
default) and share the files with Files, Mail or a spreadsheet app. **Never compiled or tried on a
phone.** The raw and calibrated columns follow the idea of Glucy's history export; no code from Glucy,
JugglucoNG or xDrip+ is used here.

## Files

Three files, each only when there is something to put in it:

- `xDrip_glucose_<first>_<last>.csv`: date, time, glucose, offset from UTC, raw value, calibrated value.
- `xDrip_calibrations_<first>_<last>.csv`: date, time, fingerstick, sensor value, slope, intercept,
  offset from UTC.
- `xDrip_treatments_<first>_<last>.csv`: date, time, type, value, unit, duration (basal rates),
  notes, source (what entered it), offset from UTC.

Glucose values are in the unit chosen in the app (mg/dL or mmol/L). Dates and times are local time.
Column names and treatment types follow the app language.

## What is included

- Readings the app shows: readings hidden by the five-minute cadence and values outside
  38 to 450 mg/dL are left out, like in Statistics. The value is the stored one (smoothed or
  adjusted when that applies), without the smoothing of the newest reading.
- The raw value is what the reading was made from before xDrip's calibration (the sensor signal or the
  sensor's own value, depending on the sensor); it is empty when none was stored. The calibrated value
  is the reading after calibration and before smoothing and the other adjustments.
- Every fingerstick calibration: the entered value, the sensor value it was compared with, and the
  slope and intercept fitted with it (glucose = slope x sensor value + intercept, in the file's unit).
  These three are empty for a sensor that takes the fingerstick itself. Deleted calibrations are not
  stored any more, so they are not in the file.
- Treatments entered by hand or downloaded, including fingerstick checks. Deleted ones are left out.

## Format

UTF-8 with a byte order mark, CRLF line ends. In a region that writes decimals with a comma (for
example Ukraine) the fields are separated by `;` and decimals use `,`; otherwise `,` and `.`.
Free text is quoted when needed, and text starting with `=`, `+`, `-` or `@` gets a leading
apostrophe so a spreadsheet does not run it as a formula.

The files are written to the app's temporary folder; a new export replaces the previous one.
