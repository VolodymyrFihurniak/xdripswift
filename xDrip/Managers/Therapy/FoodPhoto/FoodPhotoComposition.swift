//
//  FoodPhotoComposition.swift
//  xdrip
//
//  Food photo (fork extension): from what a model says is on the plate to a meal in grams.
//  A model (on the phone, or optionally a cloud model) names the foods and their shares of the volume; the
//  measured volume (`FoodVolumeEstimator`) and the density of each food turn that into grams, and the food
//  library supplies carbohydrate, protein and fat per 100 g. Everything here is pure and tested; the engines
//  that talk to a model are in `FoodPhotoEngines.swift`.
//

import Foundation
import os

// MARK: - What a model answers

/// One label from the on-device image classifier (Vision), e.g. "rice" 0.62.
struct FoodPhotoLabel: Equatable {
    let identifier: String
    let confidence: Double
}

/// One food a model sees on the plate.
struct FoodPhotoGuess: Codable, Equatable {
    var name: String
    /// Share of the food's volume, 0...1 (scaled to add up to 1 by `sanitised`).
    var share: Double
    /// Used only when the food is not in the library.
    var carbsPer100: Double?
    var proteinPer100: Double?
    var fatPer100: Double?
    /// The model's own weight estimate; used only when no volume was measured.
    var grams: Double?
}

struct FoodPhotoGuessList: Equatable {
    var items: [FoodPhotoGuess]
    var note: String?

    static let maximumItems = 12
    static let maximumGrams = 2000.0

