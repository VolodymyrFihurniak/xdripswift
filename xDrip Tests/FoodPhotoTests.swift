//
//  FoodPhotoTests.swift
//  xdripTests
//
//  The expected numbers come from `tools/food_photo_reference.py`, a Python port of the depth maths and of
//  the matching and grams arithmetic, run on the same synthetic scenes (a pinhole camera above a table, a
//  plate and a cylinder of food, Float32 depth with +-2 mm noise from a 32-bit LCG). The analytic cylinder
//  volumes in the comments show how close the estimate gets to the truth. Nothing here talks to a model.
//

import XCTest
import UIKit
@testable import xdrip

final class FoodPhotoTests: XCTestCase {
    // MARK: Synthetic scene (mirror of `scene` in the Python reference)

    private struct Lcg {
        var state: UInt32

        mutating func next() -> Double {
            state = state &* 1664525 &+ 1013904223
            return Double(state >> 8) / 16777216.0 * 2.0 - 1.0
        }
    }

    private func scene(width: Int = 160, height: Int = 120, focal: Double = 140.0, cameraHeight: Double = 0.40,
                       plate: (radius: Double, top: Double) = (0.10, 0.015), food: (radius: Double, top: Double) = (0.065, 0.045),
                       tilt: (x: Double, y: Double) = (0.0, 0.0), noise: Double = 0.002, seed: UInt32 = 12345,
                       withObjects: Bool = true) -> FoodDepthMap {
        let centreX = Double(width - 1) / 2
        let centreY = Double(height - 1) / 2
        var lcg = Lcg(state: seed)
        var depth = [Float](repeating: 0, count: width * height)
        for v in 0 ..< height {
            for u in 0 ..< width {
                let jitter = lcg.next() * noise
                var z = cameraHeight
                var hit = false
                if withObjects {
                    let surfaces: [(z: Double, radius: Double)] = [(cameraHeight - food.top, food.radius), (cameraHeight - plate.top, plate.radius)]
                    for surface in surfaces {
                        let x = (Double(u) - centreX) * surface.z / focal
                        let y = (Double(v) - centreY) * surface.z / focal
                        if (x * x + y * y).squareRoot() <= surface.radius {
                            z = surface.z
                            hit = true
                            break
                        }
                    }
                }
                if !hit {
                    let a = (Double(u) - centreX) / focal
                    let b = (Double(v) - centreY) / focal
                    z = cameraHeight / (1 - tilt.x * a - tilt.y * b)
                }
                depth[v * width + u] = Float(z + jitter)
            }
        }
        return FoodDepthMap(width: width, height: height, depth: depth, focalX: focal, focalY: focal, centerX: centreX, centerY: centreY)
    }

    // MARK: Volume

    func testVolumeOfFoodOnAPlate() throws {
        let measurement = try FoodVolumeEstimator.measure(scene()).get()
        // Analytic cylinder: pi * 0.065^2 * 0.030 m = 398.197 mL.
        XCTAssertEqual(measurement.volumeMl, 400.09528165432204, accuracy: 1e-6)
        XCTAssertEqual(measurement.footprintCm2, 133.2109816940816, accuracy: 1e-6)
        XCTAssertEqual(measurement.meanHeightMm, 30.03470709142727, accuracy: 1e-6)
        XCTAssertEqual(measurement.maxHeightMm, 32.03095393418895, accuracy: 1e-6)
        XCTAssertEqual(measurement.plateLevelMm, 15.000000000000002, accuracy: 1e-6)
        XCTAssertEqual(measurement.coverage, 1.0, accuracy: 1e-12)
        XCTAssertEqual(measurement.tableInlierRatio, 1.0, accuracy: 1e-12)
        XCTAssertEqual(measurement.volumeMl, 398.1968688425063, accuracy: 398.1968688425063 * 0.02)
        XCTAssertEqual(measurement.lowMl, measurement.volumeMl * 0.7, accuracy: 1e-9)
        XCTAssertEqual(measurement.highMl, measurement.volumeMl * 1.3, accuracy: 1e-9)
    }

    func testVolumeOfFoodStandingDirectlyOnTheTable() throws {
        let map = scene(plate: (0.10, 0.0), food: (0.065, 0.040), seed: 4242)
        let measurement = try FoodVolumeEstimator.measure(map).get()
        // Analytic cylinder: pi * 0.065^2 * 0.040 m = 530.929 mL (the 5 mm food threshold and the noise cost 3 %).
        XCTAssertEqual(measurement.volumeMl, 515.8020146942674, accuracy: 1e-6)
        XCTAssertEqual(measurement.footprintCm2, 132.24247373006688, accuracy: 1e-6)
        XCTAssertEqual(measurement.meanHeightMm, 39.004262408696434, accuracy: 1e-6)
        XCTAssertEqual(measurement.maxHeightMm, 41.01411424451539, accuracy: 1e-6)
        XCTAssertEqual(measurement.plateLevelMm, 1.0, accuracy: 1e-6)
    }

