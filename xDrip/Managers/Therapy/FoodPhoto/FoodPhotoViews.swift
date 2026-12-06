//
//  FoodPhotoViews.swift
//  xdrip
//
//  Food photo (fork extension): the camera with depth, the flow from a photo to a meal, and its settings.
//  The carb entry's "Estimate from a photo" button opens `FoodPhotoFlowView`: capture (or pick a photo), measure
//  the food volume from the depth map, ask the engines (`FoodPhotoPipeline`), then show the result in the food
//  library's meal editor (`FoodPickerView`) so that the person checks and corrects every amount before it fills
//  the carb field. Nothing is saved or sent without that step. Never compiled or tried on a real phone.
//

import AVFoundation
import PhotosUI
import SwiftUI
import simd

/// What the camera (or the photo picker) hands to the flow.
struct FoodPhotoCapture {
    var jpeg: Data
    var depth: FoodDepthMap?
    /// The phone has a camera that can deliver depth (the photo may still have none).
    var hasDepthHardware: Bool
}

extension FoodDepthMap {
    /// Reads a depth map as float metres (a disparity map from a dual camera is converted) together with the
    /// pinhole intrinsics, scaled from the calibration's reference size to the depth map's own size.
    init?(depthData: AVDepthData) {
        let converted = depthData.depthDataType == kCVPixelFormatType_DepthFloat32
            ? depthData : depthData.converting(toDepthDataType: kCVPixelFormatType_DepthFloat32)
        guard let calibration = converted.cameraCalibrationData else { return nil }
        let reference = calibration.intrinsicMatrixReferenceDimensions
        guard reference.width > 0, reference.height > 0 else { return nil }
        let buffer = converted.depthDataMap
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        let width = CVPixelBufferGetWidth(buffer)
        let height = CVPixelBufferGetHeight(buffer)
        guard width > 0, height > 0, let base = CVPixelBufferGetBaseAddress(buffer) else { return nil }
        let rowBytes = CVPixelBufferGetBytesPerRow(buffer)
        var values = [Float](repeating: 0, count: width * height)
        for row in 0 ..< height {
            let pointer = base.advanced(by: row * rowBytes).assumingMemoryBound(to: Float32.self)
            for column in 0 ..< width { values[row * width + column] = pointer[column] }
        }
        let matrix = calibration.intrinsicMatrix
        let scaleX = Double(width) / Double(reference.width)
        let scaleY = Double(height) / Double(reference.height)
        self.init(width: width, height: height, depth: values,
                  focalX: Double(matrix.columns.0.x) * scaleX, focalY: Double(matrix.columns.1.y) * scaleY,
                  centerX: Double(matrix.columns.2.x) * scaleX, centerY: Double(matrix.columns.2.y) * scaleY)
    }
}

// MARK: - Camera

final class FoodPhotoCameraModel: NSObject, ObservableObject, AVCapturePhotoCaptureDelegate {
    enum State: Equatable {
        case starting
        case running
        case denied
        case unavailable
    }

    @Published private(set) var state: State = .starting
    @Published private(set) var hasDepth = false
    @Published private(set) var isCapturing = false

    let session = AVCaptureSession()
    private let output = AVCapturePhotoOutput()
    private let queue = DispatchQueue(label: "xdrip.foodphoto.camera")
    private var configured = false
    private var completion: ((FoodPhotoCapture?) -> Void)?

