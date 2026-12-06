//
//  FoodPhotoEngines.swift
//  xdrip
//
//  Food photo (fork extension): the engines that say what is on the plate.
//  - The on-device engine: Apple's on-device language model (FoundationModels, iOS 26, Apple Intelligence). In the
//    iOS 26 SDK that model takes text only, so it is not shown the photo: it reads the labels Vision's image
//    classifier finds in it, the measured volume and what the person typed. The classifier's labels are coarse;
//    when they do not name the food, the model returns less rather than more.
//  - The cloud engine: the Anthropic Messages API with the photo itself, only as a fallback and only after the
//    person has switched it on, saved a key and agreed to that photo. Raw HTTP (there is no Swift SDK).
//  Never compiled or tried against a real model.
//

import Foundation
import UIKit
import Vision
#if canImport(FoundationModels)
import FoundationModels
#endif

// MARK: - The API key

protocol FoodPhotoKeyStoring: AnyObject {
    func apiKey() -> String?
    @discardableResult func save(apiKey: String) -> Bool
    func deleteKey()
}

/// One generic-password Keychain item, readable while the phone is unlocked and never leaving this device.
final class FoodPhotoKeychainKeyStore: FoodPhotoKeyStoring {
    private let service: String
    private let account = "anthropic-api-key"

    init(service: String = ConstantsHomeView.applicationName + ".foodphoto") {
        self.service = service
    }

    func apiKey() -> String? {
        var query = baseQuery()
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data,
              let key = String(data: data, encoding: .utf8), !key.isEmpty else { return nil }
        return key
    }

    @discardableResult
    func save(apiKey: String) -> Bool {
        let trimmed = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let data = trimmed.data(using: .utf8) else { return false }
        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        ]
        let query = baseQuery()
        let status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            var item = query
            attributes.forEach { item[$0.key] = $0.value }
            return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
        }
        return status == errSecSuccess
    }

    func deleteKey() {
        SecItemDelete(baseQuery() as CFDictionary)
    }

    private func baseQuery() -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecAttrSynchronizable as String: kCFBooleanFalse as Any
        ]
    }
}

/// Keeps the key in memory only, for tests.
final class FoodPhotoMemoryKeyStore: FoodPhotoKeyStoring {
    private var key: String?

    func apiKey() -> String? { key }

    @discardableResult
    func save(apiKey: String) -> Bool {
        let trimmed = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        key = trimmed
        return true
    }

    func deleteKey() { key = nil }
}

enum FoodPhotoServices {
    static var keyStore: FoodPhotoKeyStoring = FoodPhotoKeychainKeyStore()
}

// MARK: - Cloud engine

final class FoodPhotoCloudEngine: FoodPhotoEngine {
    let kind = FoodPhotoEngineKind.cloud
    private let keys: FoodPhotoKeyStoring
    private let model: String
    private let session: URLSession

    init(keys: FoodPhotoKeyStoring = FoodPhotoServices.keyStore, model: String = UserDefaults.standard.experimentalFoodPhotoModel, session: URLSession = FoodPhotoCloudEngine.makeSession()) {
        self.keys = keys
        self.model = model
        self.session = session
    }

    /// No cookies, no cache and no stored credentials: the request carries the photo and the key, nothing else.
    static func makeSession() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 120
        return URLSession(configuration: configuration)
    }

    func identify(_ input: FoodPhotoEngineInput) async throws -> FoodPhotoGuessList {
        guard let jpeg = input.jpeg else { throw FoodPhotoEngineError.noPhoto }
        guard let key = keys.apiKey(), !key.isEmpty else { throw FoodPhotoEngineError.missingKey }
        // The server-side refusal fallback is asked for with the default model only; a 400 that complains about it
        // repeats the request without it.
        let useFallback = model == FoodPhotoSettings.defaultModel
        var (data, status) = try await send(key: key, jpeg: jpeg, input: input, withFallback: useFallback)
        if useFallback, FoodPhotoCloudCodec.rejectsFallback(status: status, data: data) {
            (data, status) = try await send(key: key, jpeg: jpeg, input: input, withFallback: false)
        }
        return try FoodPhotoCloudCodec.parseResponse(data, status: status)
    }

    private func send(key: String, jpeg: Data, input: FoodPhotoEngineInput, withFallback: Bool) async throws -> (Data, Int) {
        guard let request = FoodPhotoCloudCodec.request(apiKey: key, model: model, jpeg: jpeg, input: input, withFallback: withFallback) else {
            throw FoodPhotoEngineError.invalidResponse
        }
        do {
            let (data, response) = try await session.data(for: request)
            return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
        } catch {
            throw FoodPhotoEngineError.network(error.localizedDescription)
        }
    }
}

// MARK: - On-device engine

#if canImport(FoundationModels)
@available(iOS 26.0, *)
@Generable
struct FoodPhotoLocalItem {
    @Guide(description: "Generic English food-table name, for example rice, white, cooked")
    var name: String
    @Guide(description: "Fraction of the food volume, from 0 to 1")
    var share: Double
    @Guide(description: "Grams of carbohydrate in 100 g of the food as served")
    var carbsPer100: Double
    @Guide(description: "Grams of protein in 100 g of the food as served")
    var proteinPer100: Double
    @Guide(description: "Grams of fat in 100 g of the food as served")
    var fatPer100: Double
    @Guide(description: "Weight of this food on the plate in grams when the volume was not measured, otherwise 0")
    var grams: Double
}