    func testAnEmptyTiltedTableHasNoFood() {
        let map = scene(tilt: (0.25, 0.10), seed: 777, withObjects: false)
        XCTAssertEqual(FoodVolumeEstimator.measure(map), .failure(.noFood))
    }

    func testNoDepthAtAllHasNoTable() {
        let map = FoodDepthMap(width: 160, height: 120, depth: [Float](repeating: 0, count: 160 * 120), focalX: 140, focalY: 140, centerX: 79.5, centerY: 59.5)
        XCTAssertEqual(FoodVolumeEstimator.measure(map), .failure(.noTable))
    }

    func testAPlateHalfUnmeasuredIsRefused() {
        // Python: coverage 0.5 with the left half of the plate circle zeroed.
        let source = scene(seed: 99)
        var depth = source.depth
        let centreX = Double(source.width - 1) / 2
        let centreY = Double(source.height - 1) / 2
        let radius = FoodVolumeEstimator.regionRadiusFraction * Double(min(source.width, source.height))
        for v in 0 ..< source.height {
            for u in 0 ..< 80 {
                let dx = Double(u) - centreX
                let dy = Double(v) - centreY
                if dx * dx + dy * dy <= radius * radius { depth[v * source.width + u] = 0 }
            }
        }
        let map = FoodDepthMap(width: source.width, height: source.height, depth: depth, focalX: source.focalX, focalY: source.focalY,
                               centerX: source.centerX, centerY: source.centerY)
        XCTAssertEqual(FoodVolumeEstimator.measure(map), .failure(.tooFewMeasurements))
    }

    func testAMismatchedMapIsRefused() {
        let map = FoodDepthMap(width: 10, height: 10, depth: [1, 2, 3], focalX: 100, focalY: 100, centerX: 5, centerY: 5)
        XCTAssertEqual(FoodVolumeEstimator.measure(map), .failure(.tooFewMeasurements))
    }

    // MARK: Sanitising a model's answer

    func testSharesAreScaledToOne() {
        let list = FoodPhotoGuessList(items: [FoodPhotoGuess(name: "rice", share: 3), FoodPhotoGuess(name: "chicken", share: 1)], note: nil)
        let clean = list.sanitised()
        XCTAssertEqual(clean.items.map(\.share), [0.75, 0.25])
    }

    func testBadItemsAreDropped() {
        let list = FoodPhotoGuessList(items: [
            FoodPhotoGuess(name: "  ", share: 0.5),
            FoodPhotoGuess(name: "nan share", share: Double.nan),
            FoodPhotoGuess(name: "zero share", share: 0),
            FoodPhotoGuess(name: "bread", share: 1)
        ], note: "  ok  ")
        let clean = list.sanitised()
        XCTAssertEqual(clean.items.map(\.name), ["bread"])
        XCTAssertEqual(clean.items.first?.share, 1.0)
        XCTAssertEqual(clean.note, "ok")
    }

    func testNumbersAreClamped() {
        let list = FoodPhotoGuessList(items: [
            FoodPhotoGuess(name: "a", share: 1, carbsPer100: -5, proteinPer100: 20, fatPer100: 5, grams: -3),
            FoodPhotoGuess(name: "b", share: 1, carbsPer100: 90, proteinPer100: 40, fatPer100: 30, grams: 5000),
            FoodPhotoGuess(name: "c", share: 0, carbsPer100: 10, proteinPer100: 1, fatPer100: 1, grams: 250)
        ], note: nil)
        let clean = list.sanitised()
        XCTAssertEqual(clean.items.count, 3)
        // A negative carbohydrate is dropped, the others stay.
        XCTAssertNil(clean.items[0].carbsPer100)
        XCTAssertEqual(clean.items[0].proteinPer100, 20)
        XCTAssertNil(clean.items[0].grams)
        // 90 + 40 + 30 g in 100 g is impossible: all three go.
        XCTAssertNil(clean.items[1].carbsPer100)
        XCTAssertNil(clean.items[1].proteinPer100)
        XCTAssertNil(clean.items[1].fatPer100)
        XCTAssertEqual(clean.items[1].grams, 2000)
        // No share but a weight: kept, with a share of 0.
        XCTAssertEqual(clean.items[2].share, 0)
        XCTAssertEqual(clean.items[2].grams, 250)
    }