    func start() {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            prepareAndRun()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
                DispatchQueue.main.async {
                    if granted {
                        self?.prepareAndRun()
                    } else {
                        self?.state = .denied
                    }
                }
            }
        default:
            state = .denied
        }
    }

    func stop() {
        queue.async { [weak self] in
            guard let self = self, self.session.isRunning else { return }
            self.session.stopRunning()
        }
    }

    private func prepareAndRun() {
        queue.async { [weak self] in
            guard let self = self else { return }
            if !self.configured && !self.configure() {
                DispatchQueue.main.async { self.state = .unavailable }
                return
            }
            if !self.session.isRunning { self.session.startRunning() }
            DispatchQueue.main.async { self.state = .running }
        }
    }

    /// The LiDAR camera when there is one (the best depth), else a dual camera, else the plain wide camera.
    private func configure() -> Bool {
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        session.sessionPreset = .photo
        let types: [AVCaptureDevice.DeviceType] = [.builtInLiDARDepthCamera, .builtInDualWideCamera, .builtInDualCamera, .builtInWideAngleCamera]
        var device: AVCaptureDevice?
        for type in types {
            if let found = AVCaptureDevice.default(type, for: .video, position: .back) {
                device = found
                break
            }
        }
        guard let camera = device, let input = try? AVCaptureDeviceInput(device: camera),
              session.canAddInput(input), session.canAddOutput(output) else { return false }
        session.addInput(input)
        session.addOutput(output)
        let depth = output.isDepthDataDeliverySupported
        output.isDepthDataDeliveryEnabled = depth
        if let connection = output.connection(with: .video) { Self.rotateToPortrait(connection) }
        configured = true
        DispatchQueue.main.async { self.hasDepth = depth }
        return true
    }

    static func rotateToPortrait(_ connection: AVCaptureConnection) {
        if #available(iOS 17.0, *) {
            if connection.isVideoRotationAngleSupported(90) { connection.videoRotationAngle = 90 }
        } else if connection.isVideoOrientationSupported {
            connection.videoOrientation = .portrait
        }
    }

    func capture(_ done: @escaping (FoodPhotoCapture?) -> Void) {
        guard state == .running, !isCapturing else { return }
        isCapturing = true
        completion = done
        queue.async { [weak self] in
            guard let self = self else { return }
            let settings: AVCapturePhotoSettings
            if self.output.availablePhotoCodecTypes.contains(.jpeg) {
                settings = AVCapturePhotoSettings(format: [AVVideoCodecKey: AVVideoCodecType.jpeg])
            } else {
                settings = AVCapturePhotoSettings()
            }
            if self.output.isDepthDataDeliveryEnabled {
                settings.isDepthDataDeliveryEnabled = true
                settings.embedsDepthDataInPhoto = false
            }
            self.output.capturePhoto(with: settings, delegate: self)
        }
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        var capture: FoodPhotoCapture?
        if error == nil, let data = photo.fileDataRepresentation(), let jpeg = FoodPhotoImage.prepared(from: data) {
            var map: FoodDepthMap?
            if let depthData = photo.depthData { map = FoodDepthMap(depthData: depthData) }
            capture = FoodPhotoCapture(jpeg: jpeg, depth: map, hasDepthHardware: output.isDepthDataDeliveryEnabled)
        }
        DispatchQueue.main.async {
            self.isCapturing = false
            let done = self.completion
            self.completion = nil
            done?(capture)
        }
    }
}

final class FoodPhotoPreviewUIView: UIView {
    override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }

    var previewLayer: AVCaptureVideoPreviewLayer {
        // swiftlint:disable:next force_cast
        layer as! AVCaptureVideoPreviewLayer
    }
}

struct FoodPhotoPreviewView: UIViewRepresentable {
    let session: AVCaptureSession

    func makeUIView(context: Context) -> FoodPhotoPreviewUIView {
        let view = FoodPhotoPreviewUIView()
        view.previewLayer.session = session
        view.previewLayer.videoGravity = .resizeAspectFill
        return view
    }

    func updateUIView(_ uiView: FoodPhotoPreviewUIView, context: Context) {
        if let connection = uiView.previewLayer.connection { FoodPhotoCameraModel.rotateToPortrait(connection) }
    }
}

// MARK: - Flow

/// Holds the answer of the "send this photo to the cloud?" question while the engines are waiting for it.
final class FoodPhotoDecision: ObservableObject {
    var continuation: CheckedContinuation<Bool, Never>?

    func resolve(_ answer: Bool) {
        continuation?.resume(returning: answer)
        continuation = nil
    }
}

