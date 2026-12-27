import ImageIO
import UIKit
import UniformTypeIdentifiers
import XCTest
@testable import Pythilo

@MainActor
final class ScriptMediaTests: XCTestCase {
    private func preview(_ id: String, input: String = "", photo: Data? = nil) async throws -> AutomationOutput {
        let example = try XCTUnwrap(AutomationExample.all.first { $0.id == id })
        let file = photo.map { ShortcutRun.File(data: $0, filename: "input.png", type: .png) }
        return try await example.runPreview(input: input, photo: file)
    }

    private func fixture() -> Data {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let size = CGSize(width: 1800, height: 600)
        return UIGraphicsImageRenderer(size: size, format: format).pngData { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            ("SAMPLE TEXT" as NSString).draw(
                at: CGPoint(x: 100, y: 180),
                withAttributes: [.font: UIFont.systemFont(ofSize: 180), .foregroundColor: UIColor.black]
            )
        }
    }

    func testQRTemplatesRoundTripAUnicodeMessageThroughPython() async throws {
        let message = "https://example.org/Привет?note=🍎"
        let code = try await preview("ios-qr-create", input: message)
        guard case let .file(data, name, type) = code else { return XCTFail("Expected a PNG") }
        XCTAssertEqual(name, "code.png")
        XCTAssertEqual(type, .png)
        XCTAssertTrue(data.starts(with: [0x89, 0x50, 0x4e, 0x47]))
        let result = try await preview("ios-qr-read", photo: data)
        XCTAssertEqual(result.text, message)
    }

    func testImagePreviewsRecognizeTextInspectAndResize() async throws {
        let image = fixture()
        let text = try await preview("ios-ocr", photo: image)
        XCTAssertTrue(text.text?.localizedCaseInsensitiveContains("sample") == true, text.text ?? "")
        let missing = try await preview("ios-qr-read", photo: image)
        XCTAssertEqual(missing.text, "No readable QR codes found.")
        let info = try await preview("ios-photo", photo: image)
        XCTAssertTrue(info.text?.contains("1800 × 600") == true)
        XCTAssertTrue(info.text?.contains("public.png") == true)
        let output = try await preview("ios-resize", photo: image)
        guard case let .file(jpeg, name, type) = output else { return XCTFail("Expected a JPEG") }
        XCTAssertEqual(name, "resized.jpg")
        XCTAssertEqual(type, .jpeg)
        let result = try XCTUnwrap(UIImage(data: jpeg)?.cgImage)
        XCTAssertEqual(result.width, 1280)
        XCTAssertEqual(Double(result.height), 1280 / 3.0, accuracy: 1)
    }

    func testResizeRespectsOrientationAndDoesNotCopyPhotoMetadata() async throws {
        let source = try XCTUnwrap(UIImage(data: fixture())?.cgImage)
        let data = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil))
        let properties: [CFString: Any] = [
            kCGImagePropertyOrientation: 6,
            kCGImagePropertyGPSDictionary: [
                kCGImagePropertyGPSLatitude: 10, kCGImagePropertyGPSLatitudeRef: "N",
                kCGImagePropertyGPSLongitude: 15, kCGImagePropertyGPSLongitudeRef: "E"
            ] as [CFString: Any],
        ]
        CGImageDestinationAddImage(destination, source, properties as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        let encoded = (data as Data).base64EncodedString()
        let info = try await ScriptMedia("media.image_info", ["data": encoded]).result()
        let details = try XCTUnwrap(JSONSerialization.jsonObject(with: info) as? [String: Any])
        XCTAssertEqual(details["width"] as? Int, 600)
        XCTAssertEqual(details["height"] as? Int, 1800)
        XCTAssertEqual(details["bytes"] as? Int, data.length)
        XCTAssertEqual(Set(details.keys), ["width", "height", "bytes", "type"])
        let result = try await ScriptMedia("media.resize", ["data": encoded, "max_side": 300, "quality": 0.9]).result()
        let jpeg = try JSONDecoder().decode(Data.self, from: result)
        let resized = try XCTUnwrap(CGImageSourceCreateWithData(jpeg as CFData, nil))
        let metadata = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(resized, 0, nil) as? [CFString: Any])
        XCTAssertEqual(metadata[kCGImagePropertyPixelWidth] as? Int, 100)
        XCTAssertEqual(metadata[kCGImagePropertyPixelHeight] as? Int, 300)
        XCTAssertNil(metadata[kCGImagePropertyGPSDictionary])
    }

    func testRejectsInvalidInputsAndRespectsCancellation() async throws {
        XCTAssertThrowsError(try ScriptMedia("media.make_qr", ["text": ""]))
        XCTAssertThrowsError(try ScriptMedia("media.make_qr", ["text": String(repeating: "😀", count: 501)]))
        XCTAssertThrowsError(try ScriptMedia("media.read_qr", ["path": "/tmp/a.jpg"]))
        XCTAssertThrowsError(try ScriptMedia("media.pick_asset", [:]))
        XCTAssertThrowsError(try ScriptMedia("media.resize", ["data": "abc", "max_side": 4097, "quality": 1.0]))
        XCTAssertThrowsError(try ScriptMedia("media.resize", ["data": "abc", "max_side": 64, "quality": -0.1]))
        do {
            _ = try await ScriptMedia("media.recognize_text", ["data": "aGk="]).result()
            XCTFail("A text file was accepted as an image")
        } catch is ScriptBridgeError {}
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await ScriptMedia("media.make_qr", ["text": "test"]).result()
        }
        do {
            _ = try await task.value
            XCTFail("Cancelled request ran")
        } catch is CancellationError {}
    }
}
