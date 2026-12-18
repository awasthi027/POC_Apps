//
//  VideoPreviewView.swift
//  QRCodeScanner
//
import AVFoundation
import Foundation
import UIKit

/// A preview layer for capturing video as required by AVFoundation
final public class VideoPreviewView: UIView {

    // MARK: - Properties

    public override class var layerClass: AnyClass {
        return AVCaptureVideoPreviewLayer.self
    }

    var previewLayer: AVCaptureVideoPreviewLayer {
        return layer as! AVCaptureVideoPreviewLayer
    }

    var session: AVCaptureSession? {
        get { previewLayer.session }
        set { previewLayer.session = newValue }
    }

    private var rotationCoordinatorStorage: Any?
    private var rotationObservation: NSKeyValueObservation?

    // MARK: - Internal Methods

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    init(session: AVCaptureSession) {
        super.init(frame: .zero)
        self.session = session
        previewLayer.videoGravity = .resizeAspectFill
        previewLayer.bounds = bounds
        previewLayer.position = CGPoint(x:bounds.midX, y:bounds.midY)
    }

    // Folding/unfolding a dual-screen device resizes the view without a SwiftUI update.
    public override func layoutSubviews() {
        super.layoutSubviews()
        updateVideoOrientation()
    }

    /// Lets the system compute the preview angle from the physical device pose,
    /// which stays correct on foldables where the UI orientation can be misleading.
    @available(iOS 17.0, *)
    private func updateRotationAngle() {
        var coordinator = rotationCoordinatorStorage as? AVCaptureDevice.RotationCoordinator
        if coordinator == nil {
            guard let input = session?.inputs.first as? AVCaptureDeviceInput else { return }
            coordinator = AVCaptureDevice.RotationCoordinator(
                device: input.device, previewLayer: previewLayer)
            rotationCoordinatorStorage = coordinator
            rotationObservation = coordinator?.observe(
                \.videoRotationAngleForHorizonLevelPreview, options: [.initial, .new]
            ) { [weak self] coordinator, _ in
                DispatchQueue.main.async { self?.applyAngle(coordinator.videoRotationAngleForHorizonLevelPreview) }
            }
        }
        if let coordinator {
            applyAngle(coordinator.videoRotationAngleForHorizonLevelPreview)
        }
    }

    @available(iOS 17.0, *)
    private func applyAngle(_ angle: CGFloat) {
        guard let connection = previewLayer.connection,
              connection.isVideoRotationAngleSupported(angle) else { return }
        connection.videoRotationAngle = angle
    }

    public override func didMoveToWindow() {
        super.didMoveToWindow()
        updateVideoOrientation()
    }
}

// MARK: - Extensions

extension VideoPreviewView {

    /// Updates VideoPreview's preview layer's video orientation to match UI orientation
    func updateVideoOrientation() {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            if #available(iOS 17.0, *) {
                self.updateRotationAngle()
                return
            }
            let orientation = self.window?.windowScene?.interfaceOrientation
            self.previewLayer.updateVideoOrientation(orientation)
        }
    }
}

extension AVCaptureVideoPreviewLayer {

    /// Keeps video orientation in sync with device orientation to provide scanning in portrait and landscape
    /// This method is required to run on the main queue.
    func updateVideoOrientation(_ orientation: UIInterfaceOrientation? = nil) {
        guard let connection = self.connection,
              connection.isVideoOrientationSupported,
              let statusBarOrientation = orientation ?? BarcodeScannerViewModel.currentUIOrientation,
              statusBarOrientation != .unknown else { return }
        let videoOrientation = BarcodeScannerViewModel.videoOrientation(for: statusBarOrientation) ?? .portrait
        if videoOrientation != connection.videoOrientation {
            connection.videoOrientation = videoOrientation
        }
    }
}
