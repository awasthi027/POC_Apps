import Foundation
import os

private final class BundleToken {}

extension Bundle {
    static let qrScanner = Bundle(for: BundleToken.self)
}

private let scannerLogger = Logger(subsystem: "QRCodeScanner", category: "Scanner")

func log(info message: String) { scannerLogger.info("\(message, privacy: .public)") }
func log(warning message: String) { scannerLogger.warning("\(message, privacy: .public)") }
func log(error message: String) { scannerLogger.error("\(message, privacy: .public)") }
