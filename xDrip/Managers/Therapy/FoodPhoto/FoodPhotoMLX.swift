//
//  FoodPhotoMLX.swift
//  xdrip
//
//  Food photo (fork extension): an MLX vision-language model that runs on the phone and is shown the photo itself,
//  as the second choice next to Apple's text-only model.
//  - Packages (project.pbxproj): mlx-swift-lm 3.32.x (products MLXVLM, MLXLMCommon), mlx-swift 0.32.3 and
//    swift-transformers (Tokenizers). mlx-swift 0.32.3 is the first release that builds with Xcode 27 and still starts
//    on iOS older than 26.4; do not go back to an earlier one. The minimum iOS of the app is 17 because of mlx-swift-lm.
//  - The weights come from Hugging Face once, when the person taps Download. `FoodPhotoModelDownloader` fetches each
//    file with a background URLSession, so the download goes on with the screen locked, after a lost connection and
//    after the app was closed. The files live in Application Support/FoodPhotoModels (not backed up), where iOS does
//    not empty them the way it empties Library/Caches. A photo is analysed from those files only: no request is made.
//  - A model is only loaded if the app can have the memory it needs (`FoodPhotoMemory`): a model that does not fit
//    would be ended by iOS without a word. The catalog lists models by the memory they need.
//  - The package's own `#hubDownloader()` / `#huggingFaceTokenizerLoader()` macros are not used (no swift-syntax, no
//    trust in a macro plugin): the tokenizer bridge is written out below.
//  Never compiled and never run on a phone.
//

import Foundation
import UIKit
import os

#if canImport(MLX) && canImport(MLXVLM) && canImport(MLXLMCommon) && canImport(Tokenizers)
import CoreImage
import MLX
import MLXLMCommon
import MLXVLM
import Tokenizers
#endif

// MARK: - The models the settings screen offers

/// How a model is asked: JSON like the cloud models (for models that can fill a form with numbers) or a plain list
/// of names and percentages (for the small ones).
enum FoodPhotoPromptStyle: Equatable {
    case json
    case list
}

struct FoodPhotoMLXModelInfo: Equatable, Identifiable {
    /// The Hugging Face id (`owner/name`).
    let id: String
    /// Product name, the same in every language.
    let name: String
    /// Size of the weights file on the Hub (read on 2026-12-06): what has to be downloaded and held in memory.
    let weightsBytes: Int64
    let promptStyle: FoodPhotoPromptStyle
    /// Stop tokens the model's own configuration may not list (mlx-swift-lm's registry names the same ones).
    let extraEOSTokens: [String]
    /// The model the screen steers the person to.
    let isRecommended: Bool

    var requiredMemoryBytes: Int64 { FoodPhotoMemory.requiredBytes(weights: weightsBytes) }
}