@available(iOS 26.0, *)
@Generable
struct FoodPhotoLocalAnswer {
    @Guide(description: "The foods on the plate, at most eight")
    var items: [FoodPhotoLocalItem]
}

@available(iOS 26.0, *)
struct FoodPhotoLocalModelEngine: FoodPhotoEngine {
    var kind: FoodPhotoEngineKind { .local }

    func identify(_ input: FoodPhotoEngineInput) async throws -> FoodPhotoGuessList {
        // Without a label and without words from the person the model would have nothing to go on.
        let hasLabel = input.labels.contains { $0.confidence >= 0.05 }
        guard hasLabel || !FoodPhotoPrompt.cleanedHint(input.hint).isEmpty else { throw FoodPhotoEngineError.noAnswer }
        let session = LanguageModelSession(instructions: FoodPhotoPrompt.localInstructions)
        let response = try await session.respond(to: FoodPhotoPrompt.localPrompt(input), generating: FoodPhotoLocalAnswer.self)
        let items = response.content.items.map { item in
            FoodPhotoGuess(name: item.name, share: item.share, carbsPer100: item.carbsPer100, proteinPer100: item.proteinPer100,
                           fatPer100: item.fatPer100, grams: item.grams)
        }
        return FoodPhotoGuessList(items: items, note: nil)
    }
}
#endif

enum FoodPhotoLocalModel {
    /// Whether the chosen on-device model can be used on this phone right now, and if not, why.
    static func availability(defaults: UserDefaults = .standard) -> (available: Bool, reason: String?) {
        switch defaults.experimentalFoodPhotoLocalEngine {
        case .apple: return appleAvailability()
        case .mlx: return FoodPhotoMLXSupport.availability(defaults: defaults)
        }
    }

    static func makeEngine(defaults: UserDefaults = .standard) -> FoodPhotoEngine? {
        switch defaults.experimentalFoodPhotoLocalEngine {
        case .apple: return makeAppleEngine()
        case .mlx: return FoodPhotoMLXSupport.makeEngine(modelId: defaults.experimentalFoodPhotoMLXModel)
        }
    }

    /// Apple's Foundation Models: iOS 26 with Apple Intelligence.
    static func appleAvailability() -> (available: Bool, reason: String?) {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) {
            switch SystemLanguageModel.default.availability {
            case .available:
                return (true, nil)
            case let .unavailable(reason):
                return (false, String(describing: reason))
            @unknown default:
                return (false, nil)
            }
        }
        #endif
        return (false, ExperimentalTexts.text("foodPhoto.localNeedsIOS26", "Needs iOS 26 and Apple Intelligence"))
    }

    private static func makeAppleEngine() -> FoodPhotoEngine? {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) { return FoodPhotoLocalModelEngine() }
        #endif
        return nil
    }
}

// MARK: - Engines for the current settings

enum FoodPhotoEngines {
    static func make(defaults: UserDefaults = .standard, hasPhoto: Bool, keys: FoodPhotoKeyStoring = FoodPhotoServices.keyStore) -> [FoodPhotoEngine] {
        let order = FoodPhotoPipeline.order(localEnabled: defaults.experimentalFoodPhotoLocal, localAvailable: FoodPhotoLocalModel.availability(defaults: defaults).available,
                                            cloudEnabled: defaults.experimentalFoodPhotoCloud, hasKey: keys.apiKey() != nil, hasPhoto: hasPhoto)
        return order.compactMap { kind -> FoodPhotoEngine? in
            switch kind {
            case .local: return FoodPhotoLocalModel.makeEngine(defaults: defaults)
            case .cloud: return FoodPhotoCloudEngine(keys: keys, model: defaults.experimentalFoodPhotoModel)
            }
        }
    }
}

// MARK: - Image helpers

enum FoodPhotoVisionLabels {
    /// What Vision's image classifier sees, most likely first. Runs on the phone; the photo goes nowhere.
    static func classify(jpeg: Data, limit: Int = 12) -> [FoodPhotoLabel] {
        let request = VNClassifyImageRequest()
        let handler = VNImageRequestHandler(data: jpeg, options: [:])
        do {
            try handler.perform([request])
        } catch {
            return []
        }
        let observations: [VNClassificationObservation] = request.results ?? []
        return observations
            .filter { $0.confidence >= 0.05 }
            .sorted { $0.confidence > $1.confidence }
            .prefix(limit)
            .map { FoodPhotoLabel(identifier: $0.identifier, confidence: Double($0.confidence)) }
    }
}

enum FoodPhotoImage {
    /// The size Anthropic recommends for the long edge of an image.
    static let maximumEdge: CGFloat = 1568

    /// An upright JPEG of at most 1568 px on the long edge. The picture is drawn again, so no location, date or
    /// camera data of the original stays in it.
    static func prepared(from data: Data) -> Data? {
        guard let image = UIImage(data: data) else { return nil }
        let size = image.size
        let longest = max(size.width, size.height)
        guard longest > 0 else { return nil }
        let factor = min(1, maximumEdge / longest)
        let target = CGSize(width: (size.width * factor).rounded(), height: (size.height * factor).rounded())
        guard target.width > 0, target.height > 0 else { return nil }
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: target, format: format)
        let rendered = renderer.image { _ in
            image.draw(in: CGRect(origin: .zero, size: target))
        }
        return rendered.jpegData(compressionQuality: 0.8)
    }
}