    /// Drops what cannot be a food line, clamps every number into a plausible range and scales the shares so
    /// that they add up to 1. A model's answer is never trusted as it comes.
    func sanitised() -> FoodPhotoGuessList {
        var kept: [FoodPhotoGuess] = []
        for original in items {
            var item = original
            let name = item.name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty, name.count <= 80 else { continue }
            item.name = name
            // Not capped at 1: a model that answers in percent (60 and 40) still gives the right proportions.
            item.share = item.share.isFinite ? min(max(item.share, 0), 1e6) : 0
            item.carbsPer100 = Self.percentage(item.carbsPer100)
            item.proteinPer100 = Self.percentage(item.proteinPer100)
            item.fatPer100 = Self.percentage(item.fatPer100)
            // Carbohydrate, protein and fat of 100 g cannot add up to more than 100 g.
            let macros = (item.carbsPer100 ?? 0) + (item.proteinPer100 ?? 0) + (item.fatPer100 ?? 0)
            if macros > 101 {
                item.carbsPer100 = nil
                item.proteinPer100 = nil
                item.fatPer100 = nil
            }
            if let grams = item.grams, grams.isFinite, grams > 0 {
                item.grams = min(grams, Self.maximumGrams)
            } else {
                item.grams = nil
            }
            if item.share <= 0 && item.grams == nil { continue }
            kept.append(item)
            if kept.count == Self.maximumItems { break }
        }
        let total = kept.reduce(0) { $0 + $1.share }
        if total > 0 {
            for index in kept.indices { kept[index].share /= total }
        }
        return FoodPhotoGuessList(items: kept, note: note?.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    private static func percentage(_ value: Double?) -> Double? {
        guard let value, value.isFinite, value >= 0, value <= 100 else { return nil }
        return value
    }
}

// MARK: - From guesses to grams

struct FoodPhotoMeal: Equatable {
    struct Line: Equatable {
        var food: FoodItem
        var grams: Double
        /// The food was found in the library (otherwise its numbers are the model's own).
        var inLibrary: Bool
        /// The density came from the library's own household measure (a cup, a tablespoon), not the default.
        var densityKnown: Bool
    }

    var lines: [Line]
    /// Names the model gave without any nutrition numbers, so they could not be used.
    var unresolved: [String]
    var volumeMl: Double?
    /// No volume and no weight from the model: the amounts are a typical portion each.
    var usedTypicalPortions: Bool

    /// The lines as the meal editor takes them, in whole grams.
    var ingredients: [MealIngredient] {
        lines.map { MealIngredient(food: $0.food, grams: $0.grams.rounded()) }
    }
}

enum FoodPhotoMealBuilder {
    static let millilitresPerCup = 236.5882365
    static let millilitresPerTablespoon = 14.78676478125
    static let millilitresPerTeaspoon = 4.92892159375
    /// For a food without a household measure in millilitres: the density of water. It is an assumption, flagged
    /// on the line (`densityKnown == false`) and in the notice.
    static let defaultDensity = 1.0

    /// Grams per millilitre of food as it is piled on a plate, from the library's own cup (else tablespoon,
    /// else teaspoon) weight: 1 cup of cooked white rice weighs 158 g, so 158 / 236.588 = 0.668 g/mL.
    static func density(of food: FoodItem) -> (value: Double, known: Bool) {
        let measures: [(name: String, millilitres: Double)] = [("cup", millilitresPerCup), ("tbsp", millilitresPerTablespoon), ("tsp", millilitresPerTeaspoon)]
        for measure in measures {
            if let portion = food.portions.first(where: { $0.name == measure.name }), portion.grams > 0 {
                return (portion.grams / measure.millilitres, true)
            }
        }
        return (defaultDensity, false)
    }

    /// `library` is searched by name (English, plus the person's own foods); `display` maps a library key to the
    /// food shown to the person (the staples are named in the device language).
    static func build(_ list: FoodPhotoGuessList, volumeMl: Double?, library: [FoodItem], display: [String: FoodItem] = [:]) -> FoodPhotoMeal {
        let clean = list.sanitised()
        var volume: Double?
        if let candidate = volumeMl, candidate.isFinite, candidate > 0 { volume = candidate }
        var lines: [FoodPhotoMeal.Line] = []
        var unresolved: [String] = []
        var typical = false
        for guess in clean.items {
            let food: FoodItem
            let densityOwner: FoodItem
            let inLibrary: Bool
            if let found = match(guess.name, in: library) {
                food = display[found.key] ?? found
                densityOwner = found
                inLibrary = true
            } else if let carbs = guess.carbsPer100 {
                food = FoodItem(key: "photo:" + FoodLibrary.normalized(guess.name), name: guess.name, carbsPer100: carbs,
                                proteinPer100: guess.proteinPer100 ?? 0, fatPer100: guess.fatPer100 ?? 0, portions: [], source: .custom)
                densityOwner = food
                inLibrary = false
            } else {
                unresolved.append(guess.name)
                continue
            }
            let measured = Self.density(of: densityOwner)
            var grams: Double
            if let volume = volume, guess.share > 0 {
                grams = volume * guess.share * measured.value
            } else if let direct = guess.grams {
                grams = direct
            } else {
                grams = food.portions.first?.grams ?? 100
                typical = true
            }
            grams = min(max(grams, 0), FoodPhotoGuessList.maximumGrams)
            lines.append(FoodPhotoMeal.Line(food: food, grams: grams, inLibrary: inLibrary, densityKnown: measured.known))
        }
        return FoodPhotoMeal(lines: lines, unresolved: unresolved, volumeMl: volume, usedTypicalPortions: typical)
    }

    // MARK: Matching a name to the library

    private static let stopWords: Set<String> = ["of", "with", "and", "in", "the", "a", "an", "on", "fresh", "homemade", "piece", "pieces"]

    /// Lower-case words of a food name, plural endings removed.
    static func words(_ text: String) -> [String] {
        FoodLibrary.normalized(text)
            .split(whereSeparator: { !$0.isLetter && !$0.isNumber })
            .map { stem(String($0)) }
            .filter { !stopWords.contains($0) }
    }

    static func stem(_ word: String) -> String {
        if word.count > 4, word.hasSuffix("ies") { return String(word.dropLast(3)) + "y" }
        if word.count > 3, word.hasSuffix("s"), !word.hasSuffix("ss") { return String(word.dropLast()) }
        return word
    }

    /// Equal, or one is the start of the other and at least four letters long ("potato" and "potatoe").
    private static func wordsMatch(_ a: String, _ b: String) -> Bool {
        if a == b { return true }
        guard min(a.count, b.count) >= 4 else { return false }
        return a.hasPrefix(b) || b.hasPrefix(a)
    }

    /// The library food that best fits a model's name. Every word of the name must appear in the food's name.
    /// Among those: the same set of words wins; then a food whose own name (the part before the first comma) uses
    /// only words of the name ("Rice" in "Rice, white, cooked", but not "Rice cakes" for "rice"); then not-dry
    /// (unless the name says dry or raw); then a food whose first word is one of the name's words; then the
    /// library order, which lists a food's plain forms before its products.
    static func match(_ name: String, in foods: [FoodItem]) -> FoodItem? {
        let query = words(name)
        guard !query.isEmpty else { return nil }
        let wantsDry = query.contains("dry") || query.contains("raw") || query.contains("uncooked")
        let querySet = Set(query)
        var best: (rank: [Int], food: FoodItem)?
        for (index, food) in foods.enumerated() {
            let candidate = words(food.name)
            guard let head = candidate.first else { continue }
            let everyWordFound = query.allSatisfy { word in candidate.contains(where: { wordsMatch(word, $0) }) }
            guard everyWordFound else { continue }
            let sameWords = Set(candidate) == querySet ? 0 : 1
            let dry = (!wantsDry && candidate.contains("dry")) ? 1 : 0
            let startsWithFood = query.contains(head) ? 0 : 1
            // The food's own name (the part before the first comma) is made of words the name has: "Rice" in
            // "Rice, white, cooked", but not "Rice cakes" for the name "rice".
            let firstSegment = food.name.split(separator: ",", maxSplits: 1, omittingEmptySubsequences: true).first.map(String.init) ?? food.name
            let covered = Set(words(firstSegment)).isSubset(of: querySet) ? 0 : 1
            let rank = [sameWords, covered, dry, startsWithFood, index]
            if let current = best, !rank.lexicographicallyPrecedes(current.rank) { continue }
            best = (rank, food)
        }
        return best?.food
    }
}

/// The library the photo flow matches against: the person's own foods and the English staple names, plus the
/// staples as shown in the device language.
enum FoodPhotoLibrary {
    static func matching(defaults: UserDefaults = .standard) -> (library: [FoodItem], display: [String: FoodItem]) {
        let english = FoodLibrary.parseStaples(FoodLibrary.stapleTable, ukrainian: false)
        let display = Dictionary(FoodLibrary.staples.map { ($0.key, $0) }, uniquingKeysWith: { first, _ in first })
        return (FoodLibrary.custom(defaults: defaults) + english, display)
    }
}

// MARK: - Prompts

/// What an engine is given.
struct FoodPhotoEngineInput {
    var jpeg: Data?
    var labels: [FoodPhotoLabel]
    var volumeMl: Double?
    /// What the person typed ("pasta with chicken"), if anything.
    var hint: String
    var languageCode: String
}

enum FoodPhotoPrompt {
    static func languageName(code: String) -> String { code.hasPrefix("uk") ? "Ukrainian" : "English" }

    static func cleanedHint(_ hint: String) -> String {
        let flat = hint.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        return String(flat.prefix(120))
    }

    static func volumeSentence(_ volumeMl: Double?) -> String {
        if let volumeMl = volumeMl, volumeMl.isFinite, volumeMl > 0 {
            return String(format: "The food was measured with a depth sensor: about %.0f mL in total (give or take 30 %%). Give shares of that volume and leave grams at 0.", volumeMl)
        }
        return "The food volume was not measured. For every food give grams, your estimate of its weight on the plate."
    }

    static let cloudSystem = """
    You help a person who counts carbohydrates to estimate what is on a plate from a photo.
    Name every distinct food you can see, with a generic English food-table name such as "rice, white, cooked", "chicken breast, roasted" or "tomato sauce". Ignore the plate, cutlery, drinks in glasses and the table.
    For each food give: share, its fraction of the total food volume as seen from above (the shares add up to 1); carbs_per_100g, protein_per_100g and fat_per_100g, grams per 100 g of the food as served; and grams, its weight on the plate when the volume was not measured (otherwise 0).
    If you are unsure what something is, say the most likely food and keep its share small rather than inventing detail. If there is no food in the photo, return an empty items list. Answer with the JSON object only.
    """

    static func cloudUser(_ input: FoodPhotoEngineInput) -> String {
        var parts = [volumeSentence(input.volumeMl)]
        let hint = cleanedHint(input.hint)
        if !hint.isEmpty { parts.append("The person describes the meal as: \(hint)") }
        parts.append("Write the note field as one short sentence in \(languageName(code: input.languageCode)).")
        return parts.joined(separator: "\n")
    }

    /// For the small vision models that run on the phone: they cannot fill a form with six numbers per food, so they
    /// are only asked for the names and their shares. The nutrition then comes from the food library. The role goes in
    /// the system turn; the instructions follow the photo in the user's turn, where small models follow them best.
    static let listSystem = "You recognise the foods on a plate in a photo for a person who counts carbohydrates. You answer with a short list and nothing else."

    /// The food names a small model may copy: the person's own foods first, then the English names of the library's
    /// staples. A name copied from here is found again by `FoodPhotoMealBuilder.match`; a name the model invents often
    /// is not, and then the food has no nutrition values at all.
    static func vocabulary(custom: [FoodItem], staples: [FoodItem]) -> [String] {
        var seen = Set<String>()
        var names: [String] = []
        for food in Array(custom.prefix(maximumCustomNames)) + staples {
            let name = food.name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty, name.count <= 60, seen.insert(FoodLibrary.normalized(name)).inserted else { continue }
            names.append(name)
        }
        return names
    }

    static let maximumCustomNames = 40

    static func foodNames(defaults: UserDefaults = .standard) -> [String] {
        vocabulary(custom: FoodLibrary.custom(defaults: defaults), staples: FoodLibrary.parseStaples(FoodLibrary.stapleTable, ukrainian: false))
    }

    static func listUser(_ input: FoodPhotoEngineInput, foodNames: [String] = FoodPhotoPrompt.foodNames()) -> String {
        var lines = [
            "Look at the photo and write down the foods on the plate.",
            "Write one line per food, in exactly this form:",
            "food name | percent",
            "The percent is how much of all the food on the plate it makes up, as a whole number. The percentages add up to 100. Write at most 6 lines.",
            "For the food name, copy a name from the food list below, letter for letter. Only when no name in the list fits, write a short, common English name instead.",
            "Ignore the plate, cutlery, glasses and the table. If there is no food in the photo, write: none",
            "Write the lines only, with no other words."
        ]
        let hint = cleanedHint(input.hint)
        if !hint.isEmpty { lines.append("The person says the meal is: \(hint)") }
        if !foodNames.isEmpty { lines.append("The food list: " + foodNames.joined(separator: "; ")) }
        lines.append("Now write the lines for this photo.")
        return lines.joined(separator: "\n")
    }

    static let localInstructions = """
    You help a person who counts carbohydrates. You are given the labels an image classifier found in a photo of a meal, the measured volume of the food and sometimes the person's own words.
    Name the foods that are really on the plate with generic English food-table names such as "rice, white, cooked". Ignore labels that are not food (plate, table, cutlery, kitchen, person).
    For each food give its share of the food volume (the shares add up to 1), its carbohydrate, protein and fat in grams per 100 g of the food as served, and grams, its weight on the plate when the volume was not measured (otherwise 0).
    If the labels do not say what the food is, return fewer foods instead of inventing them.
    """

    static func localPrompt(_ input: FoodPhotoEngineInput) -> String {
        var lines: [String] = []
        let labels = input.labels.prefix(10).map { String(format: "%@ %.2f", $0.identifier.replacingOccurrences(of: "_", with: " "), $0.confidence) }
        lines.append("Classifier labels: " + (labels.isEmpty ? "none" : labels.joined(separator: ", ")))
        lines.append(volumeSentence(input.volumeMl))
        let hint = cleanedHint(input.hint)
        if !hint.isEmpty { lines.append("The person describes the meal as: \(hint)") }
        return lines.joined(separator: "\n")
    }
}

// MARK: - Engines and the order they are asked in

enum FoodPhotoEngineKind: String, Equatable {
    case local
    case cloud
}

enum FoodPhotoEngineError: Error, Equatable, LocalizedError {
    case unavailable(String)
    case noPhoto
    case noAnswer
    case missingKey
    case http(status: Int, message: String?)
    case network(String)
    case refused
    case truncated
    case invalidResponse
    case mlx(String)
    case mlxNotReady
    /// The model needs more memory than the app can have right now (megabytes).
    case mlxMemory(requiredMB: Int, availableMB: Int)
    /// The vision model needs the graphics processor, which iOS does not give to an app that is not on screen.
    case appInBackground
    case missingModel
    case invalidEndpoint
    /// Apple's model failed while answering; the text is what the system reported.
    case apple(String)
    /// Apple's model does not support the language set on this phone (the text names it).
    case appleLanguage(String)
    /// Apple's model reads only the classifier's labels, and there were none and no words from the person.
    case appleNeedsWords
    /// A request made with the person's ChatGPT plan failed (not signed in, limit reached, not eligible…).
    case chatGPT(ChatGPTProblem)

    var errorDescription: String? {
        switch self {
        case let .unavailable(reason):
            return String(format: ExperimentalTexts.text("foodPhoto.error.unavailable", "The on-device model is not available: %@"), reason)
        case .noPhoto:
            return ExperimentalTexts.text("foodPhoto.error.noPhoto", "There is no photo to send.")
        case .noAnswer:
            return ExperimentalTexts.text("foodPhoto.error.noAnswer", "The model could not tell what the food is.")
        case .missingKey:
            return ExperimentalTexts.text("foodPhoto.error.missingKey", "No API key is saved.")
        case let .http(status, message):
            if status == 401 || status == 403 { return ExperimentalTexts.text("foodPhoto.error.key", "The cloud service did not accept the API key.") }
            if status == 429 { return ExperimentalTexts.text("foodPhoto.error.rate", "The cloud service is busy or the limit is reached. Try again later.") }
            return String(format: ExperimentalTexts.text("foodPhoto.error.http", "The cloud service answered with an error (HTTP %d): %@"), Int32(status), message ?? "-")
        case let .network(text):
            return String(format: ExperimentalTexts.text("foodPhoto.error.network", "The cloud service could not be reached: %@"), text)
        case .refused:
            return ExperimentalTexts.text("foodPhoto.error.refused", "The cloud model declined to answer.")
        case .truncated:
            return ExperimentalTexts.text("foodPhoto.error.truncated", "The cloud model's answer was cut off.")
        case .invalidResponse:
            return ExperimentalTexts.text("foodPhoto.error.invalid", "The cloud model's answer could not be read.")
        case let .mlx(text):
            return String(format: ExperimentalTexts.text("foodPhoto.error.mlx", "The vision model on this phone failed: %@"), text)
        case .mlxNotReady:
            return ExperimentalTexts.text("foodPhoto.error.mlxNotReady", "The vision model is not downloaded yet. Download it in Settings > Experimental features > Food photo.")
        case let .mlxMemory(required, available):
            return String(format: ExperimentalTexts.text("foodPhoto.error.mlxMemory", "This model needs about %d MB of free memory and the app can use about %d MB now. Close other apps, or choose a smaller model."),
                          Int32(required), Int32(available))
        case .appInBackground:
            return ExperimentalTexts.text("foodPhoto.error.background", "The vision model works only while the app is on screen. Keep the screen on and try again.")
        case .missingModel:
            return ExperimentalTexts.text("foodPhoto.error.missingModel", "No model name is set for this service.")
        case .invalidEndpoint:
            return ExperimentalTexts.text("foodPhoto.error.endpoint", "The service address is not valid. Use an address that starts with https://.")
        case let .apple(text):
            return String(format: ExperimentalTexts.text("foodPhoto.error.apple", "Apple Intelligence could not answer: %@"), text)
        case let .appleLanguage(language):
            return String(format: ExperimentalTexts.text("foodPhoto.apple.language", "Apple Intelligence does not support the language of this iPhone (%@). Use the MLX vision model or the cloud instead."), language)
        case .appleNeedsWords:
            return ExperimentalTexts.text("foodPhoto.error.appleNeedsWords", "Apple's model reads only labels, and the phone found none in this photo. Type what the meal is in the field above and try again.")
        case let .chatGPT(problem):
            return problem.text
        }
    }
}

protocol FoodPhotoEngine {
    var kind: FoodPhotoEngineKind { get }
    /// Names the engine in the list of problems, so that a person can tell which one failed.
    var title: String { get }
    func identify(_ input: FoodPhotoEngineInput) async throws -> FoodPhotoGuessList
}

extension FoodPhotoEngine {
    var title: String {
        switch kind {
        case .local: return ExperimentalTexts.text("foodPhoto.local.header", "On this phone")
        case .cloud: return ExperimentalTexts.text("foodPhoto.engineTitle.cloud", "Cloud")
        }
    }
}

struct FoodPhotoAnalysis: Equatable {
    var list: FoodPhotoGuessList
    var engine: FoodPhotoEngineKind
    /// What went wrong with the engines asked before this one.
    var problems: [String]
}

struct FoodPhotoFailure: Error, Equatable {
    var problems: [String]
}

enum FoodPhotoPipeline {
    private static let log = OSLog(subsystem: ConstantsLog.subSystem, category: ConstantsLog.categoryFoodPhoto)

    /// On the phone first; the cloud only as the fallback, and only when it is switched on, has a key and there
    /// is a photo to send.
    static func order(localEnabled: Bool, localAvailable: Bool, cloudEnabled: Bool, hasKey: Bool, hasPhoto: Bool) -> [FoodPhotoEngineKind] {
        var kinds: [FoodPhotoEngineKind] = []
        if localEnabled && localAvailable { kinds.append(.local) }
        if cloudEnabled && hasKey && hasPhoto { kinds.append(.cloud) }
        return kinds
    }

    /// "Engine: what went wrong".
    private static func problem(_ engine: FoodPhotoEngine, _ text: String) -> String {
        engine.title + ": " + text
    }

    /// Asks the engines in order and returns the first usable answer. Before a cloud engine runs, `confirmCloud` is
    /// asked, every time: the photo leaves the phone only when the person says so for that photo. An answer with
    /// items is still passed over when `isUsable` says no meal can be made from it (for instance every food is
    /// unknown and has no nutrition values), so the next engine, the cloud fallback, gets its turn.
    static func run(engines: [FoodPhotoEngine], input: FoodPhotoEngineInput, confirmCloud: () async -> Bool,
                    isUsable: (FoodPhotoGuessList) -> Bool = { _ in true }) async -> Result<FoodPhotoAnalysis, FoodPhotoFailure> {
        var problems: [String] = []
        for engine in engines {
            if engine.kind == .cloud {
                let allowed = await confirmCloud()
                if !allowed {
                    problems.append(ExperimentalTexts.text("foodPhoto.error.declined", "The photo was not sent to the cloud."))
                    continue
                }
            }
            do {
                let list = try await engine.identify(input).sanitised()
                if list.items.isEmpty {
                    problems.append(problem(engine, FoodPhotoEngineError.noAnswer.localizedDescription))
                    continue
                }
                let named = list.items.prefix(4).map { "\"" + String($0.name.prefix(40)) + "\"" }.joined(separator: ", ")
                if !isUsable(list) {
                    trace("in FoodPhotoPipeline, %{public}@ named %{public}@, none of it usable", log: log,
                          category: ConstantsLog.categoryFoodPhoto, type: .info, engine.title, named)
                    problems.append(problem(engine, String(format: ExperimentalTexts.text("foodPhoto.error.nothingUsableNamed", "The model named %@, but none of it could be used. Try again, or add the foods from the food library."), named)))
                    continue
                }
                trace("in FoodPhotoPipeline, %{public}@ named %{public}@", log: log,
                      category: ConstantsLog.categoryFoodPhoto, type: .info, engine.title, named)
                return .success(FoodPhotoAnalysis(list: list, engine: engine.kind, problems: problems))
            } catch {
                trace("in FoodPhotoPipeline, %{public}@ failed: %{public}@", log: log,
                      category: ConstantsLog.categoryFoodPhoto, type: .error, engine.title, error.localizedDescription)
                problems.append(problem(engine, error.localizedDescription))
            }
        }
        return .failure(FoodPhotoFailure(problems: problems))
    }
}

// MARK: - Cloud request and answer

/// The JSON of a request to the Anthropic Messages API and the reading of its answer. Raw HTTP, because there is
/// no Swift SDK; the key is added by the engine and never reaches a log or an error text.
enum FoodPhotoCloudCodec {
    static let endpoint = "https://api.anthropic.com/v1/messages"
    static let apiVersion = "2026-10-21"
    static let fallbackBeta = "server-side-fallback-2026-07-01"
    /// Thinking is always on for the default model and counts towards this limit.
    static let maximumTokens = 8000

    static var schema: [String: Any] {
        let number: [String: Any] = ["type": "number"]
        let item: [String: Any] = [
            "type": "object",
            "properties": [
                "name": ["type": "string"],
                "share": number,
                "carbs_per_100g": number,
                "protein_per_100g": number,
                "fat_per_100g": number,
                "grams": number
            ],
            "required": ["name", "share", "carbs_per_100g", "protein_per_100g", "fat_per_100g", "grams"],
            "additionalProperties": false
        ]
        return [
            "type": "object",
            "properties": [
                "items": ["type": "array", "items": item],
                "note": ["type": "string"]
            ],
            "required": ["items", "note"],
            "additionalProperties": false
        ]
    }

    static func requestBody(model: String, jpeg: Data, input: FoodPhotoEngineInput, withFallback: Bool) -> Data? {
        var body: [String: Any] = [
            "model": model,
            "max_tokens": maximumTokens,
            "system": FoodPhotoPrompt.cloudSystem,
            "output_config": ["format": ["type": "json_schema", "schema": schema]],
            "messages": [[
                "role": "user",
                "content": [
                    ["type": "image", "source": ["type": "base64", "media_type": "image/jpeg", "data": jpeg.base64EncodedString()]],
                    ["type": "text", "text": FoodPhotoPrompt.cloudUser(input)]
                ]
            ]]
        ]
        if withFallback { body["fallbacks"] = "default" }
        return try? JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])
    }