enum FoodPhotoMLXCatalog {
    /// Models that mlx-swift-lm's loader knows (checked in 3.31.4: `qwen3_5`, `qwen3_vl`, `lfm2_vl`, `mistral3`, `gemma3`,
    /// `idefics3`/`smolvlm`, `qwen2_vl`), smallest first, each one a conversion that carries the vision tower's weights.
    /// Quality is not measured: what is stable is that a small model fits in the memory of any phone this app runs on, and
    /// the large ones (about 2.5 to 3 GB of weights) need more free memory than most iPhones give an app, so they are
    /// refused there instead of being loaded. The Qwen3.5 models are told not to think (`enable_thinking` false).
    static let models: [FoodPhotoMLXModelInfo] = [
        FoodPhotoMLXModelInfo(id: "mlx-community/Qwen3.5-0.8B-MLX-4bit", name: "Qwen3.5 0.8B", weightsBytes: 625_229_487,
                              promptStyle: .list, extraEOSTokens: ["<|im_end|>"], isRecommended: false),
        FoodPhotoMLXModelInfo(id: "mlx-community/SmolVLM2-500M-Video-Instruct-mlx", name: "SmolVLM2 500M", weightsBytes: 1_015_023_993,
                              promptStyle: .list, extraEOSTokens: [], isRecommended: false),
        FoodPhotoMLXModelInfo(id: "mlx-community/Qwen2-VL-2B-Instruct-4bit", name: "Qwen2-VL 2B", weightsBytes: 1_245_868_907,
                              promptStyle: .list, extraEOSTokens: ["<|im_end|>"], isRecommended: false),
        FoodPhotoMLXModelInfo(id: "mlx-community/LFM2.5-VL-1.6B-4bit", name: "LFM2.5-VL 1.6B", weightsBytes: 1_491_575_838,
                              promptStyle: .list, extraEOSTokens: [], isRecommended: false),
        FoodPhotoMLXModelInfo(id: "mlx-community/Qwen3.5-2B-MLX-4bit", name: "Qwen3.5 2B", weightsBytes: 1_722_271_785,
                              promptStyle: .list, extraEOSTokens: ["<|im_end|>"], isRecommended: true),
        FoodPhotoMLXModelInfo(id: "mlx-community/Qwen3-VL-2B-Instruct-4bit", name: "Qwen3-VL 2B", weightsBytes: 1_782_040_921,
                              promptStyle: .list, extraEOSTokens: ["<|im_end|>"], isRecommended: false),
        FoodPhotoMLXModelInfo(id: "mlx-community/Qwen3.5-4B-3bit", name: "Qwen3.5 4B (3-bit)", weightsBytes: 2_508_701_687,
                              promptStyle: .json, extraEOSTokens: ["<|im_end|>"], isRecommended: false),
        FoodPhotoMLXModelInfo(id: "mlx-community/Ministral-3-3B-Instruct-2512-4bit", name: "Ministral 3 3B", weightsBytes: 2_745_210_934,
                              promptStyle: .json, extraEOSTokens: [], isRecommended: false),
        FoodPhotoMLXModelInfo(id: "mlx-community/gemma-3-4b-it-qat-4bit", name: "Gemma 3 4B", weightsBytes: 2_995_351_814,
                              promptStyle: .json, extraEOSTokens: ["<end_of_turn>"], isRecommended: false),
        FoodPhotoMLXModelInfo(id: "mlx-community/Qwen3.5-4B-MLX-4bit", name: "Qwen3.5 4B", weightsBytes: 3_034_300_695,
                              promptStyle: .json, extraEOSTokens: ["<|im_end|>"], isRecommended: false),
        FoodPhotoMLXModelInfo(id: "lmstudio-community/Qwen3-VL-4B-Instruct-MLX-4bit", name: "Qwen3-VL 4B", weightsBytes: 3_093_767_519,
                              promptStyle: .json, extraEOSTokens: ["<|im_end|>"], isRecommended: false)
    ]

    static func info(for id: String) -> FoodPhotoMLXModelInfo? {
        models.first { $0.id == id }
    }

    /// A model that is not in the catalog (typed by the person) is asked for a plain list: the safer question.
    static func promptStyle(for id: String) -> FoodPhotoPromptStyle {
        info(for: id)?.promptStyle ?? .list
    }

    static func extraEOSTokens(for id: String) -> [String] {
        info(for: id)?.extraEOSTokens ?? []
    }

    /// The name shown for an id: the catalog's, else the part after the slash.
    static func name(for id: String) -> String {
        info(for: id)?.name ?? String(id.split(separator: "/").last ?? Substring(id))
    }

    /// The size of the weights: what the download plan says once the model is on the phone, else the catalog's.
    static func weightsBytes(for id: String) -> Int64? {
        if let plan = FoodPhotoModelStore.loadPlan(modelId: id), plan.weightsBytes > 0 { return plan.weightsBytes }
        return info(for: id)?.weightsBytes
    }
}

// MARK: - Memory

/// A model that needs more memory than iOS lets the app have is not loaded: the app would be ended, with no message.
enum FoodPhotoMemory {
    static let megabyte: Int64 = 1_048_576
    /// Activations, the vision tower's work and the cache of the answer come on top of the weights.
    static let overheadFloorBytes: Int64 = 512 * megabyte
    /// MLX keeps freed buffers for reuse; a small cache leaves the memory to the model.
    static let mlxCacheLimitBytes: Int = 32 * 1_048_576

    /// The weights plus a third of them or half a gigabyte, whichever is more.
    static func requiredBytes(weights: Int64) -> Int64 {
        weights + max(overheadFloorBytes, weights / 3)
    }

    /// What the app may still allocate before iOS ends it. 0 when the system cannot say.
    static func availableBytes() -> Int64 {
        Int64(os_proc_available_memory())
    }

    struct Verdict: Equatable {
        var fits: Bool
        var requiredMB: Int
        var availableMB: Int
    }

    /// An answer of 0 or less means the system could not say (the simulator): the model is then not refused.
    static func verdict(weights: Int64, availableBytes: Int64) -> Verdict {
        let required = requiredBytes(weights: weights)
        return Verdict(fits: availableBytes <= 0 || availableBytes >= required,
                       requiredMB: Int((required + megabyte - 1) / megabyte), availableMB: Int(max(availableBytes, 0) / megabyte))
    }
}

// MARK: - Which files a model has, and where they are kept

struct FoodPhotoModelFile: Codable, Equatable {
    var path: String
    /// Bytes; 0 when the Hub did not say.
    var size: Int64
}

