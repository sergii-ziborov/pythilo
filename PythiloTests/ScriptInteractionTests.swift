import UIKit
import XCTest
@testable import Pythilo

@MainActor
final class ScriptInteractionTests: XCTestCase {
    private var session: RunSession { .shared }

    private func wait(_ condition: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(20)
        while !condition() {
            guard Date() < deadline else {
                XCTFail("Timed out waiting for Python or UIKit. \(session.output.map(\.text).joined())")
                throw CancellationError()
            }
            try await Task.sleep(for: .milliseconds(20))
        }
    }

    private func run(_ script: String, stopAtAlert: Bool = false) async throws {
        try await wait { session.pythonVersion != nil && session.phase == .idle }
        let root = FileManager.default.temporaryDirectory.appending(path: "interaction-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appending(path: "main.py")
        try script.write(to: file, atomically: true, encoding: .utf8)
        session.clearOutput()
        let id = try XCTUnwrap(session.submit([
            "kind": "script", "path": file.path, "root": root.path, "cwd": root.path
        ], label: "Script interactions", localScript: true))
        defer { if session.activeRunID == id { session.stop() } }
        if stopAtAlert {
            try await wait {
                guard let alert = ScriptBridge.presenter as? UIAlertController else { return session.phase == .idle }
                return !alert.isBeingPresented
            }
            let alert = try XCTUnwrap(ScriptBridge.presenter as? UIAlertController, session.output.map(\.text).joined())
            XCTAssertEqual(alert.title, "Script interaction test")
            XCTAssertTrue(alert.textFields?.first?.isSecureTextEntry == true)
            session.stop()
        }
        try await wait { session.lastOutcome?.id == id && session.phase == .idle }
        XCTAssertEqual(session.lastOutcome?.status, stopAtAlert ? "cancelled" : "finished", session.output.map(\.text).joined())
    }

    func testLocalScriptModulesAndPythonistaReturnTypes() async throws {
        // Cross the native bridge for read-only operations. Keep the system
        // pasteboard, speakers and file picker untouched during automated tests.
        try await run("""
        import clipboard, console, dialogs, speech
        from datetime import datetime
        from unittest.mock import patch
        assert isinstance(speech.is_speaking(), bool)
        assert isinstance(console.is_in_background(), bool)
        for rate in (-0.1, 1.1, float("nan")):
            try:
                speech.say("invalid", rate=rate)
            except ValueError:
                pass
            else:
                raise AssertionError(rate)
        with patch.object(speech, "_call") as call:
            speech.say("Hello", "en_US")
            call.assert_called_once_with("speech.say", text="Hello", language="en-US", rate=0.5)
        with patch.object(clipboard, "_call", return_value="🐍") as call:
            clipboard.set("🐍")
            call.assert_called_once_with("clipboard.set", text="🐍")
            assert clipboard.get() == "🐍"
        with patch.object(clipboard, "_call", return_value="YWJj") as call:
            assert clipboard.get_image(1, raw_data=True) == b"abc"
            call.assert_called_once_with("clipboard.get_image", index=1)
            clipboard.set_image(b"abc", "jpeg", 0.5)
            call.assert_called_with("clipboard.set_image", data="YWJj", format="jpeg", quality=0.5)
        with patch.object(dialogs, "_call") as call:
            dialogs.share_image(b"abc")
            call.assert_called_once_with("dialogs.share_image", data="YWJj")
        items = [{"title": "same"}, {"title": "same"}, 99]
        with patch.object(dialogs, "_call", side_effect=[[1], [0, 2], None, None, 0.0, None]):
            assert dialogs.list_dialog(items=items) is items[1]
            assert dialogs.list_dialog(items=items, multiple=True) == [items[0], 99]
            assert dialogs.list_dialog(items=items) is None
            assert dialogs.text_dialog("Notes") is None
            assert dialogs.datetime_dialog() == datetime.fromtimestamp(0)
            assert dialogs.pick_document() is None
        with patch.object(console, "_call", side_effect=[2, ["a", "b"], ["secure"], None]):
            assert dialogs.alert("Choose", "", "a", "b") == 2
            assert console.login_alert("Login") == ("a", "b")
            assert console.secure_input() == "secure"
            try:
                dialogs.input_alert("Name")
            except KeyboardInterrupt:
                pass
            else:
                raise AssertionError("cancel did not interrupt")
        """)
    }

    func testImageValidationAndConversionWithoutChangingPasteboard() throws {
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 2, height: 2))
        let png = renderer.pngData { context in
            UIColor.red.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 2, height: 2))
        }
        try ScriptImage.validate(png)
        let jpeg = try ScriptImage.convert(png.base64EncodedString(), format: "jpeg", quality: 0.75)
        XCTAssertTrue(jpeg.starts(with: [0xff, 0xd8]))
        try ScriptImage.validate(jpeg)
        XCTAssertThrowsError(try ScriptImage.validate(Data("invalid".utf8)))
        XCTAssertThrowsError(try ScriptImage.decode(".."))
    }

    func testStopDismissesSecurePromptAndAllowsAnotherRun() async throws {
        guard ScriptBridge.presenter != nil else { throw XCTSkip("A foreground window is required for a UIKit prompt.") }
        try await run("import dialogs; dialogs.password_alert('Script interaction test')", stopAtAlert: true)
        try await wait { !(ScriptBridge.presenter is UIAlertController) }
        try await run("import console; assert not console.is_in_background()")
    }
}
