import Foundation

/// all texts related to treatments (2 views)
enum Texts_TreatmentsView {
	static private let filename = "Treatments"

	static let treatmentsTitle:String = {
		return NSLocalizedString("treatments_title", tableName: filename, bundle: Bundle.main, value: "Treatments", comment: "Title of treatments view.")
	}()

	static let carbsUnit:String = {
		return NSLocalizedString("treatments_carbs_unit", tableName: filename, bundle: Bundle.main, value: "g", comment: "Carbs unit.")
	}()

	static let insulinUnit:String = {
		return NSLocalizedString("treatments_insulin_unit", tableName: filename, bundle: Bundle.main, value: "U", comment: "Insulin unit.")
	}()

	static let exerciseUnit:String = {
		return NSLocalizedString("treatments_exercise_unit", tableName: filename, bundle: Bundle.main, value: "mins", comment: "Exercise unit.")
	}()

    static let basalRateUnit:String = {
        return NSLocalizedString("treatments_basal_rate_unit", tableName: filename, bundle: Bundle.main, value: "U/hr", comment: "Basal rate unit.")
    }()

	static let carbs:String = {
		return NSLocalizedString("treatments_carbs", tableName: filename, bundle: Bundle.main, value: "Carbs", comment: "Carbs.")
	}()

	static let insulin:String = {
		return NSLocalizedString("treatments_insulin", tableName: filename, bundle: Bundle.main, value: "Bolus", comment: "Bolus.")
	}()

	static let exercise:String = {
		return NSLocalizedString("treatments_exercise", tableName: filename, bundle: Bundle.main, value: "Exercise", comment: "Exercise.")
	}()

    static let ketones = NSLocalizedString("treatments_ketones", tableName: filename, value: "Ketones", comment: "Ketone treatment type and filter.")

    static let bgCheck:String = {
        return NSLocalizedString("treatments_bgcheck", tableName: filename, bundle: Bundle.main, value: "BG Check", comment: "Blood Glucose Check")
    }()

    static let basalRate:String = {
        return NSLocalizedString("treatments_basalRate", tableName: filename, bundle: Bundle.main, value: "Temp Basal", comment: "Temp Basal")
    }()

    static let basalInjection = NSLocalizedString("treatments_basalInjection", tableName: filename, bundle: .main, value: "Basal (Injection)", comment: "Long-acting insulin injection, not a pump basal rate")
    static let basalInjectionCopiedFooter = NSLocalizedString("treatments_basalInjectionCopiedFooter", tableName: filename, bundle: .main, value: "The basal amount and type have been copied from the previous entry", comment: "Footer for a new basal injection prefilled from the previous entry")
    static let insulinDescription = NSLocalizedString("treatments_insulinDescription", tableName: filename, bundle: .main, value: "Insulin Type", comment: "Name of the long-acting insulin")
    static let insulinDescriptionPlaceholder = NSLocalizedString("treatments_insulinDescriptionPlaceholder", tableName: filename, bundle: .main, value: "e.g. Tresiba", comment: "Example long-acting insulin name")
    static let invalidBasalInjectionValueMessage = NSLocalizedString("treatments_invalidBasalInjectionValueMessage", tableName: filename, bundle: .main, value: "Please enter more than 0 and up to 150 units, in steps of 0.5.", comment: "Basal injections require 0.5-unit steps greater than zero and no more than 150 units")

    static let automaticBasal: String = {
        return NSLocalizedString("treatments_automaticBasal", tableName: filename, bundle: Bundle.main, value: "Automatic Basal", comment: "One automatic basal insulin delivery")
    }()

    static let siteChange:String = {
        return NSLocalizedString("treatments_siteChange", tableName: filename, bundle: Bundle.main, value: "Site Change", comment: "Site Change")
    }()

    static let sensorStart:String = {
        return NSLocalizedString("treatments_sensorStart", tableName: filename, bundle: Bundle.main, value: "Sensor Start", comment: "Sensor Start")
    }()

    static let pumpBatteryChange:String = {
        return NSLocalizedString("treatments_pumpBatteryChange", tableName: filename, bundle: Bundle.main, value: "Pump Battery Change", comment: "Pump Battery Change")
    }()

    static let note:String = {
        return NSLocalizedString("treatments_note", tableName: filename, bundle: Bundle.main, value: "Note", comment: "Free-form note treatment")
    }()

	static let questionMark:String = {
		return NSLocalizedString("treatments_question_mark", tableName: filename, bundle: Bundle.main, value: "?", comment: "Literally a question mark, used as unknown abbreviation.")
	}()

