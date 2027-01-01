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
import UIKit
import simd

/// What the camera (or the photo picker) hands to the flow.
struct FoodPhotoCapture {
    var jpeg: Data
    var depth: FoodDepthMap?
    /// The phone has a camera that can deliver depth (the photo may still have none).
    var hasDepthHardware: Bool
    /// The depth picture that was on the camera view when the photo was taken, for the analysis screen.
    var depthPreview: UIImage?
}

/// The depth map of one live frame, read as metres. The frames of the preview carry no calibration data, so this is
/// not a `FoodDepthMap`: it is only drawn.
struct FoodDepthFrame {
    let width: Int
    let height: Int
    let values: [Float]

    init?(depthData: AVDepthData) {
        let converted = depthData.depthDataType == kCVPixelFormatType_DepthFloat32
            ? depthData : depthData.converting(toDepthDataType: kCVPixelFormatType_DepthFloat32)
        let buffer = converted.depthDataMap
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        let columns = CVPixelBufferGetWidth(buffer)
        let rows = CVPixelBufferGetHeight(buffer)
        guard columns > 0, rows > 0, let base = CVPixelBufferGetBaseAddress(buffer) else { return nil }
        let rowBytes = CVPixelBufferGetBytesPerRow(buffer)
        var metres = [Float](repeating: 0, count: columns * rows)
        for row in 0 ..< rows {
            let pointer = base.advanced(by: row * rowBytes).assumingMemoryBound(to: Float32.self)
            for column in 0 ..< columns { metres[row * columns + column] = pointer[column] }
        }
        width = columns
        height = rows
        values = metres
    }
}

enum FoodDepthImage {
    /// The outline picture (turned upright, see `FoodDepthVisual.pixels`) as an image that can be drawn
    /// over the camera view.
    static func make(from frame: FoodDepthFrame) -> UIImage? {
        make(from: FoodDepthVisual.pixels(depth: frame.values, width: frame.width, height: frame.height))
    }

    static func make(from picture: (width: Int, height: Int, rgba: [UInt8])) -> UIImage? {
        guard picture.width > 0, picture.height > 0, picture.rgba.count >= picture.width * picture.height * 4,
              let provider = CGDataProvider(data: Data(picture.rgba) as CFData) else { return nil }
        let info = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue)
        guard let image = CGImage(width: picture.width, height: picture.height, bitsPerComponent: 8, bitsPerPixel: 32,
                                  bytesPerRow: picture.width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: info,
                                  provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent) else { return nil }
        return UIImage(cgImage: image)
    }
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

final class FoodPhotoCameraModel: NSObject, ObservableObject, AVCapturePhotoCaptureDelegate, AVCaptureDepthDataOutputDelegate {
    enum State: Equatable {
        case starting
        case running
        case denied
        case unavailable
    }

    @Published private(set) var state: State = .starting
    @Published private(set) var hasDepth = false
    @Published private(set) var isCapturing = false
    /// What measures the distance: the LiDAR scanner, another depth camera, or nothing.
    @Published private(set) var depthKind: DepthKind = .none
    /// The live depth picture, drawn over the camera view; nil without a depth camera.
    @Published private(set) var depthImage: UIImage?
    /// The measured distance to what is at the middle of the view, in metres.
    @Published private(set) var centerDistance: Double?

    enum DepthKind: Equatable {
        case none
        case lidar
        case camera
    }

