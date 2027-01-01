# Adaptive Status

A widget with small and medium Home Screen layouts and a rectangular Lock Screen layout. Add it from the widget
gallery by selecting **Adaptive Status**.

## What it shows

- **Medium:** the state in words with its symbol and the age of the reading; the glucose, the trend arrow and the change
  since the previous reading; a graph of the last three hours (dots over a band for the target range, the latest dot
  bigger); and three tiles with the time in range and average glucose of the last 24 hours and the insulin on board.
- **Small:** the state, the glucose and arrow, time in range and average, and the age of the reading. No graph.
- **Lock Screen:** the state, the glucose, the arrow and the age of the reading.

The states are **Very low**, **Low**, **Going low**, **In range**, **Going high**, **High** and **Very high**. They use
the app's urgent low, low, high and urgent high limits and the colours chosen for the Home chart. "Going low" and
"Going high" appear while the reading is in range but a straight line through the last two readings (less than 10
minutes apart) passes a limit within 15 minutes. That is a visual hint only: it changes no reading, alarm or
treatment. Where the Lock Screen or a tinted Home Screen draws the widget in one colour, the word and symbol carry the
state.

## The last 24 hours and insulin

- **Time in range** and **average** cover the last 24 hours. Time in range uses the range chosen for Statistics
  (Standard, Tight or User Range) and rounds as Statistics does.
- **Active insulin** is the number the Home chart shows. With **Show insulin activity on the chart** on
  (Settings → Experimental features → Treatments and devices → Insulins), it is what is left of the rapid insulins by
  their own curves, as on the chart's active insulin card (basal insulin is not counted). Otherwise it is xDrip's IOB,
  or the pump's or AID system's where one provides it. It has one decimal below ten units. The tile is hidden while the
  app has no insulin data or treatments are hidden from the chart, and shows "—" while the amount is unknown or the
  latest reading is more than 17 minutes old.

## Old and missing data

- A reading is stale after 7 minutes: the number and graph turn grey and the arrow and change disappear. After 20
  minutes the number, time in range and average show "—".
- With fewer than three readings in the last three hours, the graph says that data is being collected and the arrow
  waits.
- Missing or invalid data shows "No data". Sample values appear only in previews.

## Updates

The app writes a snapshot for its widgets when readings or treatments change and asks WidgetKit to redraw them;
WidgetKit decides when it does. The widget's own timeline keeps ageing the reading when the app stops.

## Validation

`AdaptiveGlucoseStatusTests` covers the states and limits, the graph, the 24-hour figures, the insulin amount and the
snapshot. The layouts have not been checked on a device.