    static let cannotStoreFutureBGCheck:String = {
        return NSLocalizedString("treatments_cannotStoreFutureBGCheck", tableName: filename, bundle: Bundle.main, value: "You cannot store a BG Check in the future.\n\nIt will be stored at the actual time.", comment: "warn about trying to set a future bg value")
    }()

    static let enteredBy:String = {
        return NSLocalizedString("treatments_enteredBy", tableName: filename, bundle: Bundle.main, value: "Entered By", comment: "the name of the uploader device or app")
    }()

    static let addTreatmentTitle:String = {
        return NSLocalizedString("treatments_add_title", tableName: filename, bundle: Bundle.main, value: "Add Treatment", comment: "Title of add treatment view.")
    }()

    static let editTreatmentTitle:String = {
        return NSLocalizedString("treatments_edit_title", tableName: filename, bundle: Bundle.main, value: "Edit Treatment", comment: "Title of edit treatment view.")
    }()

    static let filterTreatmentsLabel:String = {
        return NSLocalizedString("treatments_filterTreatmentsLabel", tableName: filename, bundle: Bundle.main, value: "Filter", comment: "Section header above the treatment type filter chips.")
    }()

    static let noTreatmentsToShow:String = {
        return NSLocalizedString("treatments_noTreatmentsToShow", tableName: filename, bundle: Bundle.main, value: "No treatments to show for this date.", comment: "Shown when no treatments match the current date and filters.")
    }()

    static let treatmentType: String = {
        return NSLocalizedString("treatments_treatmentType", tableName: filename, bundle: Bundle.main, value: "Treatment Type", comment: "Section heading when choosing a new treatment type.")
    }()

    static let type:String = {
        return NSLocalizedString("treatments_type", tableName: filename, bundle: Bundle.main, value: "Type", comment: "Treatment type label.")
    }()

    static let value:String = {
        return NSLocalizedString("treatments_value", tableName: filename, bundle: Bundle.main, value: "Value", comment: "Treatment value label.")
    }()

    static let notes:String = {
        return NSLocalizedString("treatments_notes", tableName: filename, bundle: Bundle.main, value: "Notes", comment: "Treatment note text label.")
    }()

    static let notePlaceholder:String = {
        return NSLocalizedString("treatments_notePlaceholder", tableName: filename, bundle: Bundle.main, value: "Enter note", comment: "Placeholder for a treatment note")
    }()

    static let treatmentDeleted:String = {
        return NSLocalizedString("treatments_treatmentDeleted", tableName: filename, bundle: Bundle.main, value: "Treatment deleted", comment: "Banner after deleting a treatment.")
    }()

    static let undoDelete:String = {
        return NSLocalizedString("treatments_undoDelete", tableName: filename, bundle: Bundle.main, value: "Undo", comment: "Button that puts a deleted treatment back.")
    }()

    static let deleteTreatment:String = {
        return NSLocalizedString("treatments_deleteTreatment", tableName: filename, bundle: Bundle.main, value: "Delete Treatment", comment: "Delete treatment button title.")
    }()

    static let invalidValueMessage:String = {
        return NSLocalizedString("treatments_invalidValueMessage", tableName: filename, bundle: Bundle.main, value: "Please enter a valid value greater than zero.", comment: "Shown when a treatment value is invalid.")
    }()

    static let invalidNoteMessage:String = {
        return NSLocalizedString("treatments_invalidNoteMessage", tableName: filename, bundle: Bundle.main, value: "Please enter a note.", comment: "Shown when a note treatment is missing text.")
    }()

    static let saveTreatment:String = {
        return NSLocalizedString("treatments_saveTreatment", tableName: filename, bundle: Bundle.main, value: "Save", comment: "Save treatment button title.")
    }()