/// The files a model needs and the id they belong to. Saved next to them, so that a download can be continued and a
/// complete model recognised without asking the network.
struct FoodPhotoModelPlan: Codable, Equatable {
    var modelId: String
    var files: [FoodPhotoModelFile]

    var totalBytes: Int64 { files.reduce(0) { $0 + $1.size } }
    var weightsBytes: Int64 { files.filter { $0.path.hasSuffix(".safetensors") }.reduce(0) { $0 + $1.size } }
}

/// The Hub's listing of a repository, read as a plan.
enum FoodPhotoModelListing {
    /// The same files mlx-swift-lm asks for (`*.safetensors`, `*.json`, `*.jinja`), without the training log some
    /// repositories carry.
    static let skippedFiles: Set<String> = ["trainer_state.json"]
    private static let safeCharacters = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._-")

    /// A name made of letters, digits, dot, dash and underscore only, so that nothing typed can leave its folder or
    /// change an address.
    static func isSafeComponent(_ text: String) -> Bool {
        !text.isEmpty && text.count <= 120 && !text.hasPrefix(".") && text.unicodeScalars.allSatisfy { safeCharacters.contains($0) }
    }

    /// `owner/name`.
    static func isValid(modelId: String) -> Bool {
        let parts = modelId.split(separator: "/", omittingEmptySubsequences: false)
        return parts.count == 2 && parts.allSatisfy { isSafeComponent(String($0)) }
    }

    static func listingURL(modelId: String) -> URL? {
        guard isValid(modelId: modelId) else { return nil }
        return URL(string: "https://huggingface.co/api/models/" + modelId + "?blobs=true")
    }

    static func fileURL(modelId: String, path: String) -> URL? {
        guard isValid(modelId: modelId), isSafeComponent(path) else { return nil }
        return URL(string: "https://huggingface.co/" + modelId + "/resolve/main/" + path)
    }

    static func wantsFile(_ path: String) -> Bool {
        guard isSafeComponent(path), !skippedFiles.contains(path) else { return false }
        return path.hasSuffix(".safetensors") || path.hasSuffix(".json") || path.hasSuffix(".jinja")
    }

    /// nil when the listing cannot be read or the repository has no MLX model (no `config.json` or no weights).
    static func plan(modelId: String, from data: Data) -> FoodPhotoModelPlan? {
        guard let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let siblings = object["siblings"] as? [[String: Any]] else { return nil }
        var files: [FoodPhotoModelFile] = []
        for sibling in siblings {
            guard let path = sibling["rfilename"] as? String, wantsFile(path) else { continue }
            let size = (sibling["size"] as? NSNumber)?.int64Value ?? 0
            files.append(FoodPhotoModelFile(path: path, size: max(0, size)))
        }
        files.sort { $0.path < $1.path }
        guard files.contains(where: { $0.path == "config.json" }), files.contains(where: { $0.path.hasSuffix(".safetensors") }) else { return nil }
        return FoodPhotoModelPlan(modelId: modelId, files: files)
    }
}

/// The folder of each model in Application Support, and what is in it.
enum FoodPhotoModelStore {
    /// Tests keep their files elsewhere.
    static var rootForTests: URL?
    private static let planFileName = ".download-plan"

    static func root() -> URL {
        if let root = rootForTests { return root }
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("FoodPhotoModels", isDirectory: true)
    }

    /// `owner--name`; anything else that is not a letter, digit, dot, dash or underscore becomes an underscore.
    static func folderName(_ modelId: String) -> String {
        let flat = modelId.replacingOccurrences(of: "/", with: "--")
        let cleaned = String(flat.unicodeScalars.map { scalar -> Character in
            let character = Character(scalar)
            return character.isLetter || character.isNumber || character == "." || character == "-" || character == "_" ? character : "_"
        })
        return cleaned.hasPrefix(".") ? "_" + cleaned : cleaned
    }

    static func directory(for modelId: String) -> URL {
        root().appendingPathComponent(folderName(modelId), isDirectory: true)
    }

    static func fileURL(modelId: String, path: String) -> URL {
        directory(for: modelId).appendingPathComponent(path)
    }

    private static func planURL(modelId: String) -> URL {
        directory(for: modelId).appendingPathComponent(planFileName)
    }

    static func loadPlan(modelId: String) -> FoodPhotoModelPlan? {
        guard let data = try? Data(contentsOf: planURL(modelId: modelId)),
              let plan = try? JSONDecoder().decode(FoodPhotoModelPlan.self, from: data), plan.modelId == modelId else { return nil }
        return plan
    }

    /// Creates the folder (not backed up) and writes the plan into it.
    static func save(plan: FoodPhotoModelPlan) throws {
        var folder = directory(for: plan.modelId)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? folder.setResourceValues(values)
        try JSONEncoder().encode(plan).write(to: planURL(modelId: plan.modelId), options: .atomic)
    }

