import AVFoundation
import Combine
import SwiftUI
import UIKit

/// The result of a successful scan.
public struct ScanResult {
    public let type: AVMetadataObject.ObjectType
    public let code: String
}

/// Single entry point for the QR/barcode scanning feature.
///
/// Present `makeScannerViewController` (UIKit) or embed `makeScannerView` (SwiftUI)
/// and receive results through the callbacks or the Combine publishers.
@MainActor
public final class ScannerManager {

    private let viewModel: BarcodeScannerViewModel
    private var cancellables = Set<AnyCancellable>()

    /// Called once a supported code is scanned.
    public var onScan: ((ScanResult) -> Void)?
    /// Called when camera access or capture fails.
    public var onError: ((Error) -> Void)?

    public var scanResultPublisher: AnyPublisher<ScanResult, Never> {
        viewModel.$scannedObject
            .compactMap { $0.map { ScanResult(type: $0.type, code: $0.code) } }
            .eraseToAnyPublisher()
    }

    public var isTorchAvailable: Bool { viewModel.isTorchAvailable }

    public init(supportedTypes: [AVMetadataObject.ObjectType] = [.qr]) {
        viewModel = BarcodeScannerViewModel(supportedBarcodeTypes: supportedTypes)
        bindViewModel()
    }

    /// SwiftUI scanner view with camera preview, scan frame, torch toggle and error alerts.
    public func makeScannerView(showToolbar: Bool = true,
                                onDismiss: (() -> Void)? = nil) -> some View {
        ScannerContainerView(viewModel: viewModel, showToolbar: showToolbar, onDismiss: onDismiss)
    }

    /// UIKit scanner, ready to push or present.
    public func makeScannerViewController(showToolbar: Bool = true,
                                          onDismiss: (() -> Void)? = nil) -> UIViewController {
        UIHostingController(rootView: makeScannerView(showToolbar: showToolbar, onDismiss: onDismiss))
    }

    public func stopScanning() {
        viewModel.stopScanning()
    }

    /// Clears the last result and resumes scanning.
    public func restartScanning() {
        viewModel.restartSession()
    }

    public func setTorch(on: Bool) {
        viewModel.setTorch(mode: on ? .on : .off)
    }

    private func bindViewModel() {
        scanResultPublisher
            .sink { [weak self] in self?.onScan?($0) }
            .store(in: &cancellables)
        viewModel.$error
            .compactMap { $0 }
            .sink { [weak self] in self?.onError?($0) }
            .store(in: &cancellables)
    }
}

private struct ScannerContainerView: View {
    @ObservedObject var viewModel: BarcodeScannerViewModel
    let showToolbar: Bool
    let onDismiss: (() -> Void)?

    var body: some View {
        BarcodeScannerView(viewModel: viewModel, showToolbar: showToolbar, onDismiss: onDismiss)
            .scannerErrors(viewModel.error)
    }
}