    let session = AVCaptureSession()
    private let output = AVCapturePhotoOutput()
    private let depthOutput = AVCaptureDepthDataOutput()
    private let depthQueue = DispatchQueue(label: "xdrip.foodphoto.depth")
    private var lastDepthFrame: CFTimeInterval = 0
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
        depthQueue.async { [weak self] in
            DispatchQueue.main.async {
                self?.depthImage = nil
                self?.centerDistance = nil
            }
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
        // The live depth picture is only a view of what the sensor measures: when the session cannot have it, the
        // photo is taken without it.
        var live = false
        if depth, session.canAddOutput(depthOutput) {
            session.addOutput(depthOutput)
            depthOutput.isFilteringEnabled = true
            depthOutput.setDelegate(self, callbackQueue: depthQueue)
            depthOutput.connection(with: .depthData)?.isEnabled = true
            live = true
        }
        let kind: DepthKind = !depth ? .none : (camera.deviceType == .builtInLiDARDepthCamera ? .lidar : .camera)
        configured = true
        DispatchQueue.main.async {
            self.hasDepth = depth
            self.depthKind = live ? kind : .none
        }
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
            capture = FoodPhotoCapture(jpeg: jpeg, depth: map, hasDepthHardware: output.isDepthDataDeliveryEnabled, depthPreview: nil)
        }
        DispatchQueue.main.async {
            self.isCapturing = false
            capture?.depthPreview = self.depthImage
            let done = self.completion
            self.completion = nil
            done?(capture)
        }
    }

    // MARK: Live depth

    func depthDataOutput(_ output: AVCaptureDepthDataOutput, didOutput depthData: AVDepthData, timestamp: CMTime, connection: AVCaptureConnection) {
        // About eight pictures a second are enough to follow the hand, and cost little.
        let now = CACurrentMediaTime()
        guard now - lastDepthFrame >= 0.12 else { return }
        lastDepthFrame = now
        guard let frame = FoodDepthFrame(depthData: depthData) else { return }
        let distance = FoodDepthVisual.centerDistance(depth: frame.values, width: frame.width, height: frame.height)
        let image = FoodDepthImage.make(from: frame)
        DispatchQueue.main.async {
            self.depthImage = image
            self.centerDistance = distance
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
    /// Opened from a meal: the foods are added to it, not taken straight to the entry.
    var addsToMeal = false
    let onDone: (MealTotals) -> Void

    struct Review {
        var ingredients: [MealIngredient]
        var photo: UIImage?
        var isMeasured: Bool
        var details: String
    }

    /// The photo, and the depth picture over it, shown while the engines work.
    struct ScanPreview {
        var photo: UIImage
        var depth: UIImage?
    }

    enum Stage {
        case capture
        case analysing(ScanPreview?)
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
            case let .analysing(preview):
                analysingView(preview)
            case let .review(review):
                FoodPickerView(initialMeal: review.ingredients,
                               photo: FoodPickerView.PhotoSource(photo: review.photo, isMeasured: review.isMeasured, details: review.details,
                                                                 retake: { stage = .capture }),
                               addsToMeal: addsToMeal, onDone: onDone)
            case let .failed(problems):
                failedView(problems)
            }
        }
        .alert(ExperimentalTexts.text("foodPhoto.cloudAsk.title", "Send this photo to the cloud?"), isPresented: $asksCloud) {
            Button(ExperimentalTexts.text("foodPhoto.cloudAsk.send", "Send")) { decision.resolve(true) }
            Button(Texts_Common.Cancel, role: .cancel) { decision.resolve(false) }
        } message: {
            Text(String(format: ExperimentalTexts.text("foodPhoto.cloudAsk.message", "The photo, and what you typed about it, go to %@ to be analysed. Nothing else leaves the phone."), cloudDestination))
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
                            if let depth = camera.depthImage {
                                Image(uiImage: depth)
                                    .resizable()
                                    .interpolation(.high)
                                    .scaledToFill()
                                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                                    .clipped()
                                    .allowsHitTesting(false)
                                    .accessibilityHidden(true)
                            }
                        } else {
                            Text(cameraStatusText).foregroundStyle(.white).multilineTextAlignment(.center).padding()
                        }
                        GeometryReader { proxy in
                            Circle()
                                .stroke(style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
                                .foregroundColor(ringColor)
                                .frame(width: 2 * FoodVolumeEstimator.regionRadiusFraction * proxy.size.width,
                                       height: 2 * FoodVolumeEstimator.regionRadiusFraction * proxy.size.width)
                                .position(x: proxy.size.width / 2, y: proxy.size.height / 2)
                        }
                        if camera.state == .running && camera.depthKind != .none {
                            VStack {
                                FoodPhotoDepthBadge(kind: camera.depthKind, distance: camera.centerDistance)
                                Spacer()
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(8)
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
        .onChange(of: pickedPhoto) { _, item in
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

    /// Green when the plate is at a distance that gives a good measurement.
    private var ringColor: Color {
        FoodDepthVisual.guidance(distance: camera.centerDistance) == .good ? .green : .white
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

    private func analysingView(_ preview: ScanPreview?) -> some View {
        VStack(spacing: 16) {
            if let preview = preview {
                FoodPhotoScanView(photo: preview.photo, depth: preview.depth)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .padding(.horizontal)
            } else {
                ProgressView()
            }
            Text(ExperimentalTexts.text("foodPhoto.analysing", "Looking at the photo…")).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// Where the photo would go, named in the question that is asked before it is sent.
    private var cloudDestination: String {
        let defaults = UserDefaults.standard
        let provider = defaults.experimentalFoodPhotoProvider
        return provider == .custom ? FoodPhotoEndpoint.hostName(for: provider, customBase: defaults.experimentalFoodPhotoCustomBase) : provider.displayName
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
        stage = .analysing(UIImage(data: capture.jpeg).map { ScanPreview(photo: $0, depth: capture.depthPreview) })
        let typed = hint
        // The vision model works on the graphics processor, which iOS takes away when the screen locks.
        UIApplication.shared.isIdleTimerDisabled = true
        Task {
            defer { UIApplication.shared.isIdleTimerDisabled = false }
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
                var reasons = [ExperimentalTexts.text("foodPhoto.error.noEngine", "Nothing can analyse the photo. Turn on the on-device model (Apple Intelligence on iOS 26, or a downloaded MLX model) or the cloud fallback in Settings > Experimental features > Food photo.")]
                // Say why the model on the phone cannot be used, when it is switched on.
                let local = FoodPhotoLocalModel.availability()
                if UserDefaults.standard.experimentalFoodPhotoLocal, !local.available, let reason = local.reason {
                    reasons.append(reason)
                }
                stage = .failed(reasons)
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
                    let details = FoodPhotoNotice.details(engine: analysis.engine, measurement: measurement, volumeFailure: volumeFailure,
                                                          hadDepth: capture.depth != nil, meal: meal, problems: analysis.problems)
                    stage = .review(Review(ingredients: meal.ingredients, photo: UIImage(data: capture.jpeg), isMeasured: measurement != nil,
                                           details: details))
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

// MARK: - The camera's depth badge and the analysis picture

/// "LiDAR  42 cm" and a word on the distance, over the camera view.
struct FoodPhotoDepthBadge: View {
    let kind: FoodPhotoCameraModel.DepthKind
    let distance: Double?

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Image(systemName: "dot.radiowaves.left.and.right")
                if kind == .lidar {
                    Text(verbatim: "LiDAR").font(.caption.weight(.semibold))
                } else {
                    Text(ExperimentalTexts.text("foodPhoto.depth.camera", "Depth camera")).font(.caption.weight(.semibold))
                }
                if let distance = distance {
                    Text(String(format: ExperimentalTexts.text("foodPhoto.depth.cm", "%d cm"), Int32((distance * 100).rounded())))
                        .font(.caption.monospacedDigit())
                }
            }
            Text(message).font(.caption2)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.black.opacity(0.55)))
        .accessibilityElement(children: .combine)
    }

    private var message: String {
        switch FoodDepthVisual.guidance(distance: distance) {
        case .unknown: return ExperimentalTexts.text("foodPhoto.depth.point", "Point the phone at the plate")
        case .tooClose: return ExperimentalTexts.text("foodPhoto.depth.tooClose", "Move the phone back")
        case .tooFar: return ExperimentalTexts.text("foodPhoto.depth.tooFar", "Move the phone closer")
        case .good: return ExperimentalTexts.text("foodPhoto.depth.good", "Good distance")
        }
    }
}

/// The photo with the depth picture over it and a light sweeping up and down while the engines work.
struct FoodPhotoScanView: View {
    let photo: UIImage
    let depth: UIImage?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var sweep: CGFloat = 0

    var body: some View {
        Color.black
            .aspectRatio(3.0 / 4.0, contentMode: .fit)
            .overlay {
                ZStack {
                    Image(uiImage: photo).resizable().scaledToFill()
                    if let depth = depth {
                        Image(uiImage: depth).resizable().interpolation(.high).scaledToFill()
                    }
                    GeometryReader { proxy in
                        LinearGradient(colors: [.clear, Color.accentColor.opacity(0.6), .clear], startPoint: .top, endPoint: .bottom)
                            .frame(height: 72)
                            .offset(y: sweep * (proxy.size.height - 72))
                    }
                }
            }
            .clipped()
            .onAppear {
                if reduceMotion {
                    sweep = 0.5
                } else {
                    withAnimation(.easeInOut(duration: 1.5).repeatForever(autoreverses: true)) { sweep = 1 }
                }
            }
            .accessibilityHidden(true)
    }
}

// MARK: - Settings: buttons and boxes

/// The buttons of the settings screen: a full-width rounded button instead of blue text in a row.
struct FoodPhotoButtonStyle: ButtonStyle {
    enum Kind {
        case primary
        case secondary
        case destructive
    }

    let kind: Kind

    func makeBody(configuration: Configuration) -> some View {
        FoodPhotoButtonBody(configuration: configuration, kind: kind)
    }
}

private struct FoodPhotoButtonBody: View {
    let configuration: ButtonStyleConfiguration
    let kind: FoodPhotoButtonStyle.Kind
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        configuration.label
            .font(.body.weight(.semibold))
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity, minHeight: 44)
            .padding(.horizontal, 12)
            .foregroundStyle(foreground)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(fill))
            .opacity(isEnabled ? 1 : 0.45)
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private var foreground: Color {
        switch kind {
        case .primary: return .white
        case .secondary: return .accentColor
        case .destructive: return .red
        }
    }

    private var fill: Color {
        switch kind {
        case .primary: return .accentColor
        case .secondary: return Color.accentColor.opacity(0.12)
        case .destructive: return Color.red.opacity(0.12)
        }
    }
}

/// A coloured note: what is wrong, what is fine, what to know.
struct FoodPhotoCallout: View {
    enum Tone {
        case info
        case success
        case warning
        case error
    }

    let text: String
    let tone: Tone

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: symbol).foregroundStyle(color)
            Text(text)
                .font(.footnote)
                .foregroundStyle(.primary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(color.opacity(0.12)))
    }

    private var symbol: String {
        switch tone {
        case .info: return "info.circle.fill"
        case .success: return "checkmark.circle.fill"
        case .warning: return "exclamationmark.triangle.fill"
        case .error: return "xmark.octagon.fill"
        }
    }

    private var color: Color {
        switch tone {
        case .info: return .accentColor
        case .success: return .green
        case .warning: return .orange
        case .error: return .red
        }
    }
}

extension View {
    /// A row of a settings section that holds only rows like it (the model cards, the download controls): no
    /// background and no lines, so each is drawn by itself. Never mix such rows with ordinary ones in one section: the
    /// form draws one rounded card per run of ordinary rows, and a clear row in the middle cuts the card in pieces.
    func foodPhotoPlainRow() -> some View {
        listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
    }

    /// A button or a note inside an ordinary card of the form: it keeps the card's background, so the card stays whole.
    func foodPhotoInnerRow() -> some View {
        listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
    }
}

enum FoodPhotoSizeText {
    static func file(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: max(0, bytes), countStyle: .file)
    }

    static func memory(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: max(0, bytes), countStyle: .memory)
    }
}

