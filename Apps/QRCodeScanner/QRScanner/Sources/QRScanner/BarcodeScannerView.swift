//
//  BarcodeScannerView.swift
//  QRCodeScanner
//

import AVFoundation
import SwiftUI

/// Provides a SwiftUI based view for scanning barcodes captured by a users device
///
/// Camera access is provided by AVFoundation which only allows video to be displayed via a layer in a UIView.
/// This view uses a SwiftUI wrapped UIView to supply the preview layer. This view can optionally display a focused frame which will restrict scanning to the provided frame area.
///
/// - Parameters
///     - viewModel: Provides configuration for wrapped preview layer and the scanner frame
///
/// # Usage
/// *Embed the view in a SwiftUI view or set it as a rootView of UIHostingController. Configure the focus frame by supplying a scan area to focus in on.
/// To provide UI/UX controls for the scanner, layer views on top of the scanner view such as with an overlay.*
///

public struct BarcodeScannerView: View {

    @ObservedObject var viewModel: BarcodeScannerViewModel

    /// Primarily used for updating the positioning of a scannable area,
    /// after the initial position set by the viewModel is changed as result of device rotation etc.
    @State private var scanArea: CGRect? = nil

    /// Toggles display of torch/flash of camera
    @State var showTorch: Bool = false

    /// Determines if default scanner toolbar is displayed in the navigation bar
    var showToolbar: Bool

    /// Called when user taps the exit button of the scanner toolbar
    var onDismiss: (() -> Void)?

    public init(viewModel: BarcodeScannerViewModel, showToolbar: Bool = true, onDismiss: (() -> Void)? = nil) {
        self.viewModel = viewModel
        self.showToolbar = showToolbar
        self.onDismiss = onDismiss
        self._scanArea = State(initialValue: CGRect(origin: .zero, size: CGSize(width: 250, height: 250)))
    }

    public var body: some View {
        GeometryReader { geometry in
            scanner(centerOffset: (geometry.safeAreaInsets.leading - geometry.safeAreaInsets.trailing) / 2)
        }
        .onPreferenceChange(SizePreferenceKey.self) {
            scanArea = $0
        }
        .onDisappear {
            viewModel.stopScanning()
        }
        .frame(minWidth: scanArea?.width, maxWidth: .infinity,
               minHeight: scanArea?.height, maxHeight: .infinity)
    }

    /// The preview and dimming fill the screen. The scanning frame is moved by `centerOffset` so that it stays centered
    /// over controls laid out in the safe area when one side inset is larger than the other.
    private func scanner(centerOffset: CGFloat) -> some View {
        ZStack {
            BarcodeScannerPreview(scanArea: $scanArea, viewModel: viewModel)
                .toolbar {
                    scannerToolbar()
                }
            if let scanArea = scanArea {
                Color.black
                    .opacity(0.5)
                    .invertedMask {
                        Rectangle()
                            .fill(Color.white)
                            .frame(width: scanArea.width, height: scanArea.height)
                            .offset(x: centerOffset)
                    }
                ScanningFrame()
                    .stroke(Color.white, lineWidth: 2)
                    .frame(width: scanArea.width, height: scanArea.height)
                    .overlay(
                        GeometryReader { geo in
                            Color.clear
                                .preference(key: SizePreferenceKey.self, value: geo.frame(in: .global))
                        })
                    .overlay(
                        Text("Point at QR code to scan")
                            .font(.callout)
                            .foregroundColor(.white)
                            .padding(.top, 20)
                            .alignmentGuide(.bottom) { $0[.top] },
                        alignment: .bottom)
                    .accessibility(hint: Text("Scannable area is \(Int(scanArea.width), specifier: "%lld") by \(Int(scanArea.height), specifier: "%lld")",
                                              comment: "Reports on size of the scannable area in the camera"))
                    .offset(x: centerOffset)
            }
        }
        .edgesIgnoringSafeArea(.all)
    }
}

// MARK: - BarcodeScannerPreview

/// Wraps a UIView that acts as the video preview layer for video capture. This allows the UIKit based preview layer to be used in SwiftUI
/// - Parameters
///     - scanArea: Scanner focus area. If not nil, the scanner will only scan for barcodes within the provided area of the preview layer otherwise it will scan the entire video preview layer
///     - viewModel: Provides configuration for wrapped preview layer, the area of interest for the camera and the ability to start scanning
struct BarcodeScannerPreview: UIViewRepresentable {

    @Binding var scanArea: CGRect?

    let viewModel: BarcodeScannerViewModel

    func makeUIView(context: UIViewRepresentableContext<BarcodeScannerPreview>) -> VideoPreviewView {
        let preview = VideoPreviewView(session: viewModel.session)
        preview.backgroundColor = .black
        preview.previewLayer.removeAllAnimations()
        preview.session = self.viewModel.session
        viewModel.startScanning(previewView: preview)
        return preview
    }

    func updateUIView(_ uiView: VideoPreviewView, context: UIViewRepresentableContext<BarcodeScannerPreview>) {
        DispatchQueue.main.async {
            if let scanArea = scanArea {
                self.updateAreaOfInterest(uiView, with: scanArea)
            }
            uiView.updateVideoOrientation()
        }
    }

    static func dismantleUIView(_ uiView: VideoPreviewView, coordinator: Coordinator) {
        guard let session = uiView.session else { return }
        DispatchQueue.global().async {
            log(info: "stopping AVCaptureSession")
            session.stopRunning()
            log(info: "AVCaptureSession stopped")
        }
    }

