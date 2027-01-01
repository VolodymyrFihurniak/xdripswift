# Treatment dictation

Treatments tab or the entry panel → microphone button. Say or type one sentence; the app shows what it understood, and nothing is saved until you press Save.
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

## On the screen

- The words of every amount get the colour of their entry, so you see which number went where. A word without colour was not used.
- **Will be saved** lists the entries with type, time and amount. A tap changes the type, amount or time; × leaves an entry out, and
  **Bring back** undoes that.
- A number that nothing explains gets its own question (“20”: what is it?) with grams of carbs, units of insulin, minutes of
  exercise or nothing. Save waits for the answer.
- The button says how many entries it saves, and the line right above it names the insulin and the carbs ("4.5 U insulin, 45 g carbs"),
  so a dose is in sight even when the keyboard covers the list. “Now” is the moment you press it.
- An insulin word, a unit or a number said as a word that no amount covers gets a line above the button: "No amount was understood
  for: four units insulin". It does not block Save.
- An answer or a change belongs to one number. Change the text in front of it, or the number, and the app asks again.

## What it will not do

It never guesses. These numbers are never given a meaning:

- a number without a unit or a keyword (`30`);
- a number that two words claim (`insulin 30 carbs`), or that an insulin dose is *for* (`bolus for 30 carbs`, `болюс на 30`);
- two numbers with one keyword between them (`30 insulin 4`, `30 carbs 4`);
- an hour without minutes, am or pm (`at 8`).

A unit right after the number always settles it: `bolus of 4 units for 30 g`. For the others the screen asks, and **Save stays disabled** until you answer (the shortcut refuses the whole sentence). Every entry must pass the editor's limits: carbs 1 to 300 g, insulin 0.1 to 50 U, exercise 1 to 600 minutes, glucose within the range the app accepts, no time more than an hour ahead (none for a glucose check) and none older than 7 days. Words for numbers ("thirty") are not understood; dictation normally gives digits. Text with no amount at all can be saved as a note with one extra tap.

## Siri and Shortcuts

**Log insulin**, and **Log treatment** when the sentence holds insulin, read back what will be saved and ask first: "Log 4 U insulin, 45 g carbs?".
Saying no, or giving no answer, saves nothing. So an automation that logs insulin waits for the answer. The limits are checked before the question.
Carbs and sentences without insulin are saved at once, as before. What had no amount is said after the entries.

## What is saved

Saved entries are ordinary treatments (`TreatmentEntry`, marked for the next Nightscout sync) and are edited in the Treatments list like any other. The shortcut saves with the entered-by field empty, the sheet with the app name, as the editor does.

## Files

`xDrip/SwiftUIViews/Treatments/TreatmentDictation.swift` (parser, the sheet's choices in `TreatmentDictationDraft`, limits, saver, sheet), `LogTreatmentFromTextIntent` in `xDrip/AppShortcuts.swift`.
Test expectations: `tools/treatment_dictation_reference.py` (a Python port of the parser, UTC).