/// One model of the catalog: its name, what it costs in storage and memory, and whether it is on the phone.
private struct FoodPhotoModelCard: View {
    let info: FoodPhotoMLXModelInfo
    let isSelected: Bool
    let isReady: Bool
    /// 0...1 while this model is being downloaded, nil otherwise.
    let progress: Double?
    /// What the app may still allocate; 0 when unknown.
    let availableBytes: Int64
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Text(verbatim: info.name).font(.headline).foregroundStyle(.primary)
                    if info.isRecommended {
                        Text(ExperimentalTexts.text("foodPhoto.mlx.recommended", "Recommended"))
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(Capsule().fill(Color.accentColor.opacity(0.15)))
                            .foregroundStyle(Color.accentColor)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                }
                Text(String(format: ExperimentalTexts.text("foodPhoto.mlx.card.size", "%@ to download, needs about %@ of free memory"),
                            FoodPhotoSizeText.file(info.weightsBytes), FoodPhotoSizeText.memory(info.requiredMemoryBytes)))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if let warning = warning {
                    Text(warning).font(.footnote).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                }
                statusLine
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color(.secondarySystemGroupedBackground)))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(isSelected ? Color.accentColor : Color.clear, lineWidth: 2))
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var warning: String? {
        guard availableBytes > 0, info.requiredMemoryBytes > availableBytes else { return nil }
        return String(format: ExperimentalTexts.text("foodPhoto.mlx.card.tooBig", "May not fit: the app can use about %@ of memory now"),
                      FoodPhotoSizeText.memory(availableBytes))
    }

    @ViewBuilder
    private var statusLine: some View {
        if isReady {
            Label(ExperimentalTexts.text("foodPhoto.mlx.card.ready", "Downloaded"), systemImage: "checkmark.circle.fill")
                .font(.footnote.weight(.medium))
                .foregroundStyle(.green)
        } else if let progress = progress {
            Label(String(format: ExperimentalTexts.text("foodPhoto.mlx.card.downloading", "Downloading, %d %%"), Int32((progress * 100).rounded())),
                  systemImage: "arrow.down.circle")
                .font(.footnote.weight(.medium))
                .foregroundStyle(Color.accentColor)
        } else {
            Text(ExperimentalTexts.text("foodPhoto.mlx.notDownloaded", "Not downloaded"))
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }
}

