# Treatment dictation

Treatments tab → microphone button. Say or type one sentence; the app shows what it understood, and nothing is saved until you press Save.
The same sentence works from Siri, Shortcuts or the Action button ("Log a treatment in xDrip", then say it). Port of the idea of xDrip+'s voice input
(`Home.java`, `initiallexicon.json`); **uncompiled, never tried on a phone or with Siri**.

xDrip+ asks Android's speech recogniser for the text. On iOS the keyboard's microphone (system dictation) fills an ordinary text field, so the app needs no speech or microphone permission.

## What it understands (English and Ukrainian)

| You say | Entry |
|---|---|
| `30 grams carbs`, `carbs 30`, `ate 45`, `30 г вуглеводів` | Carbs, grams |
| `4 units insulin`, `insulin 4.5`, `4 ОД інсуліну` | Insulin (bolus, default insulin), units |
| `walk 30 minutes`, `exercise 45`, `1 hour`, `ходьба 30 хвилин` | Exercise, minutes |
| `glucose 6.5`, `bg 120 mg`, `6.5 mmol`, `цукор 6,5` | Blood glucose check (no unit means your display unit) |
| `note: felt dizzy`, `нотатка: болить голова` | Note (the text is kept as it is) |
| `at 14:30`, `2:30 pm`, `at 2 pm`, `20 minutes ago`, `an hour ago` | The time of every entry in the sentence |

Several amounts in one sentence become several entries: `30 grams carbs and 4 units insulin`. No time means now. A clock time more than an hour ahead is taken as yesterday's.

## What it will not do

It never guesses. A number without a unit or a keyword (`30`, `30 carbs 4`) is reported as not understood and **Save stays disabled** (the shortcut refuses the whole sentence). Every entry must pass the editor's limits: carbs 1 to 300 g, insulin 0.1 to 50 U, exercise 1 to 600 minutes, glucose within the range the app accepts, no time more than an hour ahead (none for a glucose check) and none older than 7 days. Words for numbers ("thirty") are not understood; dictation normally gives digits. Text with no amount at all can be saved as a note with one extra tap.

Saved entries are ordinary treatments (`TreatmentEntry`, marked for the next Nightscout sync) and are edited in the Treatments list like any other. The shortcut saves with the entered-by field empty, the sheet with the app name, as the editor does.

## Files

`xDrip/SwiftUIViews/Treatments/TreatmentDictation.swift` (parser, limits, saver, sheet), `LogTreatmentFromTextIntent` in `xDrip/AppShortcuts.swift`.
Test expectations: `tools/treatment_dictation_reference.py` (a Python port of the parser, UTC).
