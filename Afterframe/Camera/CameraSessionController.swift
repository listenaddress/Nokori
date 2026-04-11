//
//  CameraSessionController.swift
//  Afterframe
//

import AVFoundation
import Foundation
import Combine

@MainActor
final class CameraSessionController: NSObject, ObservableObject {
    @Published private(set) var isAuthorized = false
    @Published private(set) var isSessionRunning = false
    @Published var errorMessage: String?

    let session = AVCaptureSession()
    private let photoOutput = AVCapturePhotoOutput()
    private let sessionQueue = DispatchQueue(label: "afterframe.camera.session")
    private var isConfigured = false
    private var captureDelegates: [Int64: PhotoCaptureDelegate] = [:]

    override init() {
        super.init()
    }

    func requestAccessAndConfigureIfNeeded() {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            isAuthorized = true
            configureSessionIfNeeded()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
                Task { @MainActor in
                    self?.isAuthorized = granted
                    if granted {
                        self?.configureSessionIfNeeded()
                    } else {
                        self?.errorMessage = "Camera access is required to take photos."
                    }
                }
            }
        default:
            isAuthorized = false
            errorMessage = "Camera access is disabled. Enable it in Settings."
        }
    }

    func startSession() {
        guard isAuthorized else { return }
        configureSessionIfNeeded()
        sessionQueue.async { [weak self] in
            guard let self else { return }
            guard !self.session.isRunning else { return }
            self.session.startRunning()
            DispatchQueue.main.async {
                self.isSessionRunning = true
            }
        }
    }

    func stopSession() {
        sessionQueue.async { [weak self] in
            guard let self else { return }
            guard self.session.isRunning else { return }
            self.session.stopRunning()
            DispatchQueue.main.async {
                self.isSessionRunning = false
            }
        }
    }

    func capturePhoto(completion: @escaping (Result<Data, Error>) -> Void) {
        let settings = AVCapturePhotoSettings()
        settings.flashMode = .off

        let delegate = PhotoCaptureDelegate { [weak self] result, uniqueID in
            Task { @MainActor in
                self?.captureDelegates.removeValue(forKey: uniqueID)
                completion(result)
            }
        }

        captureDelegates[settings.uniqueID] = delegate
        photoOutput.capturePhoto(with: settings, delegate: delegate)
    }

    private func configureSessionIfNeeded() {
        guard !isConfigured else { return }

        sessionQueue.async { [weak self] in
            guard let self else { return }

            self.session.beginConfiguration()
            self.session.sessionPreset = .photo

            defer {
                self.session.commitConfiguration()
            }

            guard
                let videoDevice = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back)
            else {
                DispatchQueue.main.async {
                    self.errorMessage = "No back camera found on this device."
                }
                return
            }

            do {
                let videoInput = try AVCaptureDeviceInput(device: videoDevice)
                guard self.session.canAddInput(videoInput) else {
                    DispatchQueue.main.async {
                        self.errorMessage = "Unable to configure camera input."
                    }
                    return
                }
                self.session.addInput(videoInput)
            } catch {
                DispatchQueue.main.async {
                    self.errorMessage = "Unable to create camera input."
                }
                return
            }

            guard self.session.canAddOutput(self.photoOutput) else {
                DispatchQueue.main.async {
                    self.errorMessage = "Unable to configure camera output."
                }
                return
            }

            self.session.addOutput(self.photoOutput)
            self.photoOutput.maxPhotoQualityPrioritization = .quality
            self.isConfigured = true
        }
    }
}

private final class PhotoCaptureDelegate: NSObject, AVCapturePhotoCaptureDelegate {
    private let completion: (Result<Data, Error>, Int64) -> Void

    init(completion: @escaping (Result<Data, Error>, Int64) -> Void) {
        self.completion = completion
    }

    func photoOutput(
        _ output: AVCapturePhotoOutput,
        didFinishProcessingPhoto photo: AVCapturePhoto,
        error: Error?
    ) {
        let id = photo.resolvedSettings.uniqueID
        if let error {
            completion(.failure(error), id)
            return
        }

        guard let data = photo.fileDataRepresentation() else {
            completion(.failure(CameraCaptureError.missingPhotoData), id)
            return
        }

        completion(.success(data), id)
    }
}

enum CameraCaptureError: LocalizedError {
    case missingPhotoData

    var errorDescription: String? {
        switch self {
        case .missingPhotoData:
            return "Camera photo data could not be read."
        }
    }
}