    static func request(apiKey: String, model: String, jpeg: Data, input: FoodPhotoEngineInput, withFallback: Bool) -> URLRequest? {
        guard let url = URL(string: endpoint), let body = requestBody(model: model, jpeg: jpeg, input: input, withFallback: withFallback) else { return nil }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 120
        request.httpBody = body
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        request.setValue(apiKey, forHTTPHeaderField: "x-api-key")
        request.setValue(apiVersion, forHTTPHeaderField: "anthropic-version")
        if withFallback { request.setValue(fallbackBeta, forHTTPHeaderField: "anthropic-beta") }
        return request
    }

    /// A 400 that complains about the fallback parameter or its beta: the request is repeated without them.
    static func rejectsFallback(status: Int, data: Data) -> Bool {
        guard status == 400, let text = String(data: data, encoding: .utf8)?.lowercased() else { return false }
        return text.contains("fallback") || text.contains("anthropic-beta")
    }

    static func parseResponse(_ data: Data, status: Int) throws -> FoodPhotoGuessList {
        let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        guard status == 200 else {
            let message = (object?["error"] as? [String: Any])?["message"] as? String
            throw FoodPhotoEngineError.http(status: status, message: message)
        }
        guard let object = object else { throw FoodPhotoEngineError.invalidResponse }
        if let stop = object["stop_reason"] as? String {
            if stop == "refusal" { throw FoodPhotoEngineError.refused }
            if stop == "max_tokens" { throw FoodPhotoEngineError.truncated }
        }
        var texts: [String] = []
        for block in (object["content"] as? [[String: Any]]) ?? [] {
            if (block["type"] as? String) == "text", let text = block["text"] as? String { texts.append(text) }
        }
        guard let list = parseGuesses(from: texts.joined(separator: "\n")) else { throw FoodPhotoEngineError.invalidResponse }
        return list
    }