// MARK: - Settings

/// Starts, stops and watches the download of the model chosen on the settings screen. The download itself belongs
/// to the system (`FoodPhotoModelDownloader`); this reads its state about once a second while the screen is open.
@MainActor
final class FoodPhotoMLXDownloadModel: ObservableObject {
    @Published private(set) var status = FoodPhotoModelDownloadStatus()
    /// What went wrong when the download could not be started.
    @Published var message: String?

    private var modelId = ""
    private var watcher: Task<Void, Never>?

    func watch(_ modelId: String) {
        self.modelId = modelId
        message = nil
        status = FoodPhotoModelDownloadStatus()
        watcher?.cancel()
        watcher = Task { [weak self] in
            while !Task.isCancelled {
                guard let model = self else { return }
                let current = await FoodPhotoModelDownloader.shared.status(modelId: model.modelId)
                // Only a change is published: `@Published` announces every assignment, even of an equal value, and the screen that
                // observes this object would be redrawn every second while nothing happens (an open menu on it flickered).
                if current != model.status { model.status = current }
                // The phone stays awake while the files come in; the system goes on without us, but this is the sure way.
                UIApplication.shared.isIdleTimerDisabled = current.phase == .downloading || current.phase == .preparing
                try? await Task.sleep(nanoseconds: 1_000_000_000)
            }
        }
    }

    func stopWatching() {
        watcher?.cancel()
        watcher = nil
        UIApplication.shared.isIdleTimerDisabled = false
    }

    func start() {
        let id = modelId
        let cellular = UserDefaults.standard.experimentalFoodPhotoMLXCellular
        message = nil
        status = FoodPhotoModelDownloadStatus(phase: .preparing, receivedBytes: status.receivedBytes, totalBytes: status.totalBytes)
        Task {
            do {
                try await FoodPhotoModelDownloader.shared.start(modelId: id, allowsCellular: cellular)
            } catch {
                message = error.localizedDescription
            }
            if id == modelId { status = await FoodPhotoModelDownloader.shared.status(modelId: id) }
        }
    }

    func stop() {
        let id = modelId
        Task {
            await FoodPhotoModelDownloader.shared.cancel(modelId: id)
            if id == modelId { status = await FoodPhotoModelDownloader.shared.status(modelId: id) }
        }
    }

    func remove() {
        let id = modelId
        Task {
            do {
                try await FoodPhotoMLXSupport.removeDownload(modelId: id)
                message = nil
            } catch {
                message = error.localizedDescription
            }
            if id == modelId { status = await FoodPhotoModelDownloader.shared.status(modelId: id) }
        }
    }
}

// MARK: - The list of a service's models

/// The last list read from each service, so that the screen shows something at once while it reads the new one.
enum FoodPhotoCloudModelCache {
    static var models: [String: [FoodPhotoCloudModel]] = [:]
}

/// The models of the chosen service, read from the service each time this screen opens (OpenRouter's list needs no
/// key; the other services need the saved key). Free models come first, then the rest, each in alphabetical order; the
/// list can be searched.
struct FoodPhotoCloudModelPicker: View {
    let provider: FoodPhotoProvider
    let customBase: String
    let selected: String
    let onSelect: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var models: [FoodPhotoCloudModel] = []
    @State private var loading = false
    @State private var message: String?
    @State private var search = ""
    @State private var showsTextOnly = false