    func testAtMostTwelveItems() {
        let items = (0 ..< 20).map { FoodPhotoGuess(name: "food \($0)", share: 1) }
        XCTAssertEqual(FoodPhotoGuessList(items: items, note: nil).sanitised().items.count, 12)
    }

    // MARK: Density and matching

    private var english: [FoodItem] { FoodLibrary.parseStaples(FoodLibrary.stapleTable, ukrainian: false) }

    func testDensityComesFromTheCup() throws {
        let rice = try XCTUnwrap(english.first { $0.key == "staple:rice_white_cooked" })
        let density = FoodPhotoMealBuilder.density(of: rice)
        XCTAssertTrue(density.known)
        // 158 g per cup of 236.5882365 mL.
        XCTAssertEqual(density.value, 0.6678269483613992, accuracy: 1e-12)
        let unknown = FoodItem(key: "x", name: "x", carbsPer100: 1, proteinPer100: 0, fatPer100: 0)
        XCTAssertFalse(FoodPhotoMealBuilder.density(of: unknown).known)
        XCTAssertEqual(FoodPhotoMealBuilder.density(of: unknown).value, 1.0)
    }

    func testNamesAreMatchedToTheLibrary() {
        let expected: [(String, String?)] = [
            ("rice", "staple:rice_white_cooked"),
            ("cooked white rice", "staple:rice_white_cooked"),
            ("white rice", "staple:rice_white_cooked"),
            ("brown rice", "staple:rice_brown_cooked"),
            ("rice, dry", "staple:rice_white_dry"),
            ("pasta", "staple:pasta_cooked"),
            ("corn", "staple:sweet_corn"),
            ("potatoes", "staple:potato_boiled"),
            ("mashed potatoes", "staple:mashed_potatoes"),
            ("chicken breast", "staple:chicken_breast"),
            ("broccoli", "staple:broccoli"),
            ("eggs", "staple:egg"),
            ("strawberries", "staple:strawberries"),
            ("oatmeal", "staple:oatmeal_cooked"),
            ("lentils", "staple:lentils_cooked"),
            ("xylophone", nil)
        ]
        let foods = english
        for (name, key) in expected {
            XCTAssertEqual(FoodPhotoMealBuilder.match(name, in: foods)?.key, key, name)
        }
    }

    func testAPersonsOwnFoodWinsAnExactName() {
        let own = FoodItem(key: "custom:rice", name: "Rice", carbsPer100: 30, proteinPer100: 3, fatPer100: 0, source: .custom)
        let library = [own] + english
        XCTAssertEqual(FoodPhotoMealBuilder.match("rice", in: library)?.key, "custom:rice")
    }

    // MARK: Grams

    func testGramsFromVolumeSharesAndDensity() {
        let list = FoodPhotoGuessList(items: [
            FoodPhotoGuess(name: "rice", share: 0.6),
            FoodPhotoGuess(name: "Mystery stew", share: 0.4, carbsPer100: 10, proteinPer100: 2, fatPer100: 3)
        ], note: nil)
        let meal = FoodPhotoMealBuilder.build(list, volumeMl: 300, library: english)
        XCTAssertEqual(meal.lines.count, 2)
        // 300 mL x 0.6 x (158 g / 236.5882365 mL) and 300 mL x 0.4 x the default density 1.0.
        XCTAssertEqual(meal.lines[0].grams, 120.20885070505186, accuracy: 1e-9)
        XCTAssertTrue(meal.lines[0].inLibrary)
        XCTAssertTrue(meal.lines[0].densityKnown)
        XCTAssertEqual(meal.lines[1].grams, 120.0, accuracy: 1e-9)
        XCTAssertEqual(meal.lines[1].food.key, "photo:mystery stew")
        XCTAssertFalse(meal.lines[1].inLibrary)
        XCTAssertFalse(meal.lines[1].densityKnown)
        XCTAssertFalse(meal.usedTypicalPortions)
        XCTAssertEqual(meal.ingredients.map(\.grams), [120, 120])
        // Rice 27.8 g and the stew 10 g of carbohydrate per 100 g, 120 g each.
        XCTAssertEqual(MealTotals(meal.ingredients).carbs, 45.36, accuracy: 1e-9)
    }

    func testWithoutAVolumeTheModelsWeightOrATypicalPortionIsUsed() {
        let list = FoodPhotoGuessList(items: [
            FoodPhotoGuess(name: "rice", share: 0.6),
            FoodPhotoGuess(name: "Mystery stew", share: 0.4, carbsPer100: 10, proteinPer100: nil, fatPer100: nil, grams: 200)
        ], note: nil)
        let meal = FoodPhotoMealBuilder.build(list, volumeMl: nil, library: english)
        // The rice's first household portion is one cup of 158 g.
        XCTAssertEqual(meal.lines[0].grams, 158)
        XCTAssertEqual(meal.lines[1].grams, 200)
        XCTAssertTrue(meal.usedTypicalPortions)
        XCTAssertEqual(meal.lines[1].food.proteinPer100, 0)
    }

