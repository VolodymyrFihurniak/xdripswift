# Advanced glucose metrics

Statistics → CGM data, below the summary card (no setting; shown when the period holds readings). A port of the analytics of JugglucoNG's
statistics screen (`ui/stats/StatsAnalytics.kt`, `StatsViewModel.kt`; GPL-3.0, see `THIRD_PARTY_NOTICES.md`). **Written without a compiler and
never tried on a phone**: the first compile is the CI.

## What the screen shows

- **Comparison with the period before** (only for 7, 30, 60 and 90 days): time in range, average, CV and GRI of this period against the
  period of the same length just before it, with the signed change. Hidden when this period has fewer than 24 readings or the earlier one
  has fewer than 60 % of this period's count (a new sensor must not be "compared" with two days of data).
- **Glycemia Risk Index (GRI)**: `3.0 × very low % + 2.4 × low % + 1.6 × very high % + 0.8 × high %`, at most 100, zones A to E in steps of 20
  (Klonoff et al., 2023), with the hypoglycaemia and hyperglycaemia components. Lower is better.
- **LBGI and HBGI** (Kovatchev): risk of a reading = `10 × f²`, `f = 1.509 × (ln(x)^1.084 − 5.381)`; LBGI is the mean over the readings below
  the symmetry point (about 112.6 mg/dL), HBGI over the readings above, both divided by all readings. Words: LBGI < 1.1 minimal, < 2.5 low,
  < 5 moderate, else high; HBGI < 4.5 low, < 9 moderate, else high (JugglucoNG thresholds).
- **Median and IQR** (25th to 75th percentile, interpolated as the rest of the screen).
- **GVI** (JugglucoNG glycemic variability index): `1 + 1.1 × CV + 0.9 × min(mean step / average, 1.2) + 0.6 × min(rate / 3.5, 1)`, between 0.8 and
  3, on the noise-robust series; words very stable < 1.25 < stable < 1.55 < moderate < 1.90 < unstable.
- **PGS** (personal glycemic state, JugglucoNG "PSG"): the average, its state (low below the low limit, elevated above the high limit, unstable
  above CV 36 %, else stable) and a confidence (share of 288 readings × (100 − CV)). The trend is kept in the model and not shown: JugglucoNG's
  sign reads backwards (positive means the first half was higher).
- **MAGE**: mean of the swings (extremum to extremum) larger than one standard deviation of the noise-robust series; needs 5 readings.
- **Day to day (MODD)**: mean of |reading − the reading nearest to the same time a day earlier| (at most half a cadence away, at least 30 s).
  Shown as "—" when no reading has a partner (a period shorter than two days).
- **Dawn rise**: per local day the lowest reading between 00:00 and 05:59 to the highest later reading between 04:00 and 09:59; the median over the days
  with a positive rise. "None" when no day qualifies.
- **Best streak**: the most consecutive local calendar days with at least 70 % of the readings in range (a day without readings breaks it).

The **noise-robust series** (JugglucoNG `buildVariabilitySeries`) is the median of every five-minute bucket (so a 1-minute sensor weighs like a
5-minute one), lone spikes removed (a point ≥ 18 mg/dL away from the middle of two neighbours that are ≤ 9 apart), then every step limited to
6 mg/dL per minute. Series of 8 readings or fewer are left alone. GVI, PGS and MAGE use it; GRI, LBGI/HBGI, median and IQR use the raw readings.

## Where the fork differs from JugglucoNG (owner decisions marked)

- **GRI uses the consensus limits 54 / 70 / 180 / 250** (owner's decision, 2026-12-11), like every other number on this screen, not the user's own
  limits. `GlucoseMetricBands` takes other limits; the screen passes `.consensus`.
- A reading of exactly **250 mg/dL is high**, not very high (JugglucoNG counts it as very high), as in `GlucoseReportRangeDistribution`.
- The comparison is allowed up to **90 days** (JugglucoNG stops at 30); the fork's periods are 7/30/60/90/180/365.
- Doubles instead of floats: JugglucoNG's numbers agree to about 1e-3 (the tests use that accuracy).
- Day and hour rules use the **phone's calendar** (`Calendar.current`), as JugglucoNG uses the system zone.

## Not ported

Weekday statistics and user-ordered cards (JugglucoNG `StatsLayout.kt`), best-streak and dawn history per sensor, the PDF report (it does not show
these numbers), the Watch and widgets.

## Code

`GlucoseAdvancedAnalytics` and its value types at the end of `xDrip/SwiftUIViews/Reports/ReportModels.swift` (pure, no Core Data);
`GlucoseReportAnalytics.advancedMetrics` is filled by `StatisticsManager.makeAdvancedMetrics`, which reads the **previous period** with a plain
fetch (`previousPeriodValues`) so the screen's one-window sample cache is not replaced. Cards: `StatisticsAdvancedMetricsView` in
`StatisticsView.swift` (phone: `StatisticsCGMDataPage`, iPad: the CGM data branch of `ipadContent`). Strings: `common_statistics_*` in
`Common.strings` (en and uk); the abbreviations GRI, LBGI, HBGI, GVI, PGS, MAGE and IQR are plain literals, as TIR and TITR are.

## Tests and how the numbers were made

`AdvancedGlucoseMetricsTests` (end of `xDrip Tests/GMIStatisticsTests.swift`). Every number comes from a run, none was typed from reasoning:

1. `tools/advanced_metrics_reference/run.py <JugglucoNG clone> [time zone]` runs the **unchanged** `StatsAnalytics.kt` / `StatsModels.kt` on the JVM
   (Gradle, JDK 21; only the Android types are stubbed) over the synthetic series of `datasets.py` and prints `VEC|dataset|name|value` lines.
   It was run for UTC and `Europe/Kyiv` (the day and hour rules depend on the zone).
2. `tools/advanced_metrics_reference/reference.py <vectors> [UTC offset]` is a Python port of the Swift code; it agrees with all 439 (UTC) and
   445 (UTC+2) vectors, and a deliberate +0.5 error shows up as mismatches, so the comparison is not vacuous.
3. The series are integer-only (a 31-bit LCG and a linear hourly profile), so the Swift test regenerates them exactly; the first test checks
   count, sum and last timestamp against `datasets.py`.

Tolerance 1e-3 (Kotlin uses 32-bit floats). The datasets hold no reading of exactly 250 mg/dL, so that deviation, the other-bands case and the
streak edge cases are separate tests with numbers from the Python port.
**Not covered:** the Core Data fetch of the previous period, the cards, and the iPad layout.