    var body: some View {
        List {
            if loading {
                Section {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text(ExperimentalTexts.text("foodPhoto.picker.loading", "Reading the list from the service…")).foregroundStyle(.secondary)
                    }
                    .foodPhotoPlainRow()
                }
            }
            if let message = message {
                Section {
                    FoodPhotoCallout(text: message, tone: .info).foodPhotoPlainRow()
                }
            }
            if hasTextOnlyModels {
                Section(footer: Text(ExperimentalTexts.text("foodPhoto.picker.textOnly.note", "A model that cannot read photos cannot estimate a meal from one."))) {
                    Toggle(ExperimentalTexts.text("foodPhoto.picker.textOnly", "Also show models that cannot read photos"), isOn: $showsTextOnly)
                }
            }
            if !freeModels.isEmpty {
                Section(header: Text(ExperimentalTexts.text("foodPhoto.picker.free", "Free"))) {
                    ForEach(freeModels) { model in row(model) }
                }
            }
            if !paidModels.isEmpty {
                Section(header: Text(freeModels.isEmpty ? ExperimentalTexts.text("foodPhoto.picker.models", "Models") : ExperimentalTexts.text("foodPhoto.picker.paid", "Paid"))) {
                    ForEach(paidModels) { model in row(model) }
                }
            }
            if shown.isEmpty && !loading {
                Section {
                    Text(ExperimentalTexts.text("foodPhoto.picker.empty", "No model matches.")).foregroundStyle(.secondary)
                }
            }
        }
        .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always))
        .textInputAutocapitalization(.never)
        .navigationTitle(provider.displayName)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Button {
                    Task { await refresh() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .disabled(loading)
                .accessibilityLabel(ExperimentalTexts.text("foodPhoto.picker.reload", "Reload the list"))
            }
        }
        .task { await refresh() }
    }

    /// Models the list says cannot read photos are hidden unless the person asks for them.
    private var hasTextOnlyModels: Bool {
        models.contains { $0.seesPhotos == false }
    }

    private var shown: [FoodPhotoCloudModel] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return models.filter { model in
            if model.seesPhotos == false && !showsTextOnly { return false }
            return query.isEmpty || model.id.lowercased().contains(query) || model.name.lowercased().contains(query)
        }
    }

    private var freeModels: [FoodPhotoCloudModel] { shown.filter { $0.isFree } }
    private var paidModels: [FoodPhotoCloudModel] { shown.filter { !$0.isFree } }

    private func row(_ model: FoodPhotoCloudModel) -> some View {
        Button {
            onSelect(model.id)
            dismiss()
        } label: {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: model.name).foregroundStyle(.primary)
                    if model.name != model.id {
                        Text(verbatim: model.id).font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 0)
                if model.isFree {
                    Text(ExperimentalTexts.text("foodPhoto.picker.freeBadge", "Free"))
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(Color.green.opacity(0.18)))
                        .foregroundStyle(Color.green)
                }
                if model.id == selected {
                    Image(systemName: "checkmark").foregroundStyle(Color.accentColor)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(model.id == selected ? .isSelected : [])
    }

    private var suggestions: [FoodPhotoCloudModel] {
        provider.suggestedModels.map { FoodPhotoCloudModel(id: $0, name: $0, isFree: false, seesPhotos: nil) }
    }

    /// Reads the list again; what the last read found stays on the screen until the new list arrives.
    @MainActor
    private func refresh() async {
        if models.isEmpty, provider != .custom { models = FoodPhotoCloudModelCache.models[provider.rawValue] ?? [] }
        let key = FoodPhotoServices.keyStore(for: provider).apiKey()
        if provider.listNeedsKey && key == nil {
            message = provider.usesSignIn
                ? ExperimentalTexts.text("foodPhoto.chatGPT.pickerNeedSignIn", "Sign in with ChatGPT first: the list is read with your account. Until then only the suggested name is shown.")
                : ExperimentalTexts.text("foodPhoto.picker.needKey", "Save the API key first: the list is read from the service with it. Until then only the suggested names are shown.")
            if models.isEmpty { models = suggestions }
            return
        }
        loading = true
        message = nil
        do {
            let list = try await FoodPhotoCloudEngine.loadModelEntries(provider: provider, apiKey: key, customBase: customBase)
            if list.isEmpty {
                message = ExperimentalTexts.text("foodPhoto.cloud.modelsNone", "The service listed no models that can read photos.")
                if models.isEmpty { models = suggestions }
            } else {
                models = list
                if provider != .custom { FoodPhotoCloudModelCache.models[provider.rawValue] = list }
            }
        } catch {
            message = error.localizedDescription
            if models.isEmpty { models = suggestions }
        }
        loading = false
    }
}

struct FoodPhotoSettingsView: View {
    @State private var enabled = UserDefaults.standard.experimentalFoodPhotoEnabled
    @State private var useLocal = UserDefaults.standard.experimentalFoodPhotoLocal
    /// Changed to read Apple's availability again (the system does not announce when its model becomes ready).
    @State private var statusToken = 0
    @State private var localEngine = UserDefaults.standard.experimentalFoodPhotoLocalEngine
    @State private var mlxModel = UserDefaults.standard.experimentalFoodPhotoMLXModel
    @State private var customModel = FoodPhotoSettingsView.customModelText(UserDefaults.standard.experimentalFoodPhotoMLXModel)
    @State private var allowsCellular = UserDefaults.standard.experimentalFoodPhotoMLXCellular
    @State private var asksAboutDownload = false
    @State private var availableMemory: Int64 = 0
    @StateObject private var download = FoodPhotoMLXDownloadModel()
    @Environment(\.scenePhase) private var scenePhase

    /// The text of the "other model" field: the chosen id when it is not one of the catalog's.
    private static func customModelText(_ id: String) -> String {
        FoodPhotoMLXCatalog.info(for: id) == nil ? id : ""
    }

