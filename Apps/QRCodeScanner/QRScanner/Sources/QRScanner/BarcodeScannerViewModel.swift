//
//  BarcodeScannerViewModel.swift
//  QRCodeScanner
//
import AVFoundation
import Combine
import UIKit

// MARK: - Scanning Device

@objc
protocol KVObservableCaptureDevice: NSObjectProtocol {
    @objc dynamic var isTorchAvailable: Bool { get }
    @objc dynamic var isTorchActive: Bool { get }
}

protocol CaptureDevice: KVObservableCaptureDevice, NSObject {
    var hasTorch: Bool { get }
    var torchMode: AVCaptureDevice.TorchMode { get set }

    func isTorchModeSupported(_: AVCaptureDevice.TorchMode) -> Bool
    func authorizationStatus(for mediaType: AVMediaType) -> AVAuthorizationStatus
    func lockToConfigure() throws -> Void
    func unlockToConfigure()
    func requestAccess(for mediaType: AVMediaType, completionHandler handler: @escaping (Bool) -> Void)
}

extension AVCaptureDevice: CaptureDevice {
    func requestAccess(for mediaType: AVMediaType, completionHandler handler: @escaping (Bool) -> Void) {
        AVCaptureDevice.requestAccess(for: mediaType, completionHandler: handler)
    }

    func authorizationStatus(for mediaType: AVMediaType) -> AVAuthorizationStatus {
        AVCaptureDevice.authorizationStatus(for: mediaType)
    }

    func lockToConfigure() throws -> Void {
        try self.lockForConfiguration()
    }

    func unlockToConfigure() {
        self.unlockForConfiguration()
    }

}

// MARK: - Scanning

/// Provides configuration and access to a users device for scanning barcodes
///
/// Publishers are used to provide access to the scanned codes, errors emitted during camera authorization or camera usage, and the ability to use torch.
/// This view model also provides the ability to toggle torch and terminate a scanning session.
/// Note - to start the camera, a previewing layer must be created and provided.
final public class BarcodeScannerViewModel: NSObject, ObservableObject {

    /// Represents a meta data object outputted by AVCaptureDevice. The type will be a barcode type such as
    /// a qrcode with the code the the camera was able to read
    public typealias ScannedObject = (type: AVMetadataObject.ObjectType, code: String)

    /// Errors reported when attempting to get access to user video device or use it
    public enum BarcodeScannerError: LocalizedError {
        // User has explicitly denied access to camera
        case accessNotAllowed

        /// The camera hardware is inaccessible
        case cameraUnavailable

        /// User has attempted to scan an invalid or unacceptable barcode
        case invalidCode

        /// The system (parental controls etc.) or a policy is restricting access to the camera making it inaccessible
        case restricted

        /// The user has been prompted for first time access to camera and denied access
        case accessDenied

        /// Camera unavailable due to user using the scanner in split view mode
        case splitViewInterruption

        /// User has not granted or denied access to camera yet
        case notDetermined

        public var errorDescription: String? {
            switch self {
                case .accessNotAllowed, .accessDenied:
                return NSLocalizedString("Camera access is not allowed.", bundle: .qrScanner, comment: "Allow app to access camera.")
                case .cameraUnavailable:
                    return NSLocalizedString("Cannot start camera.", bundle: .qrScanner, comment: "Camera is occupied by other process.")
                case .invalidCode:
                    return NSLocalizedString("Invalid code:", bundle: .qrScanner, comment: "An invalid code scanned.")
                case .restricted:
                    return NSLocalizedString("The system or a policy restricts access to the camera", bundle: .qrScanner, comment: "Camera is blocked from being used")
                case .splitViewInterruption:
                    return NSLocalizedString("Camera has been paused due to split screen", bundle: .qrScanner, comment: "Camera is blocked from being used in split screen mode")
                case .notDetermined:
                    return NSLocalizedString("Camera access can not be determined", bundle: .qrScanner, comment: "")
            }
        }
    }

    // MARK: - Properties

    @Published public private(set) var scannedObject: ScannedObject? = nil

    @Published public private(set) var error: BarcodeScannerError? = nil

    @Published public private(set) var isTorchAvailable = false

    @Published public private(set) var isTorchActive = false

    /// Type of objects to scan for such as a qrcode
    public private(set) var supportedBarcodeTypes: [AVMetadataObject.ObjectType]

    public private(set) var isSessionRunning = false

    let session: AVCaptureSession

    let metadataOutput = AVCaptureMetadataOutput()

    /// Queues work perform by the session that should not be ran on main thread such as requesting camera access
    let sessionQueue = DispatchQueue(label: "BarcodeScanner session queue")

    var videoOutputManager: VideoOutputManager

    // Observe changes to torch (flash in video) since during capture the availability may change
    private var device: CaptureDevice?

    private var torchObservation: NSKeyValueObservation?

    private var isTorchActiveObservation: NSKeyValueObservation?

