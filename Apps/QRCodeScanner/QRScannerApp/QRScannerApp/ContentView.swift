import QRScanner
import SwiftUI

struct ContentView: View {
    @State private var manager = ScannerManager()
    @State private var scannedCode: String?
    @State private var isScanning = false

    var body: some View {
        VStack(spacing: 20) {
            Text(scannedCode ?? "No code scanned yet")
                .multilineTextAlignment(.center)
            Button("Scan QR Code") {
                scannedCode = nil
                manager.restartScanning()
                isScanning = true
            }
            .buttonStyle(.borderedProminent)
        }
        .padding()
        .onAppear {
            manager.onScan = { result in
                scannedCode = result.code
                isScanning = false
            }
        }
        .fullScreenCover(isPresented: $isScanning) {
            NavigationStack {
                manager.makeScannerView(onDismiss: { isScanning = false })
            }
        }
    }
}

#Preview {
    ContentView()
}