    /// The first `{` to the last `}` of a text, read as {"items": [...], "note": "..."}.
    static func parseGuesses(from text: String) -> FoodPhotoGuessList? {
        guard let start = text.firstIndex(of: "{"), let end = text.lastIndex(of: "}"), start < end else { return nil }
        guard let data = String(text[start ... end]).data(using: .utf8),
              let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let entries = object["items"] as? [[String: Any]] else { return nil }
        let items = entries.compactMap { entry -> FoodPhotoGuess? in
            guard let name = entry["name"] as? String else { return nil }
            return FoodPhotoGuess(name: name, share: number(entry["share"]) ?? 0, carbsPer100: number(entry["carbs_per_100g"]),
                                  proteinPer100: number(entry["protein_per_100g"]), fatPer100: number(entry["fat_per_100g"]),
                                  grams: number(entry["grams"]))
        }
        return FoodPhotoGuessList(items: items, note: object["note"] as? String)
    }

    private static func number(_ value: Any?) -> Double? {
        if let number = value as? NSNumber { return number.doubleValue }
        if let text = value as? String { return Double(text.trimmingCharacters(in: .whitespaces)) }
        return nil
    }
}

// MARK: - Cloud providers

/// The services the photo can be sent to, after the person has switched the cloud fallback on and saved a key.
/// Anthropic is asked in its own Messages format, OpenAI in the Responses format, the others (and any address the
/// person types) in the chat-completions format that most services understand. ChatGPT is OpenAI's Responses API too,
/// but reached with the person's ChatGPT Plus or Pro plan (Sign in with ChatGPT, `FoodPhotoChatGPT.swift`) instead of a key.
enum FoodPhotoProvider: String, CaseIterable, Equatable {
    case anthropic
    case openAI
    case chatGPT
    case openRouter
    case gemini
    case custom