    func testAFoodWithoutNumbersIsReportedNotInvented() {
        let list = FoodPhotoGuessList(items: [FoodPhotoGuess(name: "xylophone", share: 1)], note: nil)
        let meal = FoodPhotoMealBuilder.build(list, volumeMl: 300, library: english)
        XCTAssertTrue(meal.lines.isEmpty)
        XCTAssertEqual(meal.unresolved, ["xylophone"])
    }

    func testTheStaplesAreShownInTheDeviceLanguage() throws {
        let rice = try XCTUnwrap(english.first { $0.key == "staple:rice_white_cooked" })
        let shown = FoodItem(key: rice.key, name: "Рис білий варений", carbsPer100: rice.carbsPer100, proteinPer100: rice.proteinPer100,
                             fatPer100: rice.fatPer100, portions: rice.portions, source: .staple)
        let list = FoodPhotoGuessList(items: [FoodPhotoGuess(name: "rice", share: 1)], note: nil)
        let meal = FoodPhotoMealBuilder.build(list, volumeMl: 100, library: english, display: [rice.key: shown])
        XCTAssertEqual(meal.lines.first?.food.name, "Рис білий варений")
    }

    // MARK: Cloud request and answer

    private let sampleInput = FoodPhotoEngineInput(jpeg: Data([1, 2, 3]), labels: [], volumeMl: 400, hint: "pasta", languageCode: "uk")

    func testRequestBody() throws {
        let body = try XCTUnwrap(FoodPhotoCloudCodec.requestBody(model: "claude-opus-5-5", jpeg: Data([1, 2, 3]), input: sampleInput, withFallback: true))
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
        XCTAssertEqual(json["model"] as? String, "claude-opus-5-5")
        XCTAssertEqual(json["max_tokens"] as? Int, FoodPhotoCloudCodec.maximumTokens)
        XCTAssertEqual(json["fallbacks"] as? String, "default")
        XCTAssertFalse((json["system"] as? String ?? "").isEmpty)
        let config = try XCTUnwrap(json["output_config"] as? [String: Any])
        let format = try XCTUnwrap(config["format"] as? [String: Any])
        XCTAssertEqual(format["type"] as? String, "json_schema")
        let messages = try XCTUnwrap(json["messages"] as? [[String: Any]])
        XCTAssertEqual(messages.count, 1)
        XCTAssertEqual(messages[0]["role"] as? String, "user")
        let content = try XCTUnwrap(messages[0]["content"] as? [[String: Any]])
        XCTAssertEqual(content.count, 2)
        XCTAssertEqual(content[0]["type"] as? String, "image")
        let source = try XCTUnwrap(content[0]["source"] as? [String: Any])
        XCTAssertEqual(source["type"] as? String, "base64")
        XCTAssertEqual(source["media_type"] as? String, "image/jpeg")
        XCTAssertEqual(source["data"] as? String, "AQID")
        let text = try XCTUnwrap(content[1]["text"] as? String)
        XCTAssertTrue(text.contains("about 400 mL"))
        XCTAssertTrue(text.contains("pasta"))
        XCTAssertTrue(text.contains("Ukrainian"))
    }

    func testRequestBodyWithoutFallback() throws {
        let body = try XCTUnwrap(FoodPhotoCloudCodec.requestBody(model: "claude-haiku-5-5", jpeg: Data([1]), input: sampleInput, withFallback: false))
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
        XCTAssertNil(json["fallbacks"])
        XCTAssertEqual(json["model"] as? String, "claude-haiku-5-5")
    }