    static let showInList = NSLocalizedString("treatments_showInList", tableName: filename, bundle: .main, value: "Show in the whole list", comment: "title of the menu section that chooses which entries the treatments list shows")
    static let smallBoluses = NSLocalizedString("treatments_smallBoluses", tableName: filename, bundle: .main, value: "Small boluses", comment: "filter of the boluses below the small-bolus threshold")
    static let pumpBasal = NSLocalizedString("treatments_pumpBasal", tableName: filename, bundle: .main, value: "Pump basal", comment: "filter of a pump's basal records")
    static let basalTotal = NSLocalizedString("treatments_basalTotal", tableName: filename, bundle: .main, value: "Basal", comment: "the day's basal insulin, above its sum")
    static let bolusAmountFormat = NSLocalizedString("treatments_bolusAmount", tableName: filename, bundle: .main, value: "bolus %1$@ %2$@", comment: "sum of a part of the day: bolus insulin and its unit")
    static let basalAmountFormat = NSLocalizedString("treatments_basalAmount", tableName: filename, bundle: .main, value: "basal %1$@ %2$@", comment: "sum of a part of the day: basal insulin and its unit")
    static let hiddenAmountFormat = NSLocalizedString("treatments_hiddenAmount", tableName: filename, bundle: .main, value: "hidden: %@", comment: "under the sum of a part of the day: doses and carbs that the menu's filters hide")
    static let filterAll = NSLocalizedString("treatments_filterAll", tableName: filename, bundle: .main, value: "All", comment: "treatments filter: every entry")
    static let filterInsulin = NSLocalizedString("treatments_filterInsulin", tableName: filename, bundle: .main, value: "Insulin", comment: "treatments filter: boluses and basal insulin")
    static let filterMeasurements = NSLocalizedString("treatments_filterMeasurements", tableName: filename, bundle: .main, value: "Checks", comment: "treatments filter: fingersticks, ketones and blood pressure")
    static let fingerstick = NSLocalizedString("treatments_fingerstick", tableName: filename, bundle: .main, value: "Fingerstick", comment: "short name of a blood glucose check in the treatments list")
    static let hiddenByFilters = NSLocalizedString("treatments_hiddenByFilters", tableName: filename, bundle: .main, value: "Hidden by the \"…\" menu: %d", comment: "below the list: how many of the day's entries the menu's filters hide")
    // The entry panel over Home

    static let entryNow = NSLocalizedString("treatments_entryNow", tableName: filename, bundle: .main, value: "Now", comment: "Time chip of the entry panel: the entry is dated now.")
    static let entryMinutesAgo = NSLocalizedString("treatments_entryMinutesAgo", tableName: filename, bundle: .main, value: "%d min ago", comment: "Time menu of the entry panel.")
    static let entryOtherTime = NSLocalizedString("treatments_entryOtherTime", tableName: filename, bundle: .main, value: "Other time", comment: "Time menu of the entry panel: opens the date picker.")
    static let entryMore = NSLocalizedString("treatments_entryMore", tableName: filename, bundle: .main, value: "More", comment: "Button of the entry panel that opens the full form.")
    static let entryLess = NSLocalizedString("treatments_entryLess", tableName: filename, bundle: .main, value: "Back to the short panel", comment: "Accessibility label of the button that closes the full form.")
    static let entryHideKeyboard = NSLocalizedString("treatments_entryHideKeyboard", tableName: filename, bundle: .main, value: "Hide keyboard", comment: "Accessibility label.")
    static let entryFood = NSLocalizedString("treatments_entryFood", tableName: filename, bundle: .main, value: "Food", comment: "Chip of the entry panel that opens the food library.")
    static let entryPhoto = NSLocalizedString("treatments_entryPhoto", tableName: filename, bundle: .main, value: "Photo", comment: "Chip of the entry panel that estimates carbs from a photo.")
    static let entrySaveBolus = NSLocalizedString("treatments_entrySaveBolus", tableName: filename, bundle: .main, value: "Save bolus %@", comment: "Save button with the amount and its unit.")
    static let entrySaveBasal = NSLocalizedString("treatments_entrySaveBasal", tableName: filename, bundle: .main, value: "Save basal %@", comment: "Save button with the amount and its unit.")
    static let entrySaveCarbs = NSLocalizedString("treatments_entrySaveCarbs", tableName: filename, bundle: .main, value: "Save %@ of carbs", comment: "Save button with the amount and its unit.")
    static let entrySaveCarbsAndBolus = NSLocalizedString("treatments_entrySaveCarbsAndBolus", tableName: filename, bundle: .main, value: "Save %@ and bolus %@", comment: "Save button: carbs, then the insulin logged with them.")
    static let entrySaveBgCheck = NSLocalizedString("treatments_entrySaveBgCheck", tableName: filename, bundle: .main, value: "Save BG check %@", comment: "Save button with the glucose value and its unit.")
    static let entrySaveExercise = NSLocalizedString("treatments_entrySaveExercise", tableName: filename, bundle: .main, value: "Save exercise %@", comment: "Save button with the minutes.")
    static let entrySaveKetones = NSLocalizedString("treatments_entrySaveKetones", tableName: filename, bundle: .main, value: "Save ketones %@", comment: "Save button with the value and its unit.")
    static let entrySaveNote = NSLocalizedString("treatments_entrySaveNote", tableName: filename, bundle: .main, value: "Save note", comment: "Save button of a note.")

    static let entryLastFormat = NSLocalizedString("treatments_entryLastFormat", tableName: filename, bundle: .main, value: "last entry: %1$@, %2$@", comment: "Home, long press on the plus button: the amount and time of the last entry, under its type")
    static let entryAllTypes = NSLocalizedString("treatments_entryAllTypes", tableName: filename, bundle: .main, value: "All entry types", comment: "Home, long press on the plus button: opens the list of types")
}