    /// How the request is written.
    enum Wire: Equatable {
        case anthropicMessages
        case openAIResponses
        case chatCompletions
    }

    var wire: Wire {
        switch self {
        case .anthropic: return .anthropicMessages
        // ChatGPT never goes through the OpenAI codec (its request is streamed, see `ChatGPTRequest`); the wire only says how the
        // model list is asked for (a bearer token).
        case .openAI, .chatGPT: return .openAIResponses
        case .openRouter, .gemini, .custom: return .chatCompletions
        }
    }

    /// Product names are the same in every language.
    var displayName: String {
        switch self {
        case .anthropic: return "Anthropic"
        case .openAI: return "OpenAI"
        case .chatGPT: return "ChatGPT"
        case .openRouter: return "OpenRouter"
        case .gemini: return "Google Gemini"
        case .custom: return ExperimentalTexts.text("foodPhoto.provider.custom", "Other (OpenAI-compatible)")
        }
    }

    /// The name in the list of services: for ChatGPT it says which subscription is needed.
    var menuTitle: String {
        self == .chatGPT ? ExperimentalTexts.text("foodPhoto.provider.chatGPT", "ChatGPT plan (Plus or Pro)") : displayName
    }

    /// Whether the person signs in instead of pasting a key.
    var usesSignIn: Bool { self == .chatGPT }

    /// Asked unless the person types another model. The names come from each service's own pages in December 2026
    /// and services rename models often, so Settings can also read the exact list from the service ("Load models").
    var defaultModel: String {
        switch self {
        case .anthropic: return "claude-opus-5-5"
        case .openAI: return "gpt-5.4-mini"
        case .chatGPT: return ChatGPTAuth.defaultModel
        case .openRouter: return "openai/gpt-5.4-mini"
        case .gemini: return "gemini-3.8-flash"
        case .custom: return ""
        }
    }

    var suggestedModels: [String] {
        switch self {
        case .anthropic: return ["claude-opus-5-5", "claude-sonnet-5-5", "claude-haiku-5-5"]
        case .openAI: return ["gpt-5.4-mini", "gpt-6.2-sol"]
        case .chatGPT: return [ChatGPTAuth.defaultModel]
        case .openRouter: return ["openai/gpt-5.4-mini"]
        case .gemini: return ["gemini-3.8-flash"]
        case .custom: return []
        }
    }

    /// Whether the list of models can be read only with the person's key. OpenRouter's list is public.
    var listNeedsKey: Bool { self != .openRouter }

    /// The Keychain account of the key. Anthropic keeps the account the first version used.
    var keychainAccount: String {
        switch self {
        case .anthropic: return "anthropic-api-key"
        // Not an API key: the JSON of the signed-in session (`ChatGPTSession`).
        case .chatGPT: return "chatgpt-session"
        default: return "api-key." + rawValue
        }
    }
}

/// The addresses the providers are reached at. A typed address must be a plain https address: the key and the
/// photo are never sent over an unencrypted connection.
enum FoodPhotoEndpoint {
    /// "https://host/v1": no address without https, no login in it, no query and no trailing slash.
    static func baseURL(from text: String) -> URL? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.lowercased().hasPrefix("https://"), var components = URLComponents(string: trimmed),
              let host = components.host, !host.isEmpty,
              components.user == nil, components.password == nil, components.query == nil, components.fragment == nil else { return nil }
        while components.path.hasSuffix("/") { components.path.removeLast() }
        return components.url
    }

    /// The address of the typed service: its base address plus `/chat/completions`, unless that is already there.
    static func chatCompletionsURL(base text: String) -> URL? {
        guard let base = baseURL(from: text) else { return nil }
        if base.path.hasSuffix("/chat/completions") { return base }
        return base.appendingPathComponent("chat").appendingPathComponent("completions")
    }

    static func modelsURL(base text: String) -> URL? {
        guard var base = baseURL(from: text) else { return nil }
        if base.path.hasSuffix("/chat/completions") {
            base = base.deletingLastPathComponent().deletingLastPathComponent()
        }
        return base.appendingPathComponent("models")
    }

    static func requestURL(for provider: FoodPhotoProvider, customBase: String) -> URL? {
        switch provider {
        case .anthropic: return URL(string: "https://api.anthropic.com/v1/messages")
        case .openAI: return URL(string: "https://api.openai.com/v1/responses")
        case .chatGPT: return URL(string: ChatGPTAuth.responsesURL)
        case .openRouter: return URL(string: "https://openrouter.ai/api/v1/chat/completions")
        case .gemini: return URL(string: "https://generativelanguage.googleapis.com/v1beta/openai/chat/completions")
        case .custom: return chatCompletionsURL(base: customBase)
        }
    }

    static func modelsURL(for provider: FoodPhotoProvider, customBase: String) -> URL? {
        switch provider {
        case .anthropic: return URL(string: "https://api.anthropic.com/v1/models?limit=100")
        case .openAI: return URL(string: "https://api.openai.com/v1/models")
        case .chatGPT: return URL(string: ChatGPTAuth.modelsURL)
        case .openRouter: return URL(string: "https://openrouter.ai/api/v1/models")
        case .gemini: return URL(string: "https://generativelanguage.googleapis.com/v1beta/openai/models")
        case .custom: return modelsURL(base: customBase)
        }
    }

    /// Where the photo goes, for the question that is asked before it is sent.
    static func hostName(for provider: FoodPhotoProvider, customBase: String) -> String {
        requestURL(for: provider, customBase: customBase)?.host ?? provider.displayName
    }
}

// MARK: - OpenAI-style requests and answers

/// The JSON of a request to the OpenAI Responses API or to a chat-completions service and the reading of its answer.
/// Raw HTTP like the Anthropic codec; the key is added as a bearer token and never reaches a log or an error text.
enum FoodPhotoOpenAICodec {
    /// Reasoning models count their thinking towards this limit.
    static let maximumTokens = 6000

    static func dataURL(_ jpeg: Data) -> String {
        "data:image/jpeg;base64," + jpeg.base64EncodedString()
    }

