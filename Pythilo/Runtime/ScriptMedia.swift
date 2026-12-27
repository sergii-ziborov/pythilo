import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation
import ImageIO
import UniformTypeIdentifiers
import Vision

/// Pure image operations for a local script or an authenticated Shortcut.
/// Input is encoded bytes only. No paths, URLs or device services are accepted.
enum ScriptMedia: Sendable {
    case makeQR(String)
    case readQR(String)
    case recognizeText(String)
    case resize(String, Int, Double)
    case imageInfo(String)

    init(_ operation: String, _ arguments: [String: Any]) throws {
        switch operation {
        case "media.make_qr":
            guard let text = arguments["text"] as? String, (1...2_000).contains(text.utf8.count) else {
                throw ScriptBridgeError("Use 1 to 2,000 UTF-8 bytes for a QR code.")
            }
            self = .makeQR(text)
        case "media.read_qr", "media.recognize_text", "media.resize", "media.image_info":
            guard let encoded = arguments["data"] as? String, encoded.utf8.count <= 11_184_812 else {
                throw ScriptBridgeError("Pass an encoded image up to 8 MiB.")
            }
            if operation == "media.read_qr" { self = .readQR(encoded) }
            else if operation == "media.recognize_text" { self = .recognizeText(encoded) }
            else if operation == "media.image_info" { self = .imageInfo(encoded) }
            else {
                guard let size = arguments["max_side"] as? Int, (1...4096).contains(size),
                      let quality = arguments["quality"] as? Double, (0...1).contains(quality) else {
                    throw ScriptBridgeError("Use a maximum side of 1 to 4096 pixels and quality from 0 to 1.")
                }
                self = .resize(encoded, size, quality)
            }
        default: throw ScriptBridgeError("Unknown image operation.")
        }
    }

    // Keep decoding, inference and encoding off the UI thread, while retaining
    // the calling task so Stop propagates to the asynchronous Vision request.
    @concurrent func result() async throws -> Data {
        try Task.checkCancellation()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes]
        let json: Data
        switch self {
        case .makeQR(let text):
            json = try encoder.encode(Self.renderQR(text))
        case .imageInfo(let data):
            let (source, bytes) = try Self.source(data)
            guard let type = CGImageSourceGetType(source) as String?,
                  let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                  let width = info[kCGImagePropertyPixelWidth] as? Int, let height = info[kCGImagePropertyPixelHeight] as? Int
            else { throw ScriptBridgeError("Could not read the image dimensions.") }
            let rotated = (5...8).contains(info[kCGImagePropertyOrientation] as? Int ?? 1)
            json = try JSONSerialization.data(withJSONObject: [
                "type": type, "bytes": bytes, "width": rotated ? height : width, "height": rotated ? width : height
            ] as [String: Any])
        case .resize(let data, let size, let quality):
            let image = try Self.thumbnail(data, maxSide: size)
            json = try encoder.encode(Self.encode(image, type: .jpeg, quality: quality))
        case .recognizeText(let data):
            let image = try Self.thumbnail(data, maxSide: 2560)
            var request = RecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.automaticallyDetectsLanguage = true
            let observations = try await request.perform(on: image)
            let text = observations.compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
            guard text.utf8.count <= 400_000 else { throw ScriptBridgeError("Crop the image to return less text.") }
            json = try encoder.encode(text)
        case .readQR(let data):
            let image = try Self.thumbnail(data, maxSide: 2560)
            let values = try await Self.readCodes(in: image)
            guard values.count <= 100 else { throw ScriptBridgeError("Crop the image to read up to 100 codes.") }
            json = try encoder.encode(values)
        }
        try Task.checkCancellation()
        return json
    }

    private static func readCodes(in image: CGImage) async throws -> [String] {
        var request = DetectBarcodesRequest()
        request.symbologies = [.qr]
        do {
            return try await request.perform(on: image).compactMap(\.payloadString)
        } catch {
            try Task.checkCancellation()
            // Vision cannot initialize its barcode detector on some runtimes.
            // Core Image also supports QR decoding with a CPU renderer.
            let context = CIContext(options: [.useSoftwareRenderer: true])
            guard let detector = CIDetector(ofType: CIDetectorTypeQRCode, context: context,
                                            options: [CIDetectorAccuracy: CIDetectorAccuracyHigh]) else { throw error }
            return detector.features(in: CIImage(cgImage: image)).compactMap { ($0 as? CIQRCodeFeature)?.messageString }
        }
    }

    private static func source(_ encoded: String) throws -> (CGImageSource, Int) {
        guard let data = Data(base64Encoded: encoded) else { throw ScriptBridgeError("Invalid image data.") }
        try ScriptImage.validate(data)
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else {
            throw ScriptBridgeError("Could not read the selected image.")
        }
        return (source, data.count)
    }

    private static func thumbnail(_ encoded: String, maxSide: Int) throws -> CGImage {
        let (source, _) = try self.source(encoded)
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxSide,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            throw ScriptBridgeError("Could not read the selected image.")
        }
        return image
    }

    private static func renderQR(_ text: String) throws -> Data {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let code = filter.outputImage,
              let pixels = CIContext(options: [.useSoftwareRenderer: true]).createCGImage(code, from: code.extent) else {
            throw ScriptBridgeError("The QR code could not be generated. Try shorter text.")
        }
        // A whole number of pixels per module keeps the edges sharp. Include
        // a white, four-module quiet zone on all sides for camera readers.
        let scale = max(1, 1024 / (pixels.width + 8))
        let edge = (pixels.width + 8) * scale
        let failure = ScriptBridgeError("Could not draw the QR code.")
        guard let context = CGContext(data: nil, width: edge, height: edge, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(),
                                      bitmapInfo: CGImageAlphaInfo.none.rawValue) else { throw failure }
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: edge, height: edge))
        context.interpolationQuality = .none
        context.draw(pixels, in: CGRect(x: 4 * scale, y: 4 * scale,
                                       width: pixels.width * scale, height: pixels.height * scale))
        guard let output = context.makeImage() else { throw failure }
        return try encode(output, type: .png)
    }

    private static func encode(_ image: CGImage, type: UTType, quality: Double = 1) throws -> Data {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil) else {
            throw ScriptBridgeError("Could not create an image.")
        }
        let options: [CFString: Any] = [
            kCGImageDestinationLossyCompressionQuality: quality,
            kCGImageDestinationBackgroundColor: CGColor(gray: 1, alpha: 1),
        ]
        // Re-encode pixels only. Do not copy the original location or EXIF tags.
        CGImageDestinationAddImage(destination, image, options as CFDictionary)
        guard CGImageDestinationFinalize(destination), data.length <= 8 * 1024 * 1024 else {
            throw ScriptBridgeError("Could not create an image within 8 MiB. Try a smaller size.")
        }
        return data as Data
    }
}
