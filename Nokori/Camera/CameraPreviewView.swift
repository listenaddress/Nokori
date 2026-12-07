//
//  CameraPreviewView.swift
//  Nokori
//

import AVFoundation
import SwiftUI
import UIKit

struct CameraPreviewView: UIViewRepresentable {
    let session: AVCaptureSession
    var onFocus: ((_ devicePoint: CGPoint, _ viewPoint: CGPoint) -> Void)?
    var onRotationChange: ((CGFloat) -> Void)?

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeUIView(context: Context) -> CameraPreviewUIView {
        let view = CameraPreviewUIView()
        view.videoPreviewLayer.videoGravity = .resizeAspectFill
        view.videoPreviewLayer.session = session
        view.onRotationChange = onRotationChange

        let tapRecognizer = UITapGestureRecognizer(
            target: context.coordinator,
            action: #selector(Coordinator.handleTap(_:))
        )
        view.addGestureRecognizer(tapRecognizer)
        return view
    }

    func updateUIView(_ uiView: CameraPreviewUIView, context: Context) {
        uiView.videoPreviewLayer.session = session
        uiView.onRotationChange = onRotationChange
        context.coordinator.parent = self
        uiView.updateVideoRotationIfNeeded()
    }

    final class Coordinator: NSObject {
        var parent: CameraPreviewView

        init(parent: CameraPreviewView) {
            self.parent = parent
        }

        @objc func handleTap(_ recognizer: UITapGestureRecognizer) {
            guard let view = recognizer.view as? CameraPreviewUIView else { return }
            let viewPoint = recognizer.location(in: view)
            let devicePoint = view.videoPreviewLayer.captureDevicePointConverted(fromLayerPoint: viewPoint)
            parent.onFocus?(devicePoint, viewPoint)
        }
    }
}

final class CameraPreviewUIView: UIView {
    var onRotationChange: ((CGFloat) -> Void)?
    private var appliedRotationAngle: CGFloat?

    override class var layerClass: AnyClass {
        AVCaptureVideoPreviewLayer.self
    }

    var videoPreviewLayer: AVCaptureVideoPreviewLayer {
        guard let layer = layer as? AVCaptureVideoPreviewLayer else {
            fatalError("Expected AVCaptureVideoPreviewLayer")
        }
        return layer
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        updateVideoRotationIfNeeded()
    }

    func updateVideoRotationIfNeeded() {
        guard let interfaceOrientation = window?.windowScene?.effectiveGeometry.interfaceOrientation else { return }
        let rotationAngle: CGFloat
        switch interfaceOrientation {
        case .portrait:
            rotationAngle = 90
        case .portraitUpsideDown:
            rotationAngle = 270
        case .landscapeLeft:
            rotationAngle = 180
        case .landscapeRight:
            rotationAngle = 0
        default:
            return
        }

        guard appliedRotationAngle != rotationAngle else { return }
        guard let connection = videoPreviewLayer.connection,
              connection.isVideoRotationAngleSupported(rotationAngle) else { return }
        connection.videoRotationAngle = rotationAngle
        appliedRotationAngle = rotationAngle
        onRotationChange?(rotationAngle)
    }
}