    var body: some View {
        Form {
            enableSection
            localSection
            if localEngine == .mlx {
                mlxModelsSection
                mlxDownloadSection
                mlxCellularSection
            }
            FoodPhotoCloudSettingsSections()
        }
        .navigationTitle(ExperimentalTexts.text("foodPhoto.title", "Food photo"))
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            availableMemory = FoodPhotoMemory.availableBytes()
            download.watch(mlxModel)
        }
        .onDisappear { download.stopWatching() }
        .onChange(of: scenePhase) { _, phase in
            // Back from the iPhone's Settings: Apple's model may be ready now.
            if phase == .active {
                statusToken += 1
                availableMemory = FoodPhotoMemory.availableBytes()
            }
        }
        .alert(ExperimentalTexts.text("foodPhoto.mlx.confirm.title", "Download the model?"), isPresented: $asksAboutDownload) {
            Button(ExperimentalTexts.text("foodPhoto.mlx.confirm.download", "Download")) { download.start() }
            Button(Texts_Common.Cancel, role: .cancel) {}
        } message: {
            Text(String(format: ExperimentalTexts.text("foodPhoto.mlx.confirm.message", "The files come from Hugging Face (huggingface.co) and take about %@ of space. Wi-Fi is used unless you allow mobile data below. The download goes on with the screen locked. No photo is sent."),
                        FoodPhotoSizeText.file(selectedWeights)))
        }
    }

    // MARK: Sections

    private var enableSection: some View {
        Section(footer: Text(ExperimentalTexts.text("foodPhoto.footer.main", "Adds an \"Estimate from a photo\" button to the carb entry. The result is only an estimate, often 20 to 30 % off or more, and it always opens in the meal editor so that you check every amount before it is used."))) {
            Toggle(ExperimentalTexts.text("foodPhoto.enable", "Estimate carbs from a photo"), isOn: Binding(
                get: { enabled },
                set: { value in
                    enabled = value
                    UserDefaults.standard.experimentalFoodPhotoEnabled = value
                }))
        }
    }

    private var localSection: some View {
        Section(header: Text(ExperimentalTexts.text("foodPhoto.local.header", "On this phone")),
                footer: Text(ExperimentalTexts.text("foodPhoto.local.footer", "The volume comes from the depth camera (LiDAR on Pro iPhones). Apple Intelligence names the foods from what the phone's image classifier recognises in the photo, so it cannot see the photo itself. A vision model is shown the photo itself. If Apple Intelligence cannot answer and the vision model is downloaded, the vision model is used. Nothing leaves the phone."))) {
            Toggle(ExperimentalTexts.text("foodPhoto.local.toggle", "Use the on-device model"), isOn: Binding(
                get: { useLocal },
                set: { value in
                    useLocal = value
                    UserDefaults.standard.experimentalFoodPhotoLocal = value
                }))
            Picker(selection: Binding(
                get: { localEngine },
                set: { value in
                    localEngine = value
                    UserDefaults.standard.experimentalFoodPhotoLocalEngine = value
                })) {
                Text(ExperimentalTexts.text("foodPhoto.engine.apple", "Apple Intelligence")).tag(FoodPhotoLocalEngineChoice.apple)
                Text(ExperimentalTexts.text("foodPhoto.engine.mlx", "Vision model")).tag(FoodPhotoLocalEngineChoice.mlx)
            } label: {
                Text(ExperimentalTexts.text("foodPhoto.engine", "Model on this phone"))
            }
            .pickerStyle(.segmented)
            Group {
                localStatusRows
            }
            .id(statusToken)
        }
    }

    /// What the chosen model can do now; when it is Apple's and it cannot answer, how to check again or move to the
    /// vision model. Ordinary rows of the card above (see `foodPhotoInnerRow`).
    @ViewBuilder
    private var localStatusRows: some View {
        let availability = FoodPhotoLocalModel.availability()
        let appleOff = localEngine == .apple && !FoodPhotoLocalModel.appleAvailability().available
        if appleOff && availability.available {
            FoodPhotoCallout(text: ExperimentalTexts.text("foodPhoto.local.fallback", "Apple Intelligence cannot answer now, so the downloaded vision model is used."), tone: .info)
                .foodPhotoInnerRow()
        } else if availability.available {
            FoodPhotoCallout(text: ExperimentalTexts.text("foodPhoto.local.ready", "Ready"), tone: .success)
                .foodPhotoInnerRow()
        } else {
            FoodPhotoCallout(text: availability.reason ?? ExperimentalTexts.text("foodPhoto.local.notAvailable", "Not available"), tone: .warning)
                .foodPhotoInnerRow()
        }
        if appleOff {
            Button(ExperimentalTexts.text("foodPhoto.local.checkAgain", "Check again")) { statusToken += 1 }
                .buttonStyle(FoodPhotoButtonStyle(kind: .secondary))
                .foodPhotoInnerRow()
            if !availability.available {
                Button(ExperimentalTexts.text("foodPhoto.local.useVision", "Use the vision model instead")) {
                    localEngine = .mlx
                    UserDefaults.standard.experimentalFoodPhotoLocalEngine = .mlx
                }
                .buttonStyle(FoodPhotoButtonStyle(kind: .primary))
                .foodPhotoInnerRow()
            }
        }
    }

    private var mlxModelsSection: some View {
        Section(header: Text(ExperimentalTexts.text("foodPhoto.mlx.header", "Vision model")),
                footer: Text(ExperimentalTexts.text("foodPhoto.mlx.footer", "A vision-language model that runs on this phone and is shown the photo itself, so it can tell dishes apart better than the classifier labels. The files are downloaded once from Hugging Face (huggingface.co); analysing a photo then makes no network request. Choose a model that fits the memory of your phone: iOS ends an app that uses more than it is allowed, so a model that would not fit is refused instead of loaded. A smaller model gives rougher answers."))) {
            if availableMemory > 0 {
                Text(String(format: ExperimentalTexts.text("foodPhoto.mlx.memoryNow", "This iPhone lets the app use about %@ of memory right now."), FoodPhotoSizeText.memory(availableMemory)))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .foodPhotoPlainRow()
            }
            ForEach(FoodPhotoMLXCatalog.models) { info in
                FoodPhotoModelCard(info: info, isSelected: info.id == mlxModel, isReady: FoodPhotoMLXSupport.hasDownloadedFiles(modelId: info.id),
                                   progress: info.id == mlxModel && download.status.phase == .downloading ? download.status.fraction : nil,
                                   availableBytes: availableMemory) {
                    choose(info.id)
                }
                .foodPhotoPlainRow()
            }
            VStack(alignment: .leading, spacing: 6) {
                TextField(ExperimentalTexts.text("foodPhoto.mlx.idField", "Hugging Face model id (owner/name)"), text: $customModel)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .padding(10)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color(.secondarySystemGroupedBackground)))
                    .onChange(of: customModel) { _, value in
                        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !trimmed.isEmpty { choose(trimmed, keepsCustomText: true) }
                    }
                Text(ExperimentalTexts.text("foodPhoto.mlx.other.note", "Another MLX vision model from Hugging Face. It is asked for a plain list of foods."))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .foodPhotoPlainRow()
        }
    }

    /// Only rows without a background (see `foodPhotoPlainRow`), so that no card is cut.
    private var mlxDownloadSection: some View {
        Section {
            downloadControls
        }
    }

    private var mlxCellularSection: some View {
        Section {
            Toggle(ExperimentalTexts.text("foodPhoto.mlx.cellular", "Download over mobile data too"), isOn: Binding(
                get: { allowsCellular },
                set: { value in
                    allowsCellular = value
                    UserDefaults.standard.experimentalFoodPhotoMLXCellular = value
                }))
        }
    }

    /// What can be done with the chosen model right now: download it, watch the download, delete it.
    @ViewBuilder
    private var downloadControls: some View {
        let status = download.status
        let isReady = status.phase == .ready || FoodPhotoMLXSupport.hasDownloadedFiles(modelId: mlxModel)
        if let message = download.message {
            FoodPhotoCallout(text: message, tone: .error).foodPhotoPlainRow()
        }
        if !FoodPhotoMLXSupport.isLinked {
            FoodPhotoCallout(text: ExperimentalTexts.text("foodPhoto.mlx.notBuilt", "This build has no MLX support"), tone: .warning).foodPhotoPlainRow()
        } else if isReady {
            FoodPhotoCallout(text: ExperimentalTexts.text("foodPhoto.mlx.readyNote", "Ready: the model works from the files on this phone."), tone: .success).foodPhotoPlainRow()
            Button(ExperimentalTexts.text("foodPhoto.mlx.remove", "Delete the downloaded model"), role: .destructive) { download.remove() }
                .buttonStyle(FoodPhotoButtonStyle(kind: .destructive))
                .foodPhotoPlainRow()
        } else {
            switch status.phase {
            case .preparing:
                HStack(spacing: 10) {
                    ProgressView()
                    Text(ExperimentalTexts.text("foodPhoto.mlx.preparing", "Reading the list of files…")).foregroundStyle(.secondary)
                }
                .foodPhotoPlainRow()
            case .downloading:
                VStack(alignment: .leading, spacing: 8) {
                    ProgressView(value: status.fraction)
                    Text(String(format: ExperimentalTexts.text("foodPhoto.mlx.progress", "%@ of %@ (%d %%)"), FoodPhotoSizeText.file(status.receivedBytes),
                                FoodPhotoSizeText.file(status.totalBytes), Int32((status.fraction * 100).rounded())))
                        .font(.footnote.monospacedDigit())
                    Text(ExperimentalTexts.text("foodPhoto.mlx.keepOn", "The download goes on while the screen is locked."))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                .foodPhotoPlainRow()
                Button(ExperimentalTexts.text("foodPhoto.mlx.stop", "Stop")) { download.stop() }
                    .buttonStyle(FoodPhotoButtonStyle(kind: .secondary))
                    .foodPhotoPlainRow()
            case let .failed(reason):
                FoodPhotoCallout(text: String(format: ExperimentalTexts.text("foodPhoto.mlx.error.stopped", "The download stopped: %@"), reason), tone: .error).foodPhotoPlainRow()
                downloadButton(status).foodPhotoPlainRow()
            case .idle, .ready:
                downloadButton(status).foodPhotoPlainRow()
            }
        }
    }

    private func downloadButton(_ status: FoodPhotoModelDownloadStatus) -> some View {
        let left = max(0, (status.totalBytes > 0 ? status.totalBytes : selectedWeights) - status.receivedBytes)
        let title = status.receivedBytes > 0
            ? String(format: ExperimentalTexts.text("foodPhoto.mlx.action.resume", "Continue the download (%@ left)"), FoodPhotoSizeText.file(left))
            : String(format: ExperimentalTexts.text("foodPhoto.mlx.action.download", "Download (%@)"), FoodPhotoSizeText.file(left))
        return Button(title) { asksAboutDownload = true }
            .buttonStyle(FoodPhotoButtonStyle(kind: .primary))
    }

    // MARK: Actions

    private var selectedWeights: Int64 {
        FoodPhotoMLXCatalog.weightsBytes(for: mlxModel) ?? 0
    }

    private func choose(_ id: String, keepsCustomText: Bool = false) {
        guard id != mlxModel else { return }
        mlxModel = id
        if !keepsCustomText { customModel = FoodPhotoSettingsView.customModelText(id) }
        UserDefaults.standard.experimentalFoodPhotoMLXModel = id
        download.watch(id)
    }
}