    /// Keeps camera's scanning area of the camera's meta data output in sync with the preview layers scanning area
    /// This must be called on the main queue.
    private func updateAreaOfInterest(_ previewView: VideoPreviewView, with frame: CGRect) {
        viewModel.sessionQueue.async {
            DispatchQueue.main.async {
                let newRect = previewView.previewLayer.metadataOutputRectConverted(fromLayerRect: frame)
                if viewModel.metadataOutput.rectOfInterest != newRect {
                    viewModel.metadataOutput.rectOfInterest = newRect
                }
            }
        }
    }
}

// MARK: - Barcode Scanner's ScanningFrame

/// Creates a frame for the camera preview layer that can be stroked and filled.
struct ScanningFrame: Shape {
    func path(in rect: CGRect) -> Path {

        // Main frame
        var path = Path()

        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.closeSubpath()

        // the dashes intersecting the midpoints of the main frame
        path.move(to: CGPoint(x: rect.minX - 18, y: rect.midY))
        path.addLine(to: CGPoint(x: rect.minX + 18, y: rect.midY))

        path.move(to: CGPoint(x: rect.midX, y: rect.minY - 18))
        path.addLine(to: CGPoint(x: rect.midX, y: rect.minY + 18))

        path.move(to: CGPoint(x: rect.maxX + 18, y: rect.midY))
        path.addLine(to: CGPoint(x: rect.maxX - 18, y: rect.midY))

        path.move(to: CGPoint(x: rect.midX, y: rect.maxY + 18))
        path.addLine(to: CGPoint(x: rect.midX, y: rect.maxY - 18))

        return path
    }
}

// MARK: - SizePreferenceKey

/// Tracks placement of scanning frame.
/// Note - this can and should become more generally used.
private struct SizePreferenceKey: PreferenceKey {
    static var defaultValue: CGRect = .zero
    static func reduce(value: inout CGRect, nextValue: () -> CGRect) {
        value = nextValue()
    }
}

// MARK: - Extensions

// MARK: - Error handling

extension BarcodeScannerView {

    /// Displays errors in alert views related to barcode scanning.
    ///
    /// If an alert is passed in that alert is displayed when an error is present, otherwise default localized alerts are displayed
    public struct ErrorAlert: ViewModifier {

        let error: Error?

        let customAlert: Alert?

        public func body(content: Content) -> some View {
            content
                .alert(isPresented: Binding.constant(error != nil)) {
                    if let alert = customAlert {
                        return alert
                    }

                    if let error = error as? BarcodeScannerViewModel.BarcodeScannerError {
                        switch error {
                            case .accessNotAllowed, .accessDenied:
                                return cameraAccessAlert()
                            case .restricted:
                                return cameraRestrictedAlert()
                            case .cameraUnavailable:
                                return cameraUnavailableAlert()
                            case .splitViewInterruption:
                                return splitScreenAlert()
                            default: break
                        }
                    }

                    return unknownErrorAlert()
                }
        }

        public func cameraAccessAlert() -> Alert {
            return Alert(title: Text("Camera Access Needed"), message: Text("Access to your camera is needed to scan a QRCode to scan QR codes"),
                         primaryButton: SwiftUI.Alert.Button.default(Text("Settings"),
                                                                     action: {
                UIApplication.shared.open(URL(string: UIApplication.openSettingsURLString)!,
                                          options: [:],
                                          completionHandler: nil)
            }), secondaryButton: SwiftUI.Alert.Button.cancel(Text("Don't Allow")))
        }

        public func cameraRestrictedAlert() -> Alert {
            return Alert(title: Text("Camera Access Restricted"), message: Text("Access to your camera has been restricted by policy. Please contact your administrator."), dismissButton: SwiftUI.Alert.Button.cancel(Text("OK")))
        }

        public func cameraUnavailableAlert() -> Alert {
            return Alert(title: Text("Cannot start camera."), message: Text("There was an issue with the camera. Please try again later."))
        }

        public func unknownErrorAlert() -> Alert {
            return Alert(title: Text("Error scanning QR"), message: Text("There was an issue scanning the QR code. Please try again later."))
        }

        public func splitScreenAlert() -> Alert {
            return Alert(title: Text("Camera unavailable"), message: Text("Camera is not available while in split screen mode."))
        }
    }
}

// MARK: - Scanner Toolbar

extension BarcodeScannerView {

    @ToolbarContentBuilder
    private func scannerToolbar() -> some ToolbarContent {
        ToolbarItem(placement: .navigationBarLeading) {
            Button(action: {
                viewModel.stopScanning()
                onDismiss?()
            }) {
                Image(systemName: "arrow.left")
                    .foregroundColor(.white)
            }
            .frame(width: 44, height: 44)
            .accessibility(identifier: "cancel_scan")
            .accessibility(label: Text("Cancel QRCode scan"))
        }

        ToolbarItem(placement: .navigationBarTrailing) {
            Button(action: {
                withAnimation {
                    showTorch.toggle()
                    viewModel.setTorch(mode: showTorch ? .on : .off)
                }
            }) {
                Image(systemName: showTorch ? "bolt.slash" : "bolt.fill")
                    .foregroundColor(.white)
            }
            .frame(width: 44, height: 44)
            .accessibility(hidden: !viewModel.isTorchAvailable || viewModel.error != nil)
            .opacity(!viewModel.isTorchAvailable ||
                     viewModel.error != nil ? 0 : 1)
            .accessibility(identifier: "torch_toggle")
        }
    }
}

extension View {

    /// Uses SwiftUI built in mask view builder to create a rectangular "cutout" of a view
    @inlinable
    public func invertedMask<Mask: View>(@ViewBuilder _ mask: () -> Mask) -> some View {
        self.mask (
            Rectangle()
                .overlay(mask().blendMode(.destinationOut))
        )
    }

    public func scannerErrors(_ error: Error?, customAlert: Alert? = nil) -> some View {
        modifier(BarcodeScannerView.ErrorAlert(error: error, customAlert: customAlert))
    }
}