    /// `structured` asks the Responses API for the JSON schema; chat-completions services are not sent a schema,
    /// because not every one of them takes it, and the answer is read from the first `{` to the last `}` anyway.
    static func requestBody(wire: FoodPhotoProvider.Wire, model: String, jpeg: Data, input: FoodPhotoEngineInput, structured: Bool) -> Data? {
        var body: [String: Any]
        switch wire {
        case .anthropicMessages:
            return nil
        case .openAIResponses:
            body = [
                "model": model,
                "instructions": FoodPhotoPrompt.cloudSystem,
                "max_output_tokens": maximumTokens,
                "store": false,
                "input": [[
                    "role": "user",
                    "content": [
                        ["type": "input_text", "text": FoodPhotoPrompt.cloudUser(input)],
                        ["type": "input_image", "image_url": dataURL(jpeg)]
                    ]
                ]]
            ]
            if structured {
                body["text"] = ["format": ["type": "json_schema", "name": "food_photo", "strict": true, "schema": FoodPhotoCloudCodec.schema]]
            }
        case .chatCompletions:
            body = [
                "model": model,
                "max_tokens": maximumTokens,
                "messages": [
                    ["role": "system", "content": FoodPhotoPrompt.cloudSystem],
                    ["role": "user", "content": [
                        ["type": "text", "text": FoodPhotoPrompt.cloudUser(input)],
                        ["type": "image_url", "image_url": ["url": dataURL(jpeg)]]
                    ]]
                ]
            ]
        }
        return try? JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])
    }

    static func request(url: URL, apiKey: String, body: Data) -> URLRequest {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 120
        request.httpBody = body
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        request.setValue("Bearer " + apiKey, forHTTPHeaderField: "authorization")
        return request
    }

    /// A 400 that complains about the output format: the Responses request is repeated without the schema.
    static func rejectsStructuredOutput(status: Int, data: Data) -> Bool {
        guard status == 400, let text = String(data: data, encoding: .utf8)?.lowercased() else { return false }
        return ["json_schema", "text.format", "response_format", "structured", "schema"].contains { text.contains($0) }
    }

    /// The first JSON object of an answer; some services wrap an error in an array.
    static func object(from data: Data) -> [String: Any]? {
        let parsed = try? JSONSerialization.jsonObject(with: data)
        if let dictionary = parsed as? [String: Any] { return dictionary }
        return (parsed as? [Any])?.first as? [String: Any]
    }

    static func errorMessage(_ object: [String: Any]?) -> String? {
        guard let error = object?["error"] else { return nil }
        if let text = error as? String { return text }
        return (error as? [String: Any])?["message"] as? String
    }

    static func parseResponse(_ data: Data, status: Int, wire: FoodPhotoProvider.Wire) throws -> FoodPhotoGuessList {
        let parsed = object(from: data)
        guard status == 200 else { throw FoodPhotoEngineError.http(status: status, message: errorMessage(parsed)) }
        guard let parsed = parsed else { throw FoodPhotoEngineError.invalidResponse }
        // OpenRouter reports some failures of the model behind it with status 200 and only an error object.
        if parsed["error"] != nil, parsed["choices"] == nil, parsed["output"] == nil {
            throw FoodPhotoEngineError.http(status: 502, message: errorMessage(parsed))
        }
        let answer = wire == .openAIResponses ? responsesAnswer(parsed) : chatAnswer(parsed)
        if let list = FoodPhotoCloudCodec.parseGuesses(from: answer.text) { return list }
        if answer.refused { throw FoodPhotoEngineError.refused }
        if answer.truncated { throw FoodPhotoEngineError.truncated }
        throw FoodPhotoEngineError.invalidResponse
    }

    private struct Answer {
        var text = ""
        var refused = false
        var truncated = false
    }

    private static func responsesAnswer(_ object: [String: Any]) -> Answer {
        var answer = Answer()
        var texts: [String] = []
        for item in (object["output"] as? [[String: Any]]) ?? [] where (item["type"] as? String) == "message" {
            for part in (item["content"] as? [[String: Any]]) ?? [] {
                switch part["type"] as? String {
                case "output_text":
                    if let text = part["text"] as? String { texts.append(text) }
                case "refusal":
                    answer.refused = true
                default:
                    break
                }
            }
        }
        answer.text = texts.joined(separator: "\n")
        if (object["status"] as? String) == "incomplete" {
            let reason = (object["incomplete_details"] as? [String: Any])?["reason"] as? String
            if reason == "max_output_tokens" { answer.truncated = true }
            if reason == "content_filter" { answer.refused = true }
        }
        return answer
    }

    private static func chatAnswer(_ object: [String: Any]) -> Answer {
        var answer = Answer()
        let choice = (object["choices"] as? [[String: Any]])?.first
        let message = choice?["message"] as? [String: Any]
        if let text = message?["content"] as? String {
            answer.text = text
        } else if let parts = message?["content"] as? [[String: Any]] {
            answer.text = parts.compactMap { $0["text"] as? String }.joined(separator: "\n")
        }
        let refusal = (message?["refusal"] as? String) ?? ""
        let finish = choice?["finish_reason"] as? String
        answer.refused = (!refusal.isEmpty && answer.text.isEmpty) || finish == "content_filter"
        answer.truncated = finish == "length"
        return answer
    }
}

// MARK: - The list of models a service offers

/// One model of a service's list, as far as the list says.
struct FoodPhotoCloudModel: Equatable, Identifiable {
    var id: String
    /// The service's display name ("OpenAI: GPT-5.4 Mini"), else the id.
    var name: String
    /// Costs nothing to use: OpenRouter prices of zero for the prompt and the answer, or an id ending in ":free".
    var isFree: Bool
    /// Whether the model reads photos; nil when the service does not say.
    var seesPhotos: Bool?
}

/// Reads the model names from a service (the model list on the settings screen), so that a renamed model is still found.
enum FoodPhotoCloudModelList {
    /// `apiKey` may be nil for a service whose list is public (OpenRouter).
    static func request(provider: FoodPhotoProvider, apiKey: String?, customBase: String) -> URLRequest? {
        guard let url = FoodPhotoEndpoint.modelsURL(for: provider, customBase: customBase) else { return nil }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 30
        guard let apiKey = apiKey else { return provider.listNeedsKey ? nil : request }
        switch provider.wire {
        case .anthropicMessages:
            request.setValue(apiKey, forHTTPHeaderField: "x-api-key")
            request.setValue(FoodPhotoCloudCodec.apiVersion, forHTTPHeaderField: "anthropic-version")
        case .openAIResponses, .chatCompletions:
            request.setValue("Bearer " + apiKey, forHTTPHeaderField: "authorization")
        }
        return request
    }

    private static let notChatModels = ["embedding", "tts", "whisper", "dall-e", "moderation", "audio", "realtime", "transcribe",
                                        "image", "sora", "davinci", "babbage", "search", "codex", "live"]

    /// The models that can answer with text, free ones first, then by id. OpenRouter names the input kinds and the
    /// prices of each model; for OpenAI and Gemini the names of models that only make pictures, speech or vectors are
    /// left out.
    static func entries(_ data: Data, provider: FoodPhotoProvider) -> [FoodPhotoCloudModel] {
        guard let object = FoodPhotoOpenAICodec.object(from: data), let list = object["data"] as? [[String: Any]] else { return [] }
        var models: [FoodPhotoCloudModel] = []
        for entry in list {
            guard var id = entry["id"] as? String, !id.isEmpty else { continue }
            if id.hasPrefix("models/") { id = String(id.dropFirst("models/".count)) }
            let lower = id.lowercased()
            var sees: Bool?
            switch provider {
            case .anthropic, .custom, .chatGPT:
                break
            case .openAI:
                let isGPT = lower.hasPrefix("gpt-")
                let isO = lower.count > 1 && lower.hasPrefix("o") && (lower.dropFirst().first?.isNumber ?? false)
                guard isGPT || isO, !notChatModels.contains(where: { lower.contains($0) }) else { continue }
            case .gemini:
                guard lower.contains("gemini"), !notChatModels.contains(where: { lower.contains($0) }) else { continue }
            case .openRouter:
                if let architecture = entry["architecture"] as? [String: Any] {
                    if let inputs = architecture["input_modalities"] as? [String] { sees = inputs.contains("image") }
                    if let outputs = architecture["output_modalities"] as? [String], !outputs.contains("text") { continue }
                }
            }
            let named = (entry["name"] as? String) ?? (entry["display_name"] as? String) ?? ""
            let free = provider == .openRouter && isFree(entry, id: id)
            models.append(FoodPhotoCloudModel(id: id, name: named.isEmpty ? id : named, isFree: free, seesPhotos: sees))
        }
        var seen = Set<String>()
        let unique = models.filter { seen.insert($0.id).inserted }
        let sorted = unique.sorted { first, second in
            if first.isFree != second.isFree { return first.isFree }
            return first.id.lowercased() < second.id.lowercased()
        }
        return Array(sorted.prefix(1000))
    }