// MARK: - Cloud service rows

/// The cloud service rows of the settings screen ("Service" menu, key or sign-in, model). A view of its own, with its own
/// state and no input, on purpose: `FoodPhotoSettingsView` is redrawn by everything that changes around it (the
/// vision model's download progress, Apple's status after a return from Settings), and a menu picker whose view is
/// redrawn while the menu is open flickers or closes. With no input to compare, SwiftUI leaves this view alone when
/// the screen around it is redrawn, so the open "Service" menu stays still.
private struct FoodPhotoCloudSettingsSections: View {
    @State private var useCloud = UserDefaults.standard.experimentalFoodPhotoCloud
    @State private var provider = UserDefaults.standard.experimentalFoodPhotoProvider
    @State private var model = UserDefaults.standard.foodPhotoModel(for: UserDefaults.standard.experimentalFoodPhotoProvider)
    @State private var customBase = UserDefaults.standard.experimentalFoodPhotoCustomBase
    @State private var newKey = ""
    @State private var hasKey = FoodPhotoServices.keyStore(for: UserDefaults.standard.experimentalFoodPhotoProvider).apiKey() != nil
    @State private var keyFailed = false
    @State private var asksAboutCloud = false

    var body: some View {
        cloudSection
        cloudModelSection
    }

    private var cloudSection: some View {
        Section(header: Text(ExperimentalTexts.text("foodPhoto.cloud.header", "Cloud model (optional)"))) {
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
            .alert(ExperimentalTexts.text("foodPhoto.cloud.confirm.title", "Allow the cloud fallback?"), isPresented: $asksAboutCloud) {
                Button(ExperimentalTexts.text("foodPhoto.cloud.confirm.enable", "Allow")) {
                    useCloud = true
                    UserDefaults.standard.experimentalFoodPhotoCloud = true
                }
                Button(Texts_Common.Cancel, role: .cancel) {}
            } message: {
                Text(String(format: ExperimentalTexts.text("foodPhoto.cloud.confirm.message", "When the on-device model cannot answer, the app can offer to send the photo to %@. You are asked again for every photo."),
                            provider.displayName))
            }
            Picker(ExperimentalTexts.text("foodPhoto.provider", "Service"), selection: Binding(
                get: { provider },
                set: { value in selectProvider(value) })) {
                ForEach(FoodPhotoProvider.allCases, id: \.self) { item in
                    Text(item.menuTitle).tag(item)
                }
            }
            .pickerStyle(.menu)
            if provider == .custom {
                VStack(alignment: .leading, spacing: 6) {
                    TextField("https://example.com/v1", text: $customBase)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                        .onChange(of: customBase) { _, value in
                            UserDefaults.standard.experimentalFoodPhotoCustomBase = value
                        }
                    Text(ExperimentalTexts.text("foodPhoto.cloud.base.note", "The address of an OpenAI-compatible service, up to /v1. Only https addresses are accepted."))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    if !customBase.trimmingCharacters(in: .whitespaces).isEmpty, FoodPhotoEndpoint.baseURL(from: customBase) == nil {
                        FoodPhotoCallout(text: FoodPhotoEngineError.invalidEndpoint.localizedDescription, tone: .error)
                    }
                }
                .foodPhotoInnerRow()
            }
            if provider.usesSignIn {
                FoodPhotoChatGPTCard(signedIn: $hasKey)
            } else {
                keyRows
            }
        }
    }

