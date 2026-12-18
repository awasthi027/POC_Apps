//
//  VideoOutputManager.swift
//  QRCodeScanner
//
import AVFoundation

protocol VideoOutputManagerDelegate: AnyObject {
    @MainActor
    func videoOutputManager(_ videoOutputManager: VideoOutputManager, didScan type: AVMetadataObject.ObjectType, value: String)
}

/// Manager for handling output capture by the users device
final class VideoOutputManager: NSObject, AVCaptureMetadataOutputObjectsDelegate {

    weak var delegate: VideoOutputManagerDelegate?

    @MainActor
    func metadataOutput(_ output: AVCaptureMetadataOutput, didOutput metadataObjects: [AVMetadataObject], from connection: AVCaptureConnection) {
        guard
            let metadataObject = metadataObjects.first,
            let readableObject = metadataObject as? AVMetadataMachineReadableCodeObject,
            let stringValue = readableObject.stringValue else {
            return
        }
        self.delegate?.videoOutputManager(self, didScan: metadataObject.type, value: stringValue)
    }
}