    /// The ids of the models that can answer about a photo, as far as the list says (a model the list says cannot
    /// read photos is left out).
    static func parse(_ data: Data, provider: FoodPhotoProvider) -> [String] {
        entries(data, provider: provider).filter { $0.seesPhotos != false }.map { $0.id }
    }

    /// OpenRouter prices are texts such as "0.0000025"; a free model has zero for the prompt and for the answer. A
    /// variable price ("-1") is not free.
    private static func isFree(_ entry: [String: Any], id: String) -> Bool {
        if id.lowercased().hasSuffix(":free") { return true }
        guard let pricing = entry["pricing"] as? [String: Any] else { return false }
        func price(_ key: String) -> Double? {
            if let text = pricing[key] as? String { return Double(text) }
            if let number = pricing[key] as? NSNumber { return number.doubleValue }
            return nil
        }
        guard let prompt = price("prompt"), let completion = price("completion") else { return false }
        return prompt == 0 && completion == 0
    }
}

// MARK: - A model's answer as a plain list

/// Small vision models are asked for lines like `rice | 50`. This reads those lines, and also what such a model
/// writes instead: `- Rice: 50%`, `1. rice (about 50 %)`, `50% rice` or a bare name per line. Prose and headings
/// are skipped. Nothing here knows the food's nutrition: the library gives that.
enum FoodPhotoPlainListCodec {
    private static let notFood: Set<String> = ["none", "n/a", "no food", "nothing", "food", "foods", "list", "meal", "plate", "ingredients", "image", "photo", "food name", "name", "percent"]
    private static let proseStarts = ["here", "the image", "the photo", "this image", "this photo", "i ", "sorry", "there ", "in the", "it "]

    private static let percentFirst = #"^(\d+(?:[.,]\d+)?)\s*%\s*[-:|–—]?\s*(.+)$"#
    private static let numberAfterSeparator = #"^(.*?)\s*(?:[|:;,=(–—-]|\babout\b|\bapprox(?:imately)?\b|~)\s*(\d+(?:[.,]\d+)?)\s*%?\s*\)?\s*\.?\s*$"#
    private static let numberWithPercent = #"^(.*?)\s*(\d+(?:[.,]\d+)?)\s*%\s*\)?\s*\.?\s*$"#

    static func parse(_ text: String) -> FoodPhotoGuessList? {
        // A JSON answer that did not parse is not a list.
        guard !text.contains("{"), !text.contains("[") else { return nil }
        var entries: [(name: String, share: Double?)] = []
        var seen = Set<String>()
        for line in text.components(separatedBy: .newlines) {
            guard let entry = entry(from: line), seen.insert(FoodLibrary.normalized(entry.name)).inserted else { continue }
            entries.append(entry)
            if entries.count == FoodPhotoGuessList.maximumItems { break }
        }
        guard !entries.isEmpty else { return nil }
        // A line without a number gets the mean of the others; no numbers at all means equal shares.
        let known = entries.compactMap { $0.share }
        let fallback = known.isEmpty ? 1.0 : known.reduce(0, +) / Double(known.count)
        return FoodPhotoGuessList(items: entries.map { FoodPhotoGuess(name: $0.name, share: $0.share ?? fallback) }, note: nil)
    }

    static func entry(from raw: String) -> (name: String, share: Double?)? {
        var line = raw.replacingOccurrences(of: "**", with: "").replacingOccurrences(of: "`", with: "")
        line = line.replacingOccurrences(of: #"^\s*(?:[-*•·#>]+|\d{1,2}[.)])\s+"#, with: "", options: .regularExpression)
        line = line.trimmingCharacters(in: .whitespaces)
        guard !line.isEmpty, !line.hasSuffix(":") else { return nil }
        var name = line
        var share: Double?
        if let groups = captures(percentFirst, in: line) {
            share = percent(groups[1])
            name = groups[2] ?? ""
        } else if let groups = captures(numberAfterSeparator, in: line) {
            share = percent(groups[2])
            name = groups[1] ?? ""
        } else if let groups = captures(numberWithPercent, in: line) {
            share = percent(groups[2])
            name = groups[1] ?? ""
        }
        name = name.trimmingCharacters(in: CharacterSet(charactersIn: " \t.,:;|-–—()\"'*_"))
        let lower = name.lowercased()
        guard !name.isEmpty, name.rangeOfCharacter(from: .letters) != nil, name.count <= 60,
              name.split(separator: " ").count <= 6, !name.contains(". "), !name.contains("|"),
              !notFood.contains(lower), !proseStarts.contains(where: { lower.hasPrefix($0) }) else { return nil }
        return (name, share)
    }

    private static func percent(_ text: String?) -> Double? {
        guard let text = text, let value = Double(text.replacingOccurrences(of: ",", with: ".")), value > 0, value <= 100 else { return nil }
        return value
    }

    private static func captures(_ pattern: String, in text: String) -> [String?]? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
              let match = regex.firstMatch(in: text, options: [], range: NSRange(text.startIndex..., in: text)) else { return nil }
        return (0 ..< match.numberOfRanges).map { index in
            let range = match.range(at: index)
            guard range.location != NSNotFound, let swiftRange = Range(range, in: text) else { return nil }
            return String(text[swiftRange])
        }
    }
}

/// What a vision model on the phone answered, read as the JSON the cloud models give or, failing that, as a plain list.
enum FoodPhotoLocalAnswerReader {
    static func read(_ text: String) -> FoodPhotoGuessList? {
        let answer = withoutThinking(text)
        return FoodPhotoCloudCodec.parseGuesses(from: answer) ?? FoodPhotoPlainListCodec.parse(answer)
    }