    /// The file is there with the size the plan says (or, when the Hub gave no size, is not empty).
    static func isPresent(_ file: FoodPhotoModelFile, modelId: String) -> Bool {
        let path = fileURL(modelId: modelId, path: file.path).path
        guard let size = (try? FileManager.default.attributesOfItem(atPath: path))?[.size] as? NSNumber else { return false }
        return file.size > 0 ? size.int64Value == file.size : size.int64Value > 0
    }

    static func missingFiles(of plan: FoodPhotoModelPlan) -> [FoodPhotoModelFile] {
        plan.files.filter { !isPresent($0, modelId: plan.modelId) }
    }

    /// Bytes of the files that are already there.
    static func presentBytes(of plan: FoodPhotoModelPlan) -> Int64 {
        plan.files.filter { isPresent($0, modelId: plan.modelId) }.reduce(0) { $0 + $1.size }
    }

    static func isComplete(modelId: String) -> Bool {
        guard let plan = loadPlan(modelId: modelId), !plan.files.isEmpty else { return false }
        return missingFiles(of: plan).isEmpty
    }

    /// Models whose download was started and is not finished.
    static func incompleteModelIds() -> [String] {
        let folders = (try? FileManager.default.contentsOfDirectory(at: root(), includingPropertiesForKeys: nil)) ?? []
        var ids: [String] = []
        for folder in folders {
            guard let data = try? Data(contentsOf: folder.appendingPathComponent(planFileName)),
                  let plan = try? JSONDecoder().decode(FoodPhotoModelPlan.self, from: data) else { continue }
            if !missingFiles(of: plan).isEmpty { ids.append(plan.modelId) }
        }
        return ids
    }

    static func remove(modelId: String) throws {
        let folder = directory(for: modelId)
        if FileManager.default.fileExists(atPath: folder.path) {
            try FileManager.default.removeItem(at: folder)
        }
    }

    /// What the phone can still store, for the question "is there room for this model".
    static func freeBytes() -> Int64? {
        let values = try? FileManager.default.temporaryDirectory.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return values?.volumeAvailableCapacityForImportantUsage
    }
}

// MARK: - The download

enum FoodPhotoModelDownloadError: Error, Equatable, LocalizedError {
    case invalidModelId
    case listing(status: Int)
    case notAnMLXModel
    case notEnoughSpace(neededMB: Int, freeMB: Int)
    case network(String)

    var errorDescription: String? {
        switch self {
        case .invalidModelId:
            return ExperimentalTexts.text("foodPhoto.mlx.error.invalidId", "That is not a Hugging Face model name. Use owner/name.")
        case let .listing(status):
            return String(format: ExperimentalTexts.text("foodPhoto.mlx.error.notFound", "Hugging Face has no such model, or it needs a login (HTTP %d)."), Int32(status))
        case .notAnMLXModel:
            return ExperimentalTexts.text("foodPhoto.mlx.error.notMLX", "That repository has no MLX model files (config.json and .safetensors weights).")
        case let .notEnoughSpace(needed, free):
            return String(format: ExperimentalTexts.text("foodPhoto.mlx.error.space", "Not enough free space: the model needs about %d MB and the phone has about %d MB free."), Int32(needed), Int32(free))
        case let .network(text):
            return String(format: ExperimentalTexts.text("foodPhoto.mlx.error.network", "Hugging Face could not be reached: %@"), text)
        }
    }
}

struct FoodPhotoModelDownloadStatus: Equatable {
    enum Phase: Equatable {
        /// Nothing is running: not started, or stopped part-way (the files that came in are kept).
        case idle
        /// The list of files is being read.
        case preparing
        case downloading
        /// Every file is there.
        case ready
        case failed(String)
    }

    var phase: Phase = .idle
    var receivedBytes: Int64 = 0
    var totalBytes: Int64 = 0

    var fraction: Double {
        totalBytes > 0 ? min(1, max(0, Double(receivedBytes) / Double(totalBytes))) : 0
    }
}