struct FoodPhotoFlowView: View {
    let onDone: (MealTotals) -> Void

    struct Review {
        var ingredients: [MealIngredient]
        var notice: String
    }

    enum Stage {
        case capture
        case analysing
        case review(Review)
        case failed([String])
    }

    @Environment(\.dismiss) private var dismiss
    @StateObject private var camera = FoodPhotoCameraModel()
    @StateObject private var decision = FoodPhotoDecision()
    @State private var stage: Stage = .capture
    @State private var hint = ""
    @State private var pickedPhoto: PhotosPickerItem?
    @State private var asksCloud = false

    var body: some View {
        Group {
            switch stage {
            case .capture:
                captureView
            case .analysing:
                analysingView
            case let .review(review):
                FoodPickerView(initialMeal: review.ingredients, notice: review.notice, onDone: onDone)
            case let .failed(problems):
                failedView(problems)
            }
        }
        .alert(ExperimentalTexts.text("foodPhoto.cloudAsk.title", "Send this photo to the cloud?"), isPresented: $asksCloud) {
            Button(ExperimentalTexts.text("foodPhoto.cloudAsk.send", "Send")) { decision.resolve(true) }
            Button(Texts_Common.Cancel, role: .cancel) { decision.resolve(false) }
        } message: {
            Text(ExperimentalTexts.text("foodPhoto.cloudAsk.message", "The photo, and what you typed about it, go to the Anthropic cloud service to be analysed. Nothing else leaves the phone."))
        }
    }

    // MARK: Capture