    /// Sets whether session was completely setup with camera input, output, preview layer etc
    private var isSessionSetupComplete = false

    /// Sets preferred device to use for video input based on availability
    private var preferredVideoDevice: AVCaptureDevice? {
        return AVCaptureDevice.default(.builtInUltraWideCamera, for: .video, position: .back) ??
        AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back) ??
        AVCaptureDevice.default(for: .video)
    }

    private var subscriptions = Set<AnyCancellable>()

    // MARK: - Initializers

    init(supportedBarcodeTypes: [AVMetadataObject.ObjectType], videoOutputManager: VideoOutputManager, captureDevice: CaptureDevice? = nil, session: AVCaptureSession = AVCaptureSession()) {
        self.supportedBarcodeTypes = supportedBarcodeTypes
        self.videoOutputManager = videoOutputManager
        self.session = session
        super.init()
        self.videoOutputManager.delegate = self

        self.device = captureDevice ?? preferredVideoDevice

        setupSubscriptions()

        if let captureDevice = self.device {
            setupDeviceSubscriptions(device: captureDevice)
        }
    }

    public convenience init(supportedBarcodeTypes: [AVMetadataObject.ObjectType]) {
        self.init(supportedBarcodeTypes: supportedBarcodeTypes, videoOutputManager: VideoOutputManager())
    }

    // MARK: - Public Methods

    /// Begins barcode scanning session if access to camera has been granted
    ///
    /// - Parameters
    ///     - area: Optional area to restrict scanning to
    ///     - previewView: View whose preview layer will use the sessions output
    public func startScanning(previewView: VideoPreviewView) {
        guard !self.isSessionRunning else {
            log(info: "An attempt to start session was made when it is already in progress.")
            return
        }

        let accessError = checkCameraAuthorization()
        if accessError == nil || accessError == .notDetermined {
            DispatchQueue.main.async {
                self.isTorchAvailable = self.isTorchModeAvailable(.on)
            }
            sessionQueue.async {
                self.setupCameraSession(previewView: previewView)
            }
        }
    }

    /// Ends capturing of video, but currently this does not remove the preview layer.
    public func stopScanning() {
        sessionQueue.async {
            if self.session.isRunning {
                log(info: "Stopping barcode scanning session")
                self.session.stopRunning()
                self.isSessionRunning = false
            }
        }
    }

    /// Checks if the provided torch mode (on, off, auto) is available for video use on users camera
    public func isTorchModeAvailable(_ mode: AVCaptureDevice.TorchMode) -> Bool {
        guard let device = self.device,
              device.hasTorch,
              device.isTorchModeSupported(mode),
              device.isTorchAvailable else {
            return false
        }
        return true
    }

    /// Sets the torch mode (on, off, auto) for video on a users camera if it's available
    public func setTorch(mode: AVCaptureDevice.TorchMode = .on) {
        guard let device = self.device,
              isTorchModeAvailable(mode) else {
            log(info: "Device does not support torch mode of type: \(mode).")
            return
        }

        do {
            try device.lockToConfigure()
            device.torchMode = mode
            device.unlockToConfigure()
        } catch {
            log(error: "Error \(error) when attempting toggle camera torch to mode: \(mode)")
        }
    }

    /// Attempts to restart a session that has been stopped if permission to camera is still authorized
    public func restartSession() {
        guard isSessionSetupComplete else {
            log(warning: "Attempting to restart session when session setup has not been done")
            return
        }

        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            let accessError = self.checkCameraAuthorization()
            if accessError == nil || accessError == .notDetermined {
                self.scannedObject = nil
                self.sessionQueue.async {
                    self.session.startRunning()
                    self.isSessionRunning = true
                    log(info: "Restarting barcode scanning session")
                }
            }
        }
    }

    // MARK: - Internal Methods

    /// Checks if user has provided access to their camera for video capturing
    func checkCameraAuthorization() -> BarcodeScannerError? {
        switch device?.authorizationStatus(for: .video) {
            case .authorized:
                log(info: "Camera access is authorized")
                update(error: nil)
                return nil
            case .notDetermined:
                sessionQueue.suspend()
                device?.requestAccess(for: .video, completionHandler: { [weak self] granted in
                    if granted {
                        self?.sessionQueue.resume()
                        log(info: "Camera access has been granted")
                        self?.update(error: nil)
                    } else {
                        log(info: "Camera access has been denied")
                        self?.update(error: .accessDenied)
                    }
                })
                update(error: .notDetermined)
                return .notDetermined
            case .restricted:
                log(info: "Camera access is restricted")
                update(error: .restricted)
                return .restricted
            case .denied:
                log(info: "Camera access is denied")
                update(error: .accessNotAllowed)
                return .accessNotAllowed
            default:
                log(info: "Camera is inaccessible")
                update(error: .cameraUnavailable)
                return .cameraUnavailable
        }
    }

    /// Sets up requirements for capturing video input and the ability to process output
    /// - Parameters
    ///     - scanningArea: An optional area to restrict scanning of barcodes to, anything outside the area is ignored
    ///     - previewView: The layer that video will be displayed on
    private func setupCameraSession(previewView: VideoPreviewView) {
        guard !isSessionSetupComplete, !session.isRunning else { return }

        session.beginConfiguration()
        defer {
            session.commitConfiguration()
        }

        do {
            guard let backCamera = device as? AVCaptureDevice else {
                log(error: "QRCode capture failed: unable to get back camera")
                update(error: .cameraUnavailable)
                return
            }

            let input = try AVCaptureDeviceInput(device: backCamera)
            guard session.canAddInput(input) else {
                log(error: "QRCode capture failed: unable to add video camera to session as source of input")
                update(error: .cameraUnavailable)
                return
            }

            session.addInput(input)

            // Required for setting rect of interest for output
            if backCamera.isFocusPointOfInterestSupported, backCamera.isFocusModeSupported(.continuousAutoFocus) {
                try backCamera.lockForConfiguration()
                backCamera.focusMode = .continuousAutoFocus
                backCamera.unlockForConfiguration()
            }

            guard session.canAddOutput(metadataOutput) else {
                log(error: "QRCode capture failed: unable to add capture meta data output")
                update(error: .cameraUnavailable)
                return
            }

            self.update(error: nil)

            previewView.updateVideoOrientation()

            session.addOutput(metadataOutput)
            metadataOutput.metadataObjectTypes = supportedBarcodeTypes
            metadataOutput.setMetadataObjectsDelegate(videoOutputManager, queue: DispatchQueue.main)
            session.commitConfiguration()
            session.startRunning()
            log(info: "Starting barcode scanning session")
            isSessionRunning = true
            isSessionSetupComplete = true
        } catch {
            log(error: "QRCode capture failed: \(error.localizedDescription)")
            update(error: .cameraUnavailable)
        }
    }

    private func update(error: BarcodeScannerError?) {
        DispatchQueue.main.async { [weak self] in
            self?.error = error
        }
    }

    private func setupSubscriptions() {
        NotificationCenter.default.publisher(for: .AVCaptureSessionWasInterrupted)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] notification in
                if let userInfoValue = notification.userInfo?[AVCaptureSessionInterruptionReasonKey] as AnyObject?,
                   let reasonIntegerValue = userInfoValue.integerValue,
                   let notifiedObject = notification.object as? AVCaptureSession,
                   self?.session == notifiedObject,
                   let reason = AVCaptureSession.InterruptionReason(rawValue: reasonIntegerValue) {
                    if reason == .videoDeviceNotAvailableWithMultipleForegroundApps {
                        self?.error = .splitViewInterruption
                    } else {
                        self?.error = .cameraUnavailable
                    }
                }
            }
            .store(in: &subscriptions)

        NotificationCenter.default.publisher(for: .AVCaptureSessionInterruptionEnded)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] notification in
                if let notifiedObject = notification.object as? AVCaptureSession,
                   self?.session == notifiedObject {
                   _ = self?.checkCameraAuthorization()
                }
            }
            .store(in: &subscriptions)
    }

    func setupDeviceSubscriptions<T: KVObservableCaptureDevice>(device: T) where T: NSObject {
        self.torchObservation = device.observe(\.isTorchAvailable, options: [.new]) { [weak self] _, isAvailable in
            DispatchQueue.main.async {
                self?.isTorchAvailable = isAvailable.newValue ?? false
            }
        }

        self.isTorchActiveObservation = device.observe(\.isTorchActive, options: [.new]) { [weak self] _, isActive in
            DispatchQueue.main.async {
                self?.isTorchActive = isActive.newValue ?? false
            }
        }
    }
}

// MARK: - Extensions

extension BarcodeScannerViewModel {

    // Returns the current UI interface orientation if it can be determined
    public static var currentUIOrientation: UIInterfaceOrientation? {
        return UIApplication.shared.windows.first?.windowScene?.interfaceOrientation
    }

    /// Converts a UI orientations to video orientations.
    /// This can be used to keep captured frames in sync with video preview layer during screen orientation changes.
    public static func videoOrientation(for uiOrientation: UIInterfaceOrientation) -> AVCaptureVideoOrientation? {
        switch uiOrientation {
            case .portrait: return .portrait
            case .portraitUpsideDown: return .portraitUpsideDown
            case .landscapeLeft: return .landscapeLeft
            case .landscapeRight: return .landscapeRight
            default: return nil
        }
    }
}

extension BarcodeScannerViewModel: VideoOutputManagerDelegate {
    func videoOutputManager(_ videoOutputManager: VideoOutputManager, didScan type: AVMetadataObject.ObjectType, value: String) {
        guard scannedObject == nil else {
            return
        }

        self.error = nil
        self.scannedObject = ScannedObject(type: type, code: value)
        self.stopScanning()
    }
}