/// Downloads the files of a model with a background URLSession: the system keeps going while the screen is locked or
/// the app is closed, and tells the app when it is done. A lost connection is retried (resuming where it stopped)
/// a few times. Each task carries `modelId|file` as its description, so a task found after a restart is known.
final class FoodPhotoModelDownloader: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    static let shared = FoodPhotoModelDownloader()
    static let sessionIdentifier = (Bundle.main.bundleIdentifier ?? "xdrip") + ".foodphoto.models"
    static let maximumRetries = 6
    /// Free space kept beyond the model itself.
    static let spareBytes: Int64 = 300 * 1_048_576

    private let lock = NSLock()
    private var failures: [String: String] = [:]
    private var retries: [String: Int] = [:]
    private var preparing: Set<String> = []
    private var backgroundCompletion: (() -> Void)?
    private var session: URLSession!

    private override init() {
        super.init()
        let configuration = URLSessionConfiguration.background(withIdentifier: Self.sessionIdentifier)
        configuration.sessionSendsLaunchEvents = true
        configuration.isDiscretionary = false
        configuration.waitsForConnectivity = true
        configuration.timeoutIntervalForResource = 3 * 24 * 60 * 60
        session = URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
    }

    // MARK: Task descriptions

    private static func description(modelId: String, path: String) -> String { modelId + "|" + path }

    private static func parse(_ description: String?) -> (modelId: String, path: String)? {
        guard let parts = description?.split(separator: "|", maxSplits: 1, omittingEmptySubsequences: false), parts.count == 2 else { return nil }
        return (String(parts[0]), String(parts[1]))
    }

    // MARK: Starting and stopping

    /// Reads the list of files, checks the room on the phone and queues every file that is not there yet.
    func start(modelId: String, allowsCellular: Bool) async throws {
        guard FoodPhotoModelListing.isValid(modelId: modelId), let listing = FoodPhotoModelListing.listingURL(modelId: modelId) else {
            throw FoodPhotoModelDownloadError.invalidModelId
        }
        lock.withLock {
            failures[modelId] = nil
            retries = retries.filter { !$0.key.hasPrefix(modelId + "|") }
            preparing.insert(modelId)
        }
        defer { lock.withLock { _ = preparing.remove(modelId) } }

        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 30
        var request = URLRequest(url: listing)
        request.timeoutInterval = 30
        let data: Data
        let status: Int
        do {
            let (body, response) = try await URLSession(configuration: configuration).data(for: request)
            data = body
            status = (response as? HTTPURLResponse)?.statusCode ?? 0
        } catch {
            throw FoodPhotoModelDownloadError.network(error.localizedDescription)
        }
        guard status == 200 else { throw FoodPhotoModelDownloadError.listing(status: status) }
        guard let plan = FoodPhotoModelListing.plan(modelId: modelId, from: data) else { throw FoodPhotoModelDownloadError.notAnMLXModel }

        let missing = FoodPhotoModelStore.missingFiles(of: plan)
        let needed = missing.reduce(0) { $0 + $1.size }
        if let free = FoodPhotoModelStore.freeBytes(), free < needed + Self.spareBytes {
            throw FoodPhotoModelDownloadError.notEnoughSpace(neededMB: Int((needed + Self.spareBytes) / 1_048_576), freeMB: Int(max(free, 0) / 1_048_576))
        }
        try FoodPhotoModelStore.save(plan: plan)

        let running = await session.allTasks.compactMap { task -> String? in
            guard let parsed = Self.parse(task.taskDescription), parsed.modelId == modelId, task.state == .running || task.state == .suspended else { return nil }
            return parsed.path
        }
        for file in missing where !running.contains(file.path) {
            enqueue(modelId: modelId, file: file, allowsCellular: allowsCellular, resumeData: nil)
        }
    }

    /// Stops the download. The files that came in stay, so that Download continues from there.
    func cancel(modelId: String) async {
        for task in await session.allTasks where Self.parse(task.taskDescription)?.modelId == modelId {
            task.cancel()
        }
        lock.withLock { retries = retries.filter { !$0.key.hasPrefix(modelId + "|") } }
    }

    private func enqueue(modelId: String, file: FoodPhotoModelFile, allowsCellular: Bool, resumeData: Data?) {
        let task: URLSessionDownloadTask
        if let resumeData = resumeData {
            task = session.downloadTask(withResumeData: resumeData)
        } else {
            guard let url = FoodPhotoModelListing.fileURL(modelId: modelId, path: file.path) else { return }
            var request = URLRequest(url: url)
            request.allowsCellularAccess = allowsCellular
            request.allowsExpensiveNetworkAccess = allowsCellular
            request.allowsConstrainedNetworkAccess = allowsCellular
            task = session.downloadTask(with: request)
        }
        task.taskDescription = Self.description(modelId: modelId, path: file.path)
        task.resume()
    }

    // MARK: Status

    /// What the screen shows. Read it about once a second while the download screen is open.
    func status(modelId: String) async -> FoodPhotoModelDownloadStatus {
        guard let plan = FoodPhotoModelStore.loadPlan(modelId: modelId) else {
            let (isPreparing, failure) = lock.withLock { (preparing.contains(modelId), failures[modelId]) }
            if isPreparing { return FoodPhotoModelDownloadStatus(phase: .preparing) }
            if let failure = failure { return FoodPhotoModelDownloadStatus(phase: .failed(failure)) }
            return FoodPhotoModelDownloadStatus()
        }
        let tasks = await session.allTasks.filter { task in
            Self.parse(task.taskDescription)?.modelId == modelId && (task.state == .running || task.state == .suspended)
        }
        let total = plan.totalBytes
        var received = FoodPhotoModelStore.presentBytes(of: plan)
        for task in tasks { received += max(task.countOfBytesReceived, 0) }
        received = total > 0 ? min(received, total) : received
        var status = FoodPhotoModelDownloadStatus(phase: .idle, receivedBytes: received, totalBytes: total)
        let (isPreparing, failure) = lock.withLock { (preparing.contains(modelId), failures[modelId]) }
        if FoodPhotoModelStore.missingFiles(of: plan).isEmpty {
            status.phase = .ready
        } else if isPreparing {
            status.phase = .preparing
        } else if !tasks.isEmpty {
            status.phase = .downloading
        } else if let failure = failure {
            status.phase = .failed(failure)
        }
        return status
    }

    // MARK: Launch and background events

    /// Called when the app starts: a download that was running when the app was closed is still known to the system,
    /// and its results reach the app once the session exists again.
    func reconnectIfNeeded() {
        if !FoodPhotoModelStore.incompleteModelIds().isEmpty { _ = session }
    }

    /// Called by the app delegate when the system woke the app for this session's events.
    func handleBackgroundEvents(identifier: String, completionHandler: @escaping () -> Void) {
        guard identifier == Self.sessionIdentifier else {
            completionHandler()
            return
        }
        lock.withLock { backgroundCompletion = completionHandler }
        _ = session
    }

    // MARK: URLSessionDownloadDelegate

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        guard let parsed = Self.parse(downloadTask.taskDescription) else { return }
        let status = (downloadTask.response as? HTTPURLResponse)?.statusCode ?? 0
        let file = FoodPhotoModelStore.loadPlan(modelId: parsed.modelId)?.files.first { $0.path == parsed.path }
            ?? FoodPhotoModelFile(path: parsed.path, size: 0)
        guard status == 200 || status == 206 else {
            // The temporary file goes when this method returns; an answer that is not the file is not kept.
            retryOrFail(modelId: parsed.modelId, file: file, message: "HTTP \(status): \(parsed.path)", resumeData: nil, retryable: status == 408 || status == 429 || status >= 500)
            return
        }
        let destination = FoodPhotoModelStore.fileURL(modelId: parsed.modelId, path: parsed.path)
        do {
            try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
            if FileManager.default.fileExists(atPath: destination.path) { try FileManager.default.removeItem(at: destination) }
            try FileManager.default.moveItem(at: location, to: destination)
        } catch {
            fail(modelId: parsed.modelId, message: error.localizedDescription)
            return
        }
        if !FoodPhotoModelStore.isPresent(file, modelId: parsed.modelId) {
            try? FileManager.default.removeItem(at: destination)
            retryOrFail(modelId: parsed.modelId, file: file, message: "\(parsed.path): the size does not match", resumeData: nil, retryable: true)
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let error = error, let parsed = Self.parse(task.taskDescription) else { return }
        let nsError = error as NSError
        let resumeData = nsError.userInfo[NSURLSessionDownloadTaskResumeData] as? Data
        // A task that was cancelled on purpose ends with "cancelled" and nothing to resume.
        if nsError.domain == NSURLErrorDomain, nsError.code == NSURLErrorCancelled, resumeData == nil { return }
        let file = FoodPhotoModelStore.loadPlan(modelId: parsed.modelId)?.files.first { $0.path == parsed.path }
            ?? FoodPhotoModelFile(path: parsed.path, size: 0)
        retryOrFail(modelId: parsed.modelId, file: file, message: "\(parsed.path): \(error.localizedDescription)", resumeData: resumeData, retryable: true)
    }

    func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        let handler = lock.withLock { () -> (() -> Void)? in
            let handler = backgroundCompletion
            backgroundCompletion = nil
            return handler
        }
        if let handler = handler {
            DispatchQueue.main.async { handler() }
        }
    }

    // MARK: Retries

    private func retryOrFail(modelId: String, file: FoodPhotoModelFile, message: String, resumeData: Data?, retryable: Bool) {
        let key = Self.description(modelId: modelId, path: file.path)
        let attempt = lock.withLock { () -> Int in
            retries[key, default: 0] += 1
            return retries[key] ?? 0
        }
        guard retryable, attempt <= Self.maximumRetries else {
            fail(modelId: modelId, message: message)
            return
        }
        let cellular = UserDefaults.standard.experimentalFoodPhotoMLXCellular
        DispatchQueue.global().asyncAfter(deadline: .now() + Double(attempt) * 5) { [weak self] in
            self?.enqueue(modelId: modelId, file: file, allowsCellular: cellular, resumeData: resumeData)
        }
    }

    private func fail(modelId: String, message: String) {
        lock.withLock { failures[modelId] = message }
        Task { await self.cancel(modelId: modelId) }
    }
}

