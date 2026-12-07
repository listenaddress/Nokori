//
//  CameraSessionController.swift
//  Nokori
//

import AVFoundation
import Combine
import Foundation

@MainActor
final class CameraSessionController: NSObject, ObservableObject {
    @Published private(set) var isAuthorized = false
    @Published private(set) var isConfigured = false
    @Published private(set) var isSessionRunning = false
    @Published private(set) var zoomFactor: CGFloat = 1
    @Published private(set) var maximumZoomFactor: CGFloat = 1
    @Published var errorMessage: String?
    @Published var noticeMessage: String?

    var canCapture: Bool {
        isAuthorized && isConfigured && isSessionRunning
    }

    let session: AVCaptureSession

    private let engine: CameraSessionEngine
    private var wantsSessionRunning = false

    override init() {
        let engine = CameraSessionEngine()
        self.engine = engine
        self.session = engine.session
        super.init()

        engine.setEventHandler { [weak self] event in
            Task { @MainActor [weak self] in
                self?.handle(event)
            }
        }
    }

    /// Kept as the single entry point for older call sites.
    func requestAccessAndConfigureIfNeeded() {
        startSession()
    }

    func startSession() {
        wantsSessionRunning = true

        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            isAuthorized = true
            errorMessage = nil
            engine.start()

        case .notDetermined:
            isAuthorized = false
            errorMessage = nil
            AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.isAuthorized = granted
                    guard granted else {
                        self.errorMessage = "Camera access is required to take photos."
                        self.isConfigured = false
                        self.isSessionRunning = false
                        return
                    }

                    self.errorMessage = nil
                    if self.wantsSessionRunning {
                        self.engine.start()
                    }
                }
            }

        default:
            isAuthorized = false
            isConfigured = false
            isSessionRunning = false
            errorMessage = "Camera access is off. You can enable it in Settings."
            engine.stop()
        }
    }

    func stopSession() {
        wantsSessionRunning = false
        isSessionRunning = false
        engine.stop()
    }

    func capturePhoto(
        completion: @escaping @MainActor (Result<Data, Error>) -> Void
    ) {
        guard canCapture else {
            completion(.failure(CameraCaptureError.sessionNotReady))
            return
        }

        engine.capturePhoto { result in
            Task { @MainActor in
                completion(result.mapError { $0 as Error })
            }
        }
    }

    func setZoomFactor(_ requestedFactor: CGFloat) {
        engine.setZoomFactor(requestedFactor)
    }

    func cycleZoom() {
        let preferredStops: [CGFloat] = [1, 2, 3]
        let supportedStops = preferredStops.filter { $0 <= maximumZoomFactor + 0.01 }
        guard !supportedStops.isEmpty else { return }

        let nextStop = supportedStops.first(where: { $0 > zoomFactor + 0.05 }) ?? supportedStops[0]
        setZoomFactor(nextStop)
    }

    func zoomIn(step: CGFloat = 0.5) {
        setZoomFactor(zoomFactor + step)
    }

    func zoomOut(step: CGFloat = 0.5) {
        setZoomFactor(zoomFactor - step)
    }

    func focus(at devicePoint: CGPoint) {
        engine.focus(at: devicePoint)
    }

    func setPhotoRotationAngle(_ angle: CGFloat) {
        engine.setPhotoRotationAngle(angle)
    }

    func consumeNoticeMessage() -> String? {
        defer { noticeMessage = nil }
        return noticeMessage
    }

    private func handle(_ event: CameraSessionEngine.Event) {
        switch event {
        case .configurationBegan:
            isConfigured = false
            isSessionRunning = false
        case .configured(let maximumZoom):
            isConfigured = true
            maximumZoomFactor = maximumZoom
            errorMessage = nil
        case .running(let isRunning):
            if isRunning && wantsSessionRunning && isAuthorized {
                isConfigured = true
                errorMessage = nil
            }
            isSessionRunning = wantsSessionRunning && isRunning
        case .zoomChanged(let zoom):
            zoomFactor = zoom
        case .failed(let message):
            isConfigured = false
            isSessionRunning = false
            errorMessage = message
        case .notice(let message):
            noticeMessage = message
        }
    }
}