    func testRequestHeaders() throws {
        let request = try XCTUnwrap(FoodPhotoCloudCodec.request(apiKey: "sk-test", model: "claude-opus-5-5", jpeg: Data([1]), input: sampleInput, withFallback: true))
        XCTAssertEqual(request.url?.absoluteString, "https://api.anthropic.com/v1/messages")
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.value(forHTTPHeaderField: "x-api-key"), "sk-test")
        XCTAssertEqual(request.value(forHTTPHeaderField: "anthropic-version"), FoodPhotoCloudCodec.apiVersion)
        XCTAssertEqual(request.value(forHTTPHeaderField: "anthropic-beta"), FoodPhotoCloudCodec.fallbackBeta)
        // The key is a header only: it is not in the body.
        XCTAssertFalse(String(data: request.httpBody ?? Data(), encoding: .utf8)?.contains("sk-test") ?? true)
        let plain = try XCTUnwrap(FoodPhotoCloudCodec.request(apiKey: "sk-test", model: "m", jpeg: Data([1]), input: sampleInput, withFallback: false))
        XCTAssertNil(plain.value(forHTTPHeaderField: "anthropic-beta"))
    }

    func testAFallbackRejectionIsRecognised() {
        let complaint = Data(#"{"type":"error","error":{"type":"invalid_request_error","message":"fallbacks: Extra inputs are not permitted"}}"#.utf8)
        XCTAssertTrue(FoodPhotoCloudCodec.rejectsFallback(status: 400, data: complaint))
        XCTAssertFalse(FoodPhotoCloudCodec.rejectsFallback(status: 500, data: complaint))
        let other = Data(#"{"type":"error","error":{"type":"invalid_request_error","message":"model: not found"}}"#.utf8)
        XCTAssertFalse(FoodPhotoCloudCodec.rejectsFallback(status: 400, data: other))
    }

    func testAnAnswerIsRead() throws {
        let answer = #"{"id":"msg_1","type":"message","role":"assistant","model":"claude-opus-5-5","content":[{"type":"text","text":"{\"items\":[{\"name\":\"rice, white, cooked\",\"share\":0.6,\"carbs_per_100g\":28,\"protein_per_100g\":2.7,\"fat_per_100g\":0.3,\"grams\":0},{\"name\":\"chicken\",\"share\":0.4,\"carbs_per_100g\":0,\"protein_per_100g\":27,\"fat_per_100g\":7,\"grams\":0}],\"note\":\"Chicken with rice.\"}"}],"stop_reason":"end_turn"}"#
        let list = try FoodPhotoCloudCodec.parseResponse(Data(answer.utf8), status: 200)
        XCTAssertEqual(list.items.count, 2)
        XCTAssertEqual(list.items[0].name, "rice, white, cooked")
        XCTAssertEqual(list.items[0].share, 0.6)
        XCTAssertEqual(list.items[0].carbsPer100, 28)
        XCTAssertEqual(list.items[1].carbsPer100, 0)
        XCTAssertEqual(list.items[1].proteinPer100, 27)
        XCTAssertEqual(list.note, "Chicken with rice.")
    }

    func testAnAnswerInACodeFenceIsRead() throws {
        let text = "Here you go:\n```json\n{\"items\": [{\"name\": \"egg\", \"share\": 1}], \"note\": \"\"}\n```"
        let list = try XCTUnwrap(FoodPhotoCloudCodec.parseGuesses(from: text))
        XCTAssertEqual(list.items.map(\.name), ["egg"])
        XCTAssertNil(list.items[0].carbsPer100)
        XCTAssertNil(FoodPhotoCloudCodec.parseGuesses(from: "no json here"))
    }

    func testErrorsAreNamed() {
        func parse(_ text: String, status: Int = 200) throws -> FoodPhotoGuessList {
            try FoodPhotoCloudCodec.parseResponse(Data(text.utf8), status: status)
        }
        XCTAssertThrowsError(try parse(#"{"content":[],"stop_reason":"refusal"}"#)) { XCTAssertEqual($0 as? FoodPhotoEngineError, .refused) }
        XCTAssertThrowsError(try parse(#"{"content":[],"stop_reason":"max_tokens"}"#)) { XCTAssertEqual($0 as? FoodPhotoEngineError, .truncated) }
        XCTAssertThrowsError(try parse(#"{"type":"error","error":{"type":"authentication_error","message":"invalid x-api-key"}}"#, status: 401)) {
            XCTAssertEqual($0 as? FoodPhotoEngineError, .http(status: 401, message: "invalid x-api-key"))
        }
        XCTAssertThrowsError(try parse("not json")) { XCTAssertEqual($0 as? FoodPhotoEngineError, .invalidResponse) }
        XCTAssertThrowsError(try parse(#"{"content":[{"type":"text","text":"sorry"}],"stop_reason":"end_turn"}"#)) {
            XCTAssertEqual($0 as? FoodPhotoEngineError, .invalidResponse)
        }
    }

    func testZeroGramsMeansNotGiven() {
        let list = FoodPhotoGuessList(items: [FoodPhotoGuess(name: "rice", share: 0.5, carbsPer100: 28, proteinPer100: 2.7, fatPer100: 0.3, grams: 0)], note: nil)
        let clean = list.sanitised()
        XCTAssertEqual(clean.items.count, 1)
        XCTAssertNil(clean.items[0].grams)
    }

    // MARK: Prompts

    func testPrompts() {
        XCTAssertTrue(FoodPhotoPrompt.volumeSentence(400).contains("about 400 mL"))
        XCTAssertTrue(FoodPhotoPrompt.volumeSentence(nil).contains("not measured"))
        XCTAssertEqual(FoodPhotoPrompt.cleanedHint("  pasta\nwith  chicken "), "pasta with  chicken")
        XCTAssertEqual(FoodPhotoPrompt.cleanedHint(String(repeating: "a", count: 300)).count, 120)
        let input = FoodPhotoEngineInput(jpeg: nil, labels: [FoodPhotoLabel(identifier: "fried_rice", confidence: 0.62), FoodPhotoLabel(identifier: "plate", confidence: 0.3)],
                                         volumeMl: nil, hint: "", languageCode: "en")
        let prompt = FoodPhotoPrompt.localPrompt(input)
        XCTAssertTrue(prompt.contains("fried rice 0.62"))
        XCTAssertTrue(prompt.contains("plate 0.30"))
        XCTAssertTrue(prompt.contains("not measured"))
        // The on-device answer has a grams field too, so a photo without depth gets weights and not only typical portions.
        XCTAssertTrue(FoodPhotoPrompt.localInstructions.contains("grams, its weight on the plate"))
        XCTAssertEqual(FoodPhotoPrompt.languageName(code: "uk-UA"), "Ukrainian")
        XCTAssertEqual(FoodPhotoPrompt.languageName(code: "de"), "English")
    }

    // MARK: Which engines, in which order

    func testEngineOrder() {
        func order(_ local: Bool, _ available: Bool, _ cloud: Bool, _ key: Bool, _ photo: Bool) -> [FoodPhotoEngineKind] {
            FoodPhotoPipeline.order(localEnabled: local, localAvailable: available, cloudEnabled: cloud, hasKey: key, hasPhoto: photo)
        }
        XCTAssertEqual(order(true, true, true, true, true), [.local, .cloud])
        XCTAssertEqual(order(true, false, true, true, true), [.cloud])
        XCTAssertEqual(order(false, true, true, true, true), [.cloud])
        XCTAssertEqual(order(true, true, false, true, true), [.local])
        XCTAssertEqual(order(true, true, true, false, true), [.local])
        XCTAssertEqual(order(true, true, true, true, false), [.local])
        XCTAssertEqual(order(false, true, false, true, true), [])
    }

    private struct FakeEngine: FoodPhotoEngine {
        let kind: FoodPhotoEngineKind
        let result: Result<FoodPhotoGuessList, FoodPhotoEngineError>

        func identify(_ input: FoodPhotoEngineInput) async throws -> FoodPhotoGuessList { try result.get() }
    }

    private let oneEgg = FoodPhotoGuessList(items: [FoodPhotoGuess(name: "egg", share: 1)], note: nil)

    func testTheLocalAnswerIsUsedAndTheCloudIsNotAsked() async {
        var asked = false
        let outcome = await FoodPhotoPipeline.run(engines: [FakeEngine(kind: .local, result: .success(oneEgg)), FakeEngine(kind: .cloud, result: .success(oneEgg))],
                                                  input: sampleInput) { asked = true; return true }
        XCTAssertFalse(asked)
        let analysis = try? outcome.get()
        XCTAssertEqual(analysis?.engine, .local)
        XCTAssertEqual(analysis?.problems.count, 0)
    }

    func testTheCloudIsTheFallbackAfterAskingThePerson() async {
        var asked = 0
        let outcome = await FoodPhotoPipeline.run(engines: [FakeEngine(kind: .local, result: .failure(.noAnswer)), FakeEngine(kind: .cloud, result: .success(oneEgg))],
                                                  input: sampleInput) { asked += 1; return true }
        XCTAssertEqual(asked, 1)
        let analysis = try? outcome.get()
        XCTAssertEqual(analysis?.engine, .cloud)
        XCTAssertEqual(analysis?.problems.count, 1)
    }

    func testDecliningTheCloudEndsInAFailure() async {
        let outcome = await FoodPhotoPipeline.run(engines: [FakeEngine(kind: .local, result: .failure(.noAnswer)), FakeEngine(kind: .cloud, result: .success(oneEgg))],
                                                  input: sampleInput) { false }
        switch outcome {
        case .success: XCTFail("the cloud was declined")
        case let .failure(failure): XCTAssertEqual(failure.problems.count, 2)
        }
    }

    func testAnEmptyLocalAnswerFallsThrough() async {
        let empty = FoodPhotoGuessList(items: [], note: nil)
        let outcome = await FoodPhotoPipeline.run(engines: [FakeEngine(kind: .local, result: .success(empty)), FakeEngine(kind: .cloud, result: .success(oneEgg))],
                                                  input: sampleInput) { true }
        XCTAssertEqual((try? outcome.get())?.engine, .cloud)
    }

    func testAnAnswerThatMakesNoMealFallsThroughToTheCloud() async {
        let useless = FoodPhotoGuessList(items: [FoodPhotoGuess(name: "xylophone", share: 1)], note: nil)
        let rice = FoodPhotoGuessList(items: [FoodPhotoGuess(name: "rice", share: 1)], note: nil)
        let library = english
        let outcome = await FoodPhotoPipeline.run(engines: [FakeEngine(kind: .local, result: .success(useless)), FakeEngine(kind: .cloud, result: .success(rice))],
                                                  input: sampleInput, confirmCloud: { true },
                                                  isUsable: { !FoodPhotoMealBuilder.build($0, volumeMl: nil, library: library).lines.isEmpty })
        XCTAssertEqual((try? outcome.get())?.engine, .cloud)
        XCTAssertEqual((try? outcome.get())?.problems.count, 1)
    }

    func testAnAnswerThatMakesNoMealIsAFailureWhenNothingElseCanAnswer() async {
        let useless = FoodPhotoGuessList(items: [FoodPhotoGuess(name: "xylophone", share: 1)], note: nil)
        let library = english
        let outcome = await FoodPhotoPipeline.run(engines: [FakeEngine(kind: .local, result: .success(useless))],
                                                  input: sampleInput, confirmCloud: { true },
                                                  isUsable: { !FoodPhotoMealBuilder.build($0, volumeMl: nil, library: library).lines.isEmpty })
        switch outcome {
        case .success: XCTFail("no meal can be made from the answer")
        case let .failure(failure): XCTAssertEqual(failure.problems.count, 1)
        }
    }

    func testNoEnginesIsAFailureWithoutProblems() async {
        let outcome = await FoodPhotoPipeline.run(engines: [], input: sampleInput) { true }
        switch outcome {
        case .success: XCTFail("nothing to ask")
        case let .failure(failure): XCTAssertEqual(failure.problems.count, 0)
        }
    }

    // MARK: Settings, key and image

    func testSettingsDefaults() {
        let suite = "FoodPhotoTests.settings"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        XCTAssertFalse(defaults.experimentalFoodPhotoEnabled)
        XCTAssertTrue(defaults.experimentalFoodPhotoLocal)
        XCTAssertFalse(defaults.experimentalFoodPhotoCloud)
        XCTAssertEqual(defaults.experimentalFoodPhotoModel, "claude-opus-5-5")
        defaults.experimentalFoodPhotoModel = "  claude-haiku-5-5 "
        XCTAssertEqual(defaults.experimentalFoodPhotoModel, "claude-haiku-5-5")
        defaults.experimentalFoodPhotoModel = "   "
        XCTAssertEqual(defaults.experimentalFoodPhotoModel, "claude-opus-5-5")
        defaults.removePersistentDomain(forName: suite)
    }

    func testMLXSettingsAndAvailability() {
        let suite = "FoodPhotoTests.mlx"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        XCTAssertEqual(defaults.experimentalFoodPhotoLocalEngine, .apple)
        defaults.experimentalFoodPhotoLocalEngine = .mlx
        XCTAssertEqual(defaults.experimentalFoodPhotoLocalEngine, .mlx)
        defaults.set("something else", forKey: FoodPhotoSettings.localEngineKey)
        XCTAssertEqual(defaults.experimentalFoodPhotoLocalEngine, .apple)

        XCTAssertEqual(defaults.experimentalFoodPhotoMLXModel, FoodPhotoSettings.smallMLXModel)
        defaults.experimentalFoodPhotoMLXModel = "  mlx-community/Qwen2.5-VL-3B-Instruct-4bit\n"
        XCTAssertEqual(defaults.experimentalFoodPhotoMLXModel, FoodPhotoSettings.largeMLXModel)
        defaults.experimentalFoodPhotoMLXModel = ""
        XCTAssertEqual(defaults.experimentalFoodPhotoMLXModel, FoodPhotoSettings.smallMLXModel)

        // Usable only after this model was downloaded; without the packages never.
        XCTAssertNil(defaults.experimentalFoodPhotoMLXReady)
        XCTAssertFalse(FoodPhotoMLXSupport.availability(defaults: defaults).available)
        defaults.experimentalFoodPhotoMLXReady = FoodPhotoSettings.largeMLXModel
        XCTAssertFalse(FoodPhotoMLXSupport.availability(defaults: defaults).available)
        defaults.experimentalFoodPhotoMLXReady = FoodPhotoSettings.smallMLXModel
        defer { FoodPhotoMLXSupport.filesCheckForTests = nil }
        // The marker alone is not proof: iOS may have emptied Library/Caches since the download.
        FoodPhotoMLXSupport.filesCheckForTests = { _ in false }
        XCTAssertFalse(FoodPhotoMLXSupport.availability(defaults: defaults).available)
        FoodPhotoMLXSupport.filesCheckForTests = { _ in true }
        XCTAssertEqual(FoodPhotoMLXSupport.availability(defaults: defaults).available, FoodPhotoMLXSupport.isLinked)
        XCTAssertEqual(FoodPhotoMLXSupport.makeEngine(modelId: FoodPhotoSettings.smallMLXModel) != nil, FoodPhotoMLXSupport.isLinked)

        // The engine list follows the choice: MLX chosen and ready gives the local engine, not ready gives none.
        defaults.experimentalFoodPhotoEnabled = true
        defaults.experimentalFoodPhotoLocalEngine = .mlx
        defaults.experimentalFoodPhotoCloud = false
        let engines = FoodPhotoEngines.make(defaults: defaults, hasPhoto: true, keys: FoodPhotoMemoryKeyStore())
        XCTAssertEqual(engines.map(\.kind), FoodPhotoMLXSupport.isLinked ? [.local] : [])
        defaults.experimentalFoodPhotoMLXReady = nil
        XCTAssertTrue(FoodPhotoEngines.make(defaults: defaults, hasPhoto: true, keys: FoodPhotoMemoryKeyStore()).isEmpty)
        defaults.removePersistentDomain(forName: suite)
    }

    func testMLXErrorsAndAnswers() {
        XCTAssertTrue(FoodPhotoEngineError.mlx("out of memory").localizedDescription.contains("out of memory"))
        XCTAssertFalse(FoodPhotoEngineError.mlxNotReady.localizedDescription.isEmpty)
        // A vision model often wraps its JSON in a code fence and a sentence; the object inside is still read.
        let answer = "Here is the meal:\n```json\n{\"items\": [{\"name\": \"rice, white, cooked\", \"share\": 0.6, \"carbs_per_100g\": 28, \"protein_per_100g\": 2.7, \"fat_per_100g\": 0.3, \"grams\": 0}], \"note\": \"Rice.\"}\n```"
        let list = FoodPhotoCloudCodec.parseGuesses(from: answer)
        XCTAssertEqual(list?.items.count, 1)
        XCTAssertEqual(list?.items.first?.name, "rice, white, cooked")
        XCTAssertNil(FoodPhotoCloudCodec.parseGuesses(from: "I cannot tell what this is."))
    }

    func testTheMemoryKeyStore() {
        let store = FoodPhotoMemoryKeyStore()
        XCTAssertNil(store.apiKey())
        XCTAssertFalse(store.save(apiKey: "   "))
        XCTAssertTrue(store.save(apiKey: "  sk-test\n"))
        XCTAssertEqual(store.apiKey(), "sk-test")
        store.deleteKey()
        XCTAssertNil(store.apiKey())
    }

    func testAPhotoIsScaledAndStripped() throws {
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: CGSize(width: 3000, height: 2000), format: format).image { context in
            UIColor.orange.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 3000, height: 2000))
        }
        let png = try XCTUnwrap(image.pngData())
        let jpeg = try XCTUnwrap(FoodPhotoImage.prepared(from: png))
        XCTAssertEqual(Array(jpeg.prefix(2)), [0xFF, 0xD8])
        let result = try XCTUnwrap(UIImage(data: jpeg))
        XCTAssertEqual(result.size.width, 1568, accuracy: 1)
        XCTAssertEqual(result.size.height, 1045, accuracy: 1)
        XCTAssertNil(FoodPhotoImage.prepared(from: Data([1, 2, 3])))
    }

    func testTheNoticeNamesTheVolumeAndTheCaution() {
        let measurement = FoodVolumeMeasurement(volumeMl: 400.09, footprintCm2: 133, meanHeightMm: 30, maxHeightMm: 32, plateLevelMm: 15, coverage: 1, tableInlierRatio: 1)
        let list = FoodPhotoGuessList(items: [FoodPhotoGuess(name: "Mystery stew", share: 1, carbsPer100: 10)], note: nil)
        let meal = FoodPhotoMealBuilder.build(list, volumeMl: 400.09, library: english)
        let text = FoodPhotoNotice.text(engine: .local, measurement: measurement, volumeFailure: nil, hadDepth: true, meal: meal, problems: ["first problem"])
        XCTAssertTrue(text.contains("400"))
        XCTAssertTrue(text.contains("280"))
        XCTAssertTrue(text.contains("520"))
        XCTAssertTrue(text.contains("first problem"))
        XCTAssertTrue(text.contains("estimate"))
    }
}