    @ViewBuilder
    private var keyRows: some View {
        LabeledContent(ExperimentalTexts.text("foodPhoto.cloud.keyStatus", "API key"),
                       value: hasKey ? ExperimentalTexts.text("foodPhoto.cloud.keySaved", "Saved") : ExperimentalTexts.text("foodPhoto.cloud.keyMissing", "Not saved"))
        SecureField(String(format: ExperimentalTexts.text("foodPhoto.cloud.keyField", "Paste the %@ API key"), provider.displayName), text: $newKey)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
        Button(ExperimentalTexts.text("foodPhoto.cloud.saveKey", "Save key")) {
            if FoodPhotoServices.keyStore(for: provider).save(apiKey: newKey) {
                hasKey = true
                keyFailed = false
                newKey = ""
            } else {
                keyFailed = true
            }
        }
        .buttonStyle(FoodPhotoButtonStyle(kind: .primary))
        .disabled(newKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        .foodPhotoInnerRow()
        if keyFailed {
            FoodPhotoCallout(text: ExperimentalTexts.text("foodPhoto.cloud.keyFailed", "The key could not be saved."), tone: .error).foodPhotoInnerRow()
        }
        if hasKey {
            Button(ExperimentalTexts.text("foodPhoto.cloud.removeKey", "Remove key"), role: .destructive) {
                FoodPhotoServices.keyStore(for: provider).deleteKey()
                hasKey = false
            }
            .buttonStyle(FoodPhotoButtonStyle(kind: .destructive))
            .foodPhotoInnerRow()
        }
    }

    /// The model: its name, and the list of the service's models (read from the service each time it is opened).
    private var cloudModelSection: some View {
        Section(footer: VStack(alignment: .leading, spacing: 10) {
            Text(ExperimentalTexts.text("foodPhoto.cloud.modelNote", "The suggested names may be out of date, because services rename their models. Open the list to read the current models from the service, or type a name."))
            if provider.usesSignIn {
                Text(ExperimentalTexts.text("foodPhoto.chatGPT.footer", "Used only when the on-device model cannot answer. It sends the photo itself to OpenAI, using your ChatGPT Plus or Pro plan, after you confirm each photo. A photo of a meal can show more than the meal. The sign-in is kept in the Keychain of this phone and is not part of backups. The usage counts towards your plan's limit; no API key and no per-photo charge are involved."))
            } else {
                Text(ExperimentalTexts.text("foodPhoto.cloud.footer", "Used only when the on-device model cannot answer. It sends the photo itself to the service you choose, with your own API key, after you confirm each photo. A photo of a meal can show more than the meal. Each service has its own key, kept in the Keychain of this phone and not part of backups. The service bills the usage to your account."))
            }
        }) {
            TextField(provider.defaultModel.isEmpty ? ExperimentalTexts.text("foodPhoto.cloud.model", "Model name") : provider.defaultModel, text: $model)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .onChange(of: model) { _, value in
                    // The provider's default is not stored, so that a better default of a later version still reaches the person.
                    UserDefaults.standard.setFoodPhotoModel(value == provider.defaultModel ? "" : value, for: provider)
                }
            NavigationLink {
                FoodPhotoCloudModelPicker(provider: provider, customBase: customBase, selected: model) { id in
                    chooseCloudModel(id)
                }
            } label: {
                Text(ExperimentalTexts.text("foodPhoto.cloud.chooseModel", "Choose from the list of models"))
            }
        }
    }

    // MARK: Actions

    private func selectProvider(_ value: FoodPhotoProvider) {
        provider = value
        UserDefaults.standard.experimentalFoodPhotoProvider = value
        model = UserDefaults.standard.foodPhotoModel(for: value)
        hasKey = FoodPhotoServices.keyStore(for: value).apiKey() != nil
        newKey = ""
        keyFailed = false
    }

    private func chooseCloudModel(_ id: String) {
        model = id
        UserDefaults.standard.setFoodPhotoModel(id == provider.defaultModel ? "" : id, for: provider)
    }
}