// MARK: - What the settings screen and the engine list use

enum FoodPhotoMLXSupport {
    /// The MLX packages are part of this build.
    static var isLinked: Bool {
        #if canImport(MLX) && canImport(MLXVLM) && canImport(MLXLMCommon) && canImport(Tokenizers)
        return true
        #else
        return false
        #endif
    }

    /// Usable when every file of the chosen model is on the phone.
    static func availability(defaults: UserDefaults = .standard) -> (available: Bool, reason: String?) {
        guard isLinked else {
            return (false, ExperimentalTexts.text("foodPhoto.mlx.notBuilt", "This build has no MLX support"))
        }
        guard hasDownloadedFiles(modelId: defaults.experimentalFoodPhotoMLXModel) else {
            return (false, ExperimentalTexts.text("foodPhoto.mlx.notDownloaded", "Not downloaded"))
        }
        return (true, nil)
    }

    /// Replaces the look at the files in tests (the test host has no downloaded model); nil in the app.
    static var filesCheckForTests: ((String) -> Bool)?

    static func hasDownloadedFiles(modelId: String) -> Bool {
        if let check = filesCheckForTests { return check(modelId) }
        return FoodPhotoModelStore.isComplete(modelId: modelId)
    }

    static func makeEngine(modelId: String) -> FoodPhotoEngine? {
        #if canImport(MLX) && canImport(MLXVLM) && canImport(MLXLMCommon) && canImport(Tokenizers)
        return FoodPhotoMLXEngine(modelId: modelId)
        #else
        return nil
        #endif
    }