nonisolated final class CameraSessionEngine: @unchecked Sendable {
    nonisolated enum Event: Sendable {
        case configurationBegan
        case configured(maximumZoom: CGFloat)
        case running(Bool)
        case zoomChanged(CGFloat)
        case failed(String)
        case notice(String)
    }

    private enum ConfigurationState {
        case unconfigured
        case configuring
        case configured
    }

    let session = AVCaptureSession()

    private let photoOutput = AVCapturePhotoOutput()
    private let queue = DispatchQueue(label: "nokori.camera.session", qos: .userInitiated)
    private var configurationState: ConfigurationState = .unconfigured
    private var wantsRunningSession = false
    private var activeVideoDevice: AVCaptureDevice?
    private var desiredPhotoRotationAngle: CGFloat?
    private var captureDelegates: [Int64: PhotoCaptureDelegate] = [:]
    private var eventHandler: (@Sendable (Event) -> Void)?
    private var notificationObservers: [NSObjectProtocol] = []

    init() {
        installSessionObservers()
    }

    deinit {
        for observer in notificationObservers {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    func setEventHandler(_ handler: (@Sendable (Event) -> Void)?) {
        queue.async { [weak self] in
            self?.eventHandler = handler
        }
    }

    func start() {
        queue.async { [weak self] in
            guard let self else { return }
            self.wantsRunningSession = true
            self.reconcileSession()
        }
    }

    func stop() {
        queue.async { [weak self] in
            guard let self else { return }
            self.wantsRunningSession = false
            self.updateRunningState()
        }
    }

    func capturePhoto(
        completion: @escaping @Sendable (Result<Data, CameraCaptureError>) -> Void
    ) {
        queue.async { [weak self] in
            guard let self else {
                completion(.failure(.cameraUnavailable))
                return
            }

            guard self.configurationState == .configured,
                  self.session.isRunning,
                  let connection = self.photoOutput.connection(with: .video),
                  connection.isEnabled else {
                completion(.failure(.sessionNotReady))
                return
            }

            let settings = AVCapturePhotoSettings()
            settings.flashMode = .off
            if self.photoOutput.isShutterSoundSuppressionSupported {
                settings.isShutterSoundSuppressionEnabled = true
            }
            settings.photoQualityPrioritization = .quality

            let delegate = PhotoCaptureDelegate(uniqueID: settings.uniqueID) { [weak self] result, uniqueID in
                guard let self else {
                    completion(result)
                    return
                }
                self.queue.async {
                    self.captureDelegates.removeValue(forKey: uniqueID)
                    completion(result)
                }
            }

            self.captureDelegates[settings.uniqueID] = delegate
            self.photoOutput.capturePhoto(with: settings, delegate: delegate)
        }
    }

    func setZoomFactor(_ requestedFactor: CGFloat) {
        queue.async { [weak self] in
            guard let self, let device = self.activeVideoDevice else { return }

            let minimum = max(1, device.minAvailableVideoZoomFactor)
            let maximum = min(device.maxAvailableVideoZoomFactor, 8)
            let clampedZoom = max(minimum, min(requestedFactor, maximum))

            do {
                try device.lockForConfiguration()
                device.videoZoomFactor = clampedZoom
                device.unlockForConfiguration()
                self.emit(.zoomChanged(clampedZoom))
            } catch {
                self.emit(.notice("Unable to adjust zoom."))
            }
        }
    }

    func focus(at devicePoint: CGPoint) {
        queue.async { [weak self] in
            guard let self, let device = self.activeVideoDevice else { return }

            do {
                try device.lockForConfiguration()
                if device.isFocusPointOfInterestSupported, device.isFocusModeSupported(.autoFocus) {
                    device.focusPointOfInterest = devicePoint
                    device.focusMode = .autoFocus
                }
                if device.isExposurePointOfInterestSupported, device.isExposureModeSupported(.continuousAutoExposure) {
                    device.exposurePointOfInterest = devicePoint
                    device.exposureMode = .continuousAutoExposure
                }
                device.unlockForConfiguration()
            } catch {
                self.emit(.notice("Unable to focus at that point."))
            }
        }
    }

    func setPhotoRotationAngle(_ angle: CGFloat) {
        queue.async { [weak self] in
            guard let self else { return }
            self.desiredPhotoRotationAngle = angle
            self.applyDesiredPhotoRotationIfPossible()
        }
    }

    private func reconcileSession() {
        switch configurationState {
        case .configured:
            updateRunningState()
        case .configuring:
            break
        case .unconfigured:
            configureSession()
        }
    }

    private func installSessionObservers() {
        let center = NotificationCenter.default
        notificationObservers.append(
            center.addObserver(
                forName: AVCaptureSession.wasInterruptedNotification,
                object: session,
                queue: nil
            ) { [weak self] _ in
                self?.queue.async { [weak self] in
                    self?.handleSessionInterruption()
                }
            }
        )
        notificationObservers.append(
            center.addObserver(
                forName: AVCaptureSession.interruptionEndedNotification,
                object: session,
                queue: nil
            ) { [weak self] _ in
                self?.queue.async { [weak self] in
                    self?.handleSessionInterruptionEnded()
                }
            }
        )
        notificationObservers.append(
            center.addObserver(
                forName: AVCaptureSession.runtimeErrorNotification,
                object: session,
                queue: nil
            ) { [weak self] notification in
                let error = notification.userInfo?[AVCaptureSessionErrorKey] as? NSError
                let wasMediaServicesReset = error?.code
                    == AVError.Code.mediaServicesWereReset.rawValue
                self?.queue.async { [weak self] in
                    self?.handleRuntimeError(wasMediaServicesReset: wasMediaServicesReset)
                }
            }
        )
    }

    private func handleSessionInterruption() {
        emit(.running(false))
        emit(.notice("Camera paused. It will resume automatically."))
    }

    private func handleSessionInterruptionEnded() {
        guard wantsRunningSession else { return }
        updateRunningState()
    }

    private func handleRuntimeError(wasMediaServicesReset: Bool) {
        emit(.running(false))

        if wasMediaServicesReset {
            cancelActiveCaptures(message: "The camera restarted before the photo finished.")
            resetConfiguration()
            if wantsRunningSession {
                reconcileSession()
            }
            return
        }

        emit(.notice("Camera stopped unexpectedly. Trying again…"))
        if wantsRunningSession {
            updateRunningState()
        }
    }

    private func resetConfiguration() {
        if session.isRunning {
            session.stopRunning()
        }
        session.beginConfiguration()
        for output in session.outputs {
            session.removeOutput(output)
        }
        for input in session.inputs {
            session.removeInput(input)
        }
        session.commitConfiguration()
        activeVideoDevice = nil
        configurationState = .unconfigured
        emit(.configurationBegan)
    }

    private func cancelActiveCaptures(message: String) {
        let delegates = Array(captureDelegates.values)
        captureDelegates.removeAll()
        for delegate in delegates {
            delegate.cancel(with: .captureFailed(message))
        }
    }

    private func configureSession() {
        guard configurationState == .unconfigured else { return }
        configurationState = .configuring
        emit(.configurationBegan)

        session.beginConfiguration()
        session.sessionPreset = .photo

        guard let videoDevice = AVCaptureDevice.default(
            .builtInWideAngleCamera,
            for: .video,
            position: .back
        ) else {
            failConfiguration(message: "No back camera was found on this device.")
            return
        }

        do {
            let videoInput = try AVCaptureDeviceInput(device: videoDevice)
            guard session.canAddInput(videoInput) else {
                failConfiguration(message: "Unable to configure the camera input.")
                return
            }
            session.addInput(videoInput)
            activeVideoDevice = videoDevice
        } catch {
            failConfiguration(message: "Unable to create the camera input.")
            return
        }

        guard session.canAddOutput(photoOutput) else {
            failConfiguration(message: "Unable to configure photo capture.")
            return
        }

        session.addOutput(photoOutput)
        photoOutput.maxPhotoQualityPrioritization = .quality
        session.commitConfiguration()
        configurationState = .configured
        applyDesiredPhotoRotationIfPossible()

        let maximumZoom = min(videoDevice.maxAvailableVideoZoomFactor, 8)
        emit(.configured(maximumZoom: maximumZoom))
        emit(.zoomChanged(videoDevice.videoZoomFactor))
        updateRunningState()
    }

    private func failConfiguration(message: String) {
        for output in session.outputs {
            session.removeOutput(output)
        }
        for input in session.inputs {
            session.removeInput(input)
        }
        activeVideoDevice = nil
        session.commitConfiguration()
        configurationState = .unconfigured
        emit(.running(false))
        emit(.failed(message))
    }

    private func updateRunningState() {
        guard configurationState == .configured else {
            emit(.running(false))
            return
        }

        if wantsRunningSession, !session.isRunning {
            session.startRunning()
        } else if !wantsRunningSession, session.isRunning {
            session.stopRunning()
        }
        if wantsRunningSession, !session.isRunning, !session.isInterrupted {
            emit(.failed("The camera couldn’t start. Try opening it again."))
        } else {
            emit(.running(session.isRunning && !session.isInterrupted))
        }
    }

    private func emit(_ event: Event) {
        eventHandler?(event)
    }

    private func applyDesiredPhotoRotationIfPossible() {
        guard let angle = desiredPhotoRotationAngle,
              let connection = photoOutput.connection(with: .video),
              connection.isVideoRotationAngleSupported(angle) else { return }
        connection.videoRotationAngle = angle
    }
}

nonisolated final class PhotoCaptureDelegate: NSObject, AVCapturePhotoCaptureDelegate {
    private let uniqueID: Int64
    private let completion: @Sendable (Result<Data, CameraCaptureError>, Int64) -> Void
    private let lock = NSLock()
    private var processingResult: Result<Data, CameraCaptureError>?
    private var didComplete = false

    init(
        uniqueID: Int64,
        completion: @escaping @Sendable (Result<Data, CameraCaptureError>, Int64) -> Void
    ) {
        self.uniqueID = uniqueID
        self.completion = completion
    }

    func cancel(with error: CameraCaptureError) {
        lock.lock()
        guard !didComplete else {
            lock.unlock()
            return
        }
        didComplete = true
        lock.unlock()
        completion(.failure(error), uniqueID)
    }

    func photoOutput(
        _ output: AVCapturePhotoOutput,
        didFinishProcessingPhoto photo: AVCapturePhoto,
        error: Error?
    ) {
        let result: Result<Data, CameraCaptureError>
        if let error {
            result = .failure(.captureFailed(error.localizedDescription))
        } else if let data = photo.fileDataRepresentation() {
            result = .success(data)
        } else {
            result = .failure(.missingPhotoData)
        }

        lock.lock()
        processingResult = result
        lock.unlock()
    }

    func photoOutput(
        _ output: AVCapturePhotoOutput,
        didFinishCaptureFor resolvedSettings: AVCaptureResolvedPhotoSettings,
        error: Error?
    ) {
        lock.lock()
        guard !didComplete else {
            lock.unlock()
            return
        }
        didComplete = true
        let result: Result<Data, CameraCaptureError>
        if let error {
            result = .failure(.captureFailed(error.localizedDescription))
        } else {
            result = processingResult ?? .failure(.missingPhotoData)
        }
        lock.unlock()

        completion(result, uniqueID)
    }
}

nonisolated enum CameraCaptureError: LocalizedError, Sendable {
    case cameraUnavailable
    case sessionNotReady
    case missingPhotoData
    case captureFailed(String)

    var errorDescription: String? {
        switch self {
        case .cameraUnavailable:
            return "The camera is unavailable."
        case .sessionNotReady:
            return "The camera is still getting ready."
        case .missingPhotoData:
            return "Camera photo data could not be read."
        case .captureFailed(let message):
            return message
        }
    }
}