    /// A model that thinks first (Qwen3.5 does when it is not told not to) writes its reasoning between `<think>` and
    /// `</think>`. That text is not the answer: closed blocks are cut out, a block that never closed (the model ran out of
    /// tokens while thinking) leaves nothing, and a closing tag alone (the template wrote the opening one) drops what
    /// came before it.
    static func withoutThinking(_ text: String) -> String {
        var result = text
        while let open = result.range(of: "<think>"), let close = result.range(of: "</think>", range: open.upperBound ..< result.endIndex) {
            result.removeSubrange(open.lowerBound ..< close.upperBound)
        }
        if let open = result.range(of: "<think>") {
            result = String(result[..<open.lowerBound])
        }
        if let close = result.range(of: "</think>", options: .backwards) {
            result = String(result[close.upperBound...])
        }
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

// MARK: - Settings

enum FoodPhotoSettings {
    static let enabledKey = "experimentalFoodPhotoEnabled"
    static let localKey = "experimentalFoodPhotoLocal"
    static let cloudKey = "experimentalFoodPhotoCloud"
    /// The Anthropic model (the key of the first version); the other services have `modelKey(for:)`.
    static let modelKey = "experimentalFoodPhotoModel"
    static let localEngineKey = "experimentalFoodPhotoLocalEngine"
    static let mlxModelKey = "experimentalFoodPhotoMLXModel"
    static let providerKey = "experimentalFoodPhotoProvider"
    static let customBaseKey = "experimentalFoodPhotoCustomBase"
    static let mlxCellularKey = "experimentalFoodPhotoMLXCellular"
    /// The model the Anthropic fallback asks unless the person types another one.
    static let defaultModel = "claude-opus-5-5"
    /// The vision model on the phone when none was chosen: the smallest one that still tells dishes apart.
    static let defaultMLXModel = "mlx-community/Qwen3.5-2B-MLX-4bit"
    /// The default of the builds before Qwen3.5. A phone that downloaded it without ever tapping another card
    /// saved no id, so it keeps being used while its files are there (see `experimentalFoodPhotoMLXModel`).
    static let previousDefaultMLXModel = "mlx-community/Qwen2-VL-2B-Instruct-4bit"

    static func modelKey(for provider: FoodPhotoProvider) -> String {
        provider == .anthropic ? modelKey : modelKey + "." + provider.rawValue
    }
}

/// Which model runs on the phone: Apple's (text only, reads the classifier labels) or an MLX vision model that
/// reads the photo itself and has to be downloaded once.
enum FoodPhotoLocalEngineChoice: String, CaseIterable, Equatable {
    case apple
    case mlx
}

extension UserDefaults {
    /// Settings > Experimental features > Food photo. Off by default.
    var experimentalFoodPhotoEnabled: Bool {
        get { bool(forKey: FoodPhotoSettings.enabledKey) }
        set { set(newValue, forKey: FoodPhotoSettings.enabledKey) }
    }

    /// Ask the on-device model first. On by default (it does nothing unless the feature is on).
    var experimentalFoodPhotoLocal: Bool {
        get { (object(forKey: FoodPhotoSettings.localKey) as? Bool) ?? true }
        set { set(newValue, forKey: FoodPhotoSettings.localKey) }
    }

    /// Allow the cloud model as a fallback, one confirmation per photo. Off by default.
    var experimentalFoodPhotoCloud: Bool {
        get { bool(forKey: FoodPhotoSettings.cloudKey) }
        set { set(newValue, forKey: FoodPhotoSettings.cloudKey) }
    }

    var experimentalFoodPhotoModel: String {
        get { foodPhotoModel(for: .anthropic) }
        set { setFoodPhotoModel(newValue, for: .anthropic) }
    }

    /// The model asked at a provider: what the person typed or chose, else the provider's default.
    func foodPhotoModel(for provider: FoodPhotoProvider) -> String {
        let stored = (string(forKey: FoodPhotoSettings.modelKey(for: provider)) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return stored.isEmpty ? provider.defaultModel : stored
    }

    func setFoodPhotoModel(_ value: String, for provider: FoodPhotoProvider) {
        set(value.trimmingCharacters(in: .whitespacesAndNewlines), forKey: FoodPhotoSettings.modelKey(for: provider))
    }

    /// The service the cloud fallback uses. Anthropic by default, as in the first version.
    var experimentalFoodPhotoProvider: FoodPhotoProvider {
        get { FoodPhotoProvider(rawValue: string(forKey: FoodPhotoSettings.providerKey) ?? "") ?? .anthropic }
        set { set(newValue.rawValue, forKey: FoodPhotoSettings.providerKey) }
    }

    /// The https address of the "other" service (for example `https://example.com/v1`).
    var experimentalFoodPhotoCustomBase: String {
        get { (string(forKey: FoodPhotoSettings.customBaseKey) ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }
        set { set(newValue.trimmingCharacters(in: .whitespacesAndNewlines), forKey: FoodPhotoSettings.customBaseKey) }
    }

    /// Download the vision model over mobile data too. Off by default: the files are over a gigabyte.
    var experimentalFoodPhotoMLXCellular: Bool {
        get { bool(forKey: FoodPhotoSettings.mlxCellularKey) }
        set { set(newValue, forKey: FoodPhotoSettings.mlxCellularKey) }
    }

    /// The model used when "on this phone" is switched on. Apple's by default: it needs no download.
    var experimentalFoodPhotoLocalEngine: FoodPhotoLocalEngineChoice {
        get { FoodPhotoLocalEngineChoice(rawValue: string(forKey: FoodPhotoSettings.localEngineKey) ?? "") ?? .apple }
        set { set(newValue.rawValue, forKey: FoodPhotoSettings.localEngineKey) }
    }

    /// The Hugging Face id of the MLX vision model (`owner/name`).
    var experimentalFoodPhotoMLXModel: String {
        get {
            let stored = (string(forKey: FoodPhotoSettings.mlxModelKey) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if !stored.isEmpty { return stored }
            // Nothing chosen: the new default, unless the previous default is the one that was downloaded.
            let previous = FoodPhotoSettings.previousDefaultMLXModel
            if FoodPhotoMLXSupport.hasDownloadedFiles(modelId: previous),
               !FoodPhotoMLXSupport.hasDownloadedFiles(modelId: FoodPhotoSettings.defaultMLXModel) {
                return previous
            }
            return FoodPhotoSettings.defaultMLXModel
        }
        set { set(newValue.trimmingCharacters(in: .whitespacesAndNewlines), forKey: FoodPhotoSettings.mlxModelKey) }
    }
}

// MARK: - The note shown above the meal

enum FoodPhotoNotice {
    /// Shown beside the amounts for as long as they come from a photo.
    static var check: String {
        ExperimentalTexts.text("foodPhoto.notice.check", "This is an estimate and can be well off. Check every amount before you use it.")
    }

    /// What the amounts rest on, and what could not be used. `check` is not in it: it has its own place.
    static func details(engine: FoodPhotoEngineKind, measurement: FoodVolumeMeasurement?, volumeFailure: FoodVolumeFailure?, hadDepth: Bool,
                        meal: FoodPhotoMeal, problems: [String]) -> String {
        var paragraphs: [String] = []
        switch engine {
        case .local:
            paragraphs.append(ExperimentalTexts.text("foodPhoto.notice.local", "Estimated from a photo by the model on this phone."))
        case .cloud:
            paragraphs.append(ExperimentalTexts.text("foodPhoto.notice.cloud", "Estimated from a photo by the cloud model."))
        }
        if let measurement = measurement {
            paragraphs.append(String(format: ExperimentalTexts.text("foodPhoto.notice.volume", "Food volume about %@ mL (%@ to %@ mL) from the depth sensor."),
                                     String(format: "%.0f", measurement.volumeMl), String(format: "%.0f", measurement.lowMl), String(format: "%.0f", measurement.highMl)))
            if meal.lines.contains(where: { !$0.densityKnown }) {
                paragraphs.append(ExperimentalTexts.text("foodPhoto.notice.density", "Foods without a household measure in the library use the density of water."))
            }
        } else if !hadDepth {
            paragraphs.append(ExperimentalTexts.text("foodPhoto.notice.noDepth", "This photo has no depth data, so the amounts are the model's guess or a typical portion."))
        } else if let failure = volumeFailure {
            switch failure {
            case .noTable:
                paragraphs.append(ExperimentalTexts.text("foodPhoto.notice.noTable", "The volume could not be measured: no flat surface was found around the plate."))
            case .tooFewMeasurements:
                paragraphs.append(ExperimentalTexts.text("foodPhoto.notice.fewPoints", "The volume could not be measured: the sensor missed too much of the plate."))
            case .noFood:
                paragraphs.append(ExperimentalTexts.text("foodPhoto.notice.noFood", "The depth sensor saw nothing standing on the plate."))
            }
        }
        if meal.usedTypicalPortions {
            paragraphs.append(ExperimentalTexts.text("foodPhoto.notice.typical", "Some amounts are a typical portion, not measured."))
        }
        if !meal.unresolved.isEmpty {
            paragraphs.append(String(format: ExperimentalTexts.text("foodPhoto.notice.unresolved", "Not used, no nutrition values: %@."), meal.unresolved.joined(separator: ", ")))
        }
        for problem in problems { paragraphs.append(problem) }
        return paragraphs.joined(separator: "\n")
    }
}