    /// Stops a running download of the model and deletes what came in.
    static func removeDownload(modelId: String) async throws {
        await FoodPhotoModelDownloader.shared.cancel(modelId: modelId)
        try FoodPhotoModelStore.remove(modelId: modelId)
    }
}

#if canImport(MLX) && canImport(MLXVLM) && canImport(MLXLMCommon) && canImport(Tokenizers)

// MARK: - Loading: the files are already on the phone

/// MLXLMCommon wants a `Downloader` even when the model is a folder. Every file is downloaded by
/// `FoodPhotoModelDownloader`, so asking this one for anything is a mistake.
private struct FoodPhotoNoDownloader: MLXLMCommon.Downloader {
    func download(
        id: String,
        revision: String?,
        matching patterns: [String],
        useLatest: Bool,
        progressHandler: @Sendable @escaping (Foundation.Progress) -> Void
    ) async throws -> URL {
        throw FoodPhotoEngineError.mlxNotReady
    }
}

/// swift-transformers' tokenizer seen as MLXLMCommon's.
private struct FoodPhotoTokenizerBridge: MLXLMCommon.Tokenizer {
    private let upstream: any Tokenizers.Tokenizer

    init(_ upstream: any Tokenizers.Tokenizer) {
        self.upstream = upstream
    }

    func encode(text: String, addSpecialTokens: Bool) -> [Int] {
        upstream.encode(text: text, addSpecialTokens: addSpecialTokens)
    }

    // swift-transformers calls it `decode(tokens:)`.
    func decode(tokenIds: [Int], skipSpecialTokens: Bool) -> String {
        upstream.decode(tokens: tokenIds, skipSpecialTokens: skipSpecialTokens)
    }

    func convertTokenToId(_ token: String) -> Int? {
        upstream.convertTokenToId(token)
    }

    func convertIdToToken(_ id: Int) -> String? {
        upstream.convertIdToToken(id)
    }

    var bosToken: String? { upstream.bosToken }
    var eosToken: String? { upstream.eosToken }
    var unknownToken: String? { upstream.unknownToken }

    func applyChatTemplate(
        messages: [[String: any Sendable]],
        tools: [[String: any Sendable]]?,
        additionalContext: [String: any Sendable]?
    ) throws -> [Int] {
        do {
            return try upstream.applyChatTemplate(messages: messages, tools: tools, additionalContext: additionalContext)
        } catch Tokenizers.TokenizerError.missingChatTemplate {
            throw MLXLMCommon.TokenizerError.missingChatTemplate
        }
    }
}

private struct FoodPhotoTokenizerLoader: MLXLMCommon.TokenizerLoader {
    func load(from directory: URL) async throws -> any MLXLMCommon.Tokenizer {
        let upstream = try await Tokenizers.AutoTokenizer.from(modelFolder: directory)
        return FoodPhotoTokenizerBridge(upstream)
    }
}