    private var captureView: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 12) {
                    ZStack {
                        Color.black
                        if camera.state == .running {
                            FoodPhotoPreviewView(session: camera.session)
                        } else {
                            Text(cameraStatusText).foregroundStyle(.white).multilineTextAlignment(.center).padding()
                        }
                        GeometryReader { proxy in
                            Circle()
                                .stroke(style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
                                .foregroundColor(.white)
                                .frame(width: 2 * FoodVolumeEstimator.regionRadiusFraction * proxy.size.width,
                                       height: 2 * FoodVolumeEstimator.regionRadiusFraction * proxy.size.width)
                                .position(x: proxy.size.width / 2, y: proxy.size.height / 2)
                        }
                    }
                    .aspectRatio(3.0 / 4.0, contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: 12))

                    Text(ExperimentalTexts.text("foodPhoto.tips", "Hold the phone flat above the plate, about 40 cm up, so that the plate fills the circle and the table shows around it."))
                        .font(.footnote).foregroundStyle(.secondary)
                    if camera.state == .running && !camera.hasDepth {
                        Text(ExperimentalTexts.text("foodPhoto.noDepthCamera", "This phone has no depth camera: the amounts will not be measured."))
                            .font(.footnote).foregroundStyle(.orange)
                    }
                    TextField(ExperimentalTexts.text("foodPhoto.hint", "What is it? (optional)"), text: $hint)
                        .textFieldStyle(.roundedBorder)
                        .autocorrectionDisabled()

                    HStack(spacing: 24) {
                        PhotosPicker(selection: $pickedPhoto, matching: .images) {
                            Label(ExperimentalTexts.text("foodPhoto.choose", "Choose a photo"), systemImage: "photo")
                        }
                        Button {
                            camera.capture { capture in
                                if let capture = capture {
                                    analyse(capture)
                                } else {
                                    stage = .failed([ExperimentalTexts.text("foodPhoto.error.capture", "The photo could not be taken.")])
                                }
                            }
                        } label: {
                            ZStack {
                                Circle().stroke(Color.accentColor, lineWidth: 3).frame(width: 64, height: 64)
                                Circle().fill(Color.accentColor).frame(width: 52, height: 52)
                            }
                        }
                        .disabled(camera.state != .running || camera.isCapturing)
                        .accessibilityLabel(ExperimentalTexts.text("foodPhoto.shutter", "Take the photo"))
                    }
                }
                .padding()
            }
            .navigationTitle(ExperimentalTexts.text("foodPhoto.title", "Food photo"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(Texts_Common.Cancel) { dismiss() } }
            }
        }
        .onAppear { camera.start() }
        .onDisappear { camera.stop() }
        .onChange(of: pickedPhoto) { item in
            guard let item = item else { return }
            pickedPhoto = nil
            Task {
                let data = try? await item.loadTransferable(type: Data.self)
                await MainActor.run {
                    if let data = data, let jpeg = FoodPhotoImage.prepared(from: data) {
                        analyse(FoodPhotoCapture(jpeg: jpeg, depth: nil, hasDepthHardware: false))
                    } else {
                        stage = .failed([ExperimentalTexts.text("foodPhoto.error.pick", "That photo could not be read.")])
                    }
                }
            }
        }
    }

    private var cameraStatusText: String {
        switch camera.state {
        case .starting: return ExperimentalTexts.text("foodPhoto.camera.starting", "Starting the camera…")
        case .running: return ""
        case .denied: return ExperimentalTexts.text("foodPhoto.camera.denied", "Camera access is off. Allow it in the iPhone's Settings, or choose a photo.")
        case .unavailable: return ExperimentalTexts.text("foodPhoto.camera.unavailable", "No camera is available. Choose a photo instead.")
        }
    }

    // MARK: Analysis

    private var analysingView: some View {
        VStack(spacing: 16) {
            ProgressView()
            Text(ExperimentalTexts.text("foodPhoto.analysing", "Looking at the photo…")).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @MainActor
    private func askCloud() async -> Bool {
        await withCheckedContinuation { continuation in
            decision.continuation = continuation
            asksCloud = true
        }
    }

    @MainActor
    private func analyse(_ capture: FoodPhotoCapture) {
        stage = .analysing
        let typed = hint
        Task {
            var measurement: FoodVolumeMeasurement?
            var volumeFailure: FoodVolumeFailure?
            if let map = capture.depth {
                let result = await Task.detached(priority: .userInitiated) { FoodVolumeEstimator.measure(map) }.value
                switch result {
                case let .success(value): measurement = value
                case let .failure(reason): volumeFailure = reason
                }
            }
            let labels = await Task.detached(priority: .userInitiated) { FoodPhotoVisionLabels.classify(jpeg: capture.jpeg) }.value
            let input = FoodPhotoEngineInput(jpeg: capture.jpeg, labels: labels, volumeMl: measurement?.volumeMl, hint: typed,
                                             languageCode: Locale.preferredLanguages.first ?? "en")
            let engines = FoodPhotoEngines.make(hasPhoto: true)
            guard !engines.isEmpty else {
                stage = .failed([ExperimentalTexts.text("foodPhoto.error.noEngine", "Nothing can analyse the photo. Turn on the on-device model (Apple Intelligence on iOS 26, or a downloaded MLX model) or the cloud fallback in Settings > Experimental features > Food photo.")])
                return
            }
            let source = FoodPhotoLibrary.matching()
            let volumeMl = measurement?.volumeMl
            let outcome = await FoodPhotoPipeline.run(engines: engines, input: input, confirmCloud: { await askCloud() }, isUsable: { list in
                !FoodPhotoMealBuilder.build(list, volumeMl: volumeMl, library: source.library, display: source.display).lines.isEmpty
            })
            switch outcome {
            case let .success(analysis):
                let meal = FoodPhotoMealBuilder.build(analysis.list, volumeMl: measurement?.volumeMl, library: source.library, display: source.display)
                if meal.lines.isEmpty {
                    stage = .failed(analysis.problems + [ExperimentalTexts.text("foodPhoto.error.nothingUsable", "The model named no food that could be used. Try again, or add the foods from the food library.")])
                } else {
                    let notice = FoodPhotoNotice.text(engine: analysis.engine, measurement: measurement, volumeFailure: volumeFailure,
                                                      hadDepth: capture.depth != nil, meal: meal, problems: analysis.problems)
                    stage = .review(Review(ingredients: meal.ingredients, notice: notice))
                }
            case let .failure(failure):
                stage = .failed(failure.problems)
            }
        }
    }

    private func failedView(_ problems: [String]) -> some View {
        NavigationStack {
            Form {
                Section {
                    ForEach(Array(problems.enumerated()), id: \.offset) { entry in
                        Text(entry.element)
                    }
                }
                Section {
                    Button(ExperimentalTexts.text("foodPhoto.tryAgain", "Try again")) { stage = .capture }
                }
            }
            .navigationTitle(ExperimentalTexts.text("foodPhoto.title", "Food photo"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(Texts_Common.Cancel) { dismiss() } }
            }
        }
    }
}

// MARK: - Settings

/// Runs the MLX model download for the settings screen and keeps its progress and message.
@MainActor
final class FoodPhotoMLXDownloadModel: ObservableObject {
    /// 0...1 while a download runs, nil otherwise.
    @Published var fraction: Double?
    @Published var message: String?
    /// Bumped when the files changed, so that the screen reads the status again.
    @Published var revision = 0

    func start(modelId: String) {
        guard fraction == nil else { return }
        fraction = 0
        message = nil
        Task {
            do {
                try await FoodPhotoMLXSupport.download(modelId: modelId) { [weak self] value in
                    Task { @MainActor in self?.fraction = value }
                }
            } catch {
                message = error.localizedDescription
            }
            fraction = nil
            revision += 1
        }
    }

    func remove(modelId: String) {
        do {
            try FoodPhotoMLXSupport.removeDownload(modelId: modelId)
            message = nil
        } catch {
            message = error.localizedDescription
        }
        revision += 1
    }
}

struct FoodPhotoSettingsView: View {
    @State private var enabled = UserDefaults.standard.experimentalFoodPhotoEnabled
    @State private var useLocal = UserDefaults.standard.experimentalFoodPhotoLocal
    @State private var useCloud = UserDefaults.standard.experimentalFoodPhotoCloud
    @State private var model = UserDefaults.standard.experimentalFoodPhotoModel
    @State private var newKey = ""
    @State private var hasKey = FoodPhotoServices.keyStore.apiKey() != nil
    @State private var keyFailed = false
    @State private var asksAboutCloud = false
    @State private var localEngine = UserDefaults.standard.experimentalFoodPhotoLocalEngine
    @State private var mlxModel = UserDefaults.standard.experimentalFoodPhotoMLXModel
    @State private var asksAboutDownload = false
    @StateObject private var download = FoodPhotoMLXDownloadModel()

    var body: some View {
        Form {
            Section(footer: Text(ExperimentalTexts.text("foodPhoto.footer.main", "Adds an \"Estimate from a photo\" button to the carb entry. The result is only an estimate, often 20 to 30 % off or more, and it always opens in the meal editor so that you check every amount before it is used."))) {
                Toggle(ExperimentalTexts.text("foodPhoto.enable", "Estimate carbs from a photo"), isOn: Binding(
                    get: { enabled },
                    set: { value in
                        enabled = value
                        UserDefaults.standard.experimentalFoodPhotoEnabled = value
                    }))
            }
            Section(header: Text(ExperimentalTexts.text("foodPhoto.local.header", "On this phone")),
                    footer: Text(ExperimentalTexts.text("foodPhoto.local.footer", "The volume comes from the depth camera (LiDAR on Pro iPhones). Apple's on-device model names the foods from what the phone's image classifier recognises in the photo, so it cannot see the photo itself: type what the meal is if the result is wrong. It needs iOS 26 and Apple Intelligence. An MLX vision model is shown the photo itself. Nothing leaves the phone."))) {
                Toggle(ExperimentalTexts.text("foodPhoto.local.toggle", "Use the on-device model"), isOn: Binding(
                    get: { useLocal },
                    set: { value in
                        useLocal = value
                        UserDefaults.standard.experimentalFoodPhotoLocal = value
                    }))
                Picker(ExperimentalTexts.text("foodPhoto.engine", "Model on this phone"), selection: Binding(
                    get: { localEngine },
                    set: { value in
                        localEngine = value
                        UserDefaults.standard.experimentalFoodPhotoLocalEngine = value
                    })) {
                    Text(ExperimentalTexts.text("foodPhoto.engine.apple", "Apple Intelligence (reads labels)")).tag(FoodPhotoLocalEngineChoice.apple)
                    Text(ExperimentalTexts.text("foodPhoto.engine.mlx", "MLX vision model (sees the photo)")).tag(FoodPhotoLocalEngineChoice.mlx)
                }
                LabeledContent(ExperimentalTexts.text("foodPhoto.local.status", "Status"), value: localStatus)
            }
            if localEngine == .mlx {
                mlxSection
            }
            Section(header: Text(ExperimentalTexts.text("foodPhoto.cloud.header", "Cloud model (optional)")),
                    footer: Text(ExperimentalTexts.text("foodPhoto.cloud.footer", "Used only when the on-device model cannot answer. It sends the photo itself to the Anthropic cloud service with your own API key, after you confirm each photo. A photo of a meal can show more than the meal. The key is kept in the Keychain of this phone and is not part of backups. Usage is billed to your Anthropic account."))) {
                Toggle(ExperimentalTexts.text("foodPhoto.cloud.toggle", "Cloud fallback"), isOn: Binding(
                    get: { useCloud },
                    set: { value in
                        if value {
                            asksAboutCloud = true
                        } else {
                            useCloud = false
                            UserDefaults.standard.experimentalFoodPhotoCloud = false
                        }
                    }))
                LabeledContent(ExperimentalTexts.text("foodPhoto.cloud.keyStatus", "API key"),
                               value: hasKey ? ExperimentalTexts.text("foodPhoto.cloud.keySaved", "Saved") : ExperimentalTexts.text("foodPhoto.cloud.keyMissing", "Not saved"))
                SecureField(ExperimentalTexts.text("foodPhoto.cloud.keyField", "Paste an Anthropic API key"), text: $newKey)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Button(ExperimentalTexts.text("foodPhoto.cloud.saveKey", "Save key")) {
                    if FoodPhotoServices.keyStore.save(apiKey: newKey) {
                        hasKey = true
                        keyFailed = false
                        newKey = ""
                    } else {
                        keyFailed = true
                    }
                }
                .disabled(newKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                if keyFailed {
                    Text(ExperimentalTexts.text("foodPhoto.cloud.keyFailed", "The key could not be saved.")).font(.footnote).foregroundStyle(.red)
                }
                if hasKey {
                    Button(ExperimentalTexts.text("foodPhoto.cloud.removeKey", "Remove key"), role: .destructive) {
                        FoodPhotoServices.keyStore.deleteKey()
                        hasKey = false
                    }
                }
                TextField(FoodPhotoSettings.defaultModel, text: $model)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .onChange(of: model) { value in
                        UserDefaults.standard.experimentalFoodPhotoModel = value
                    }
            }
        }
        .navigationTitle(ExperimentalTexts.text("foodPhoto.title", "Food photo"))
        .navigationBarTitleDisplayMode(.inline)
        .alert(ExperimentalTexts.text("foodPhoto.mlx.confirm.title", "Download the model?"), isPresented: $asksAboutDownload) {
            Button(ExperimentalTexts.text("foodPhoto.mlx.confirm.download", "Download")) {
                download.start(modelId: mlxModel)
            }
            Button(Texts_Common.Cancel, role: .cancel) {}
        } message: {
            Text(ExperimentalTexts.text("foodPhoto.mlx.confirm.message", "The files come from Hugging Face (huggingface.co) and can take a lot of space and mobile data, so use Wi-Fi. No photo is sent. The model is loaded once to check that it works."))
        }
        .alert(ExperimentalTexts.text("foodPhoto.cloud.confirm.title", "Allow the cloud fallback?"), isPresented: $asksAboutCloud) {
            Button(ExperimentalTexts.text("foodPhoto.cloud.confirm.enable", "Allow")) {
                useCloud = true
                UserDefaults.standard.experimentalFoodPhotoCloud = true
            }
            Button(Texts_Common.Cancel, role: .cancel) {}
        } message: {
            Text(ExperimentalTexts.text("foodPhoto.cloud.confirm.message", "When the on-device model cannot answer, the app can offer to send the photo to the Anthropic cloud service. You are asked again for every photo."))
        }
    }

    private var localStatus: String {
        _ = download.revision
        let availability = FoodPhotoLocalModel.availability()
        if availability.available { return ExperimentalTexts.text("foodPhoto.local.ready", "Ready") }
        return availability.reason ?? ExperimentalTexts.text("foodPhoto.local.notAvailable", "Not available")
    }

    private static let customModelTag = ""

    /// The two models MLXVLM lists as tried, or "Other" for any other Hugging Face id.
    private var mlxPreset: Binding<String> {
        Binding(
            get: {
                if mlxModel == FoodPhotoSettings.smallMLXModel || mlxModel == FoodPhotoSettings.largeMLXModel { return mlxModel }
                return Self.customModelTag
            },
            set: { value in
                guard value != Self.customModelTag else { return }
                mlxModel = value
                UserDefaults.standard.experimentalFoodPhotoMLXModel = value
            })
    }

    private var mlxIsDownloaded: Bool {
        _ = download.revision
        return UserDefaults.standard.experimentalFoodPhotoMLXReady == mlxModel && FoodPhotoMLXSupport.hasDownloadedFiles(modelId: mlxModel)
    }

    private var mlxSection: some View {
        Section(header: Text(ExperimentalTexts.text("foodPhoto.mlx.header", "MLX vision model")),
                footer: Text(ExperimentalTexts.text("foodPhoto.mlx.footer", "A vision-language model that runs on this phone and is shown the photo itself, so it can tell dishes apart better than the classifier labels. The files are downloaded once from Hugging Face (huggingface.co) when you tap Download; analysing a photo then makes no network request. The small model is the safe choice: the larger one needs a phone with plenty of free memory, and iOS may close the app while it loads. The answers are only as good as the model is small."))) {
            Picker(ExperimentalTexts.text("foodPhoto.mlx.model", "Model"), selection: mlxPreset) {
                Text(ExperimentalTexts.text("foodPhoto.mlx.small", "SmolVLM2 500M (small)")).tag(FoodPhotoSettings.smallMLXModel)
                Text(ExperimentalTexts.text("foodPhoto.mlx.large", "Qwen2.5-VL 3B 4-bit (larger)")).tag(FoodPhotoSettings.largeMLXModel)
                Text(ExperimentalTexts.text("foodPhoto.mlx.custom", "Other")).tag(Self.customModelTag)
            }
            TextField(ExperimentalTexts.text("foodPhoto.mlx.idField", "Hugging Face model id (owner/name)"), text: $mlxModel)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .onChange(of: mlxModel) { value in
                    UserDefaults.standard.experimentalFoodPhotoMLXModel = value
                }
            if let fraction = download.fraction {
                ProgressView(value: fraction) {
                    Text(ExperimentalTexts.text("foodPhoto.mlx.downloading", "Downloading…"))
                }
            } else {
                Button(ExperimentalTexts.text("foodPhoto.mlx.download", "Download and test the model")) {
                    asksAboutDownload = true
                }
                .disabled(!FoodPhotoMLXSupport.isLinked)
            }
            if mlxIsDownloaded && download.fraction == nil {
                Button(ExperimentalTexts.text("foodPhoto.mlx.remove", "Delete the downloaded model"), role: .destructive) {
                    download.remove(modelId: mlxModel)
                }
            }
            if let message = download.message {
                Text(message).font(.footnote).foregroundStyle(.red)
            }
        }
    }
}