enum FoodPhotoMLXLoader {
    /// The model as a container, read from the folder the downloader filled. The stop tokens of the catalog are named
    /// here because a folder, unlike a Hub id, is not looked up in mlx-swift-lm's registry.
    static func container(modelId: String) async throws -> ModelContainer {
        let configuration = ModelConfiguration(directory: FoodPhotoModelStore.directory(for: modelId),
                                               extraEOSTokens: Set(FoodPhotoMLXCatalog.extraEOSTokens(for: modelId)))
        return try await VLMModelFactory.shared.loadContainer(
            from: FoodPhotoNoDownloader(),
            using: FoodPhotoTokenizerLoader(),
            configuration: configuration,
            useLatest: false,
            progressHandler: { _ in }
        )
    }
}

// MARK: - Asking

/// Sees the photo. A model of the JSON kind gets the same instructions as the cloud model and answers with the same
/// JSON; the small ones are asked for a list of names and percentages, and the nutrition comes from the food library.
struct FoodPhotoMLXEngine: FoodPhotoEngine {
    let modelId: String

    var kind: FoodPhotoEngineKind { .local }
    var title: String { FoodPhotoMLXCatalog.name(for: modelId) }

    func identify(_ input: FoodPhotoEngineInput) async throws -> FoodPhotoGuessList {
        guard let jpeg = input.jpeg, let image = CIImage(data: jpeg) else { throw FoodPhotoEngineError.noPhoto }
        guard FoodPhotoMLXSupport.hasDownloadedFiles(modelId: modelId) else { throw FoodPhotoEngineError.mlxNotReady }
        // iOS refuses graphics work to an app that is not on screen, and the model would be ended in the middle of it.
        let onScreen = await MainActor.run { UIApplication.shared.applicationState == .active }
        guard onScreen else { throw FoodPhotoEngineError.appInBackground }
        if let weights = FoodPhotoMLXCatalog.weightsBytes(for: modelId) {
            let verdict = FoodPhotoMemory.verdict(weights: weights, availableBytes: FoodPhotoMemory.availableBytes())
            guard verdict.fits else { throw FoodPhotoEngineError.mlxMemory(requiredMB: verdict.requiredMB, availableMB: verdict.availableMB) }
        }
        MLX.Memory.cacheLimit = FoodPhotoMemory.mlxCacheLimitBytes
        defer { MLX.Memory.clearCache() }
        let answer = try await generate(image: image, input: input)
        guard let list = FoodPhotoLocalAnswerReader.read(answer) else { throw FoodPhotoEngineError.noAnswer }
        return list
    }

    /// The model and the session are local to this method: they are released when it returns, before the cache is cleared.
    private func generate(image: CIImage, input: FoodPhotoEngineInput) async throws -> String {
        let container: ModelContainer
        do {
            container = try await FoodPhotoMLXLoader.container(modelId: modelId)
        } catch {
            throw FoodPhotoEngineError.mlx(error.localizedDescription)
        }
        let style = FoodPhotoMLXCatalog.promptStyle(for: modelId)
        let system = style == .list ? FoodPhotoPrompt.listSystem : FoodPhotoPrompt.cloudSystem
        let prompt = style == .list ? FoodPhotoPrompt.listUser(input) : FoodPhotoPrompt.cloudUser(input)
        // Answers are short and should not wander: a low temperature with nucleus sampling (Qwen's advice for images is
        // 0.8), and no thinking for the models that think unless told not to (other templates ignore the flag). The photo
        // is fitted into 672 px on the long edge (the package's default is 512), so that a small plate keeps its detail.
        let session = ChatSession(container, instructions: system,
                                  generateParameters: GenerateParameters(maxTokens: style == .list ? 300 : 900, temperature: 0.2, topP: 0.8),
                                  processing: UserInput.Processing(resize: CGSize(width: 672, height: 672)),
                                  additionalContext: ["enable_thinking": false])
        let answer: String
        do {
            answer = try await session.respond(to: prompt, image: UserInput.Image.ciImage(image))
        } catch {
            throw FoodPhotoEngineError.mlx(error.localizedDescription)
        }
        // What the model said, so that a log shows why a photo gave nothing (names of foods only, never the photo).
        let flat = answer.replacingOccurrences(of: "\n", with: " / ")
        trace("in FoodPhotoMLXEngine, %{public}@ (%{public}@ style) answered: %{public}@", log: FoodPhotoMLXEngine.log,
              category: ConstantsLog.categoryFoodPhoto, type: .info, modelId, style == .list ? "list" : "json", String(flat.prefix(600)))
        return answer
    }

    private static let log = OSLog(subsystem: ConstantsLog.subSystem, category: ConstantsLog.categoryFoodPhoto)
}

#endif
