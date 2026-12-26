import ContactsUI
import PhotosUI
import UserNotifications
import XCTest
@testable import Pythilo

@MainActor
final class ScriptServicesTests: XCTestCase {
    private func temporaryFolder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appending(path: "services-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    func testNotificationRequestsAreScopedToProjectAcrossRenames() throws {
        let root = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let project = root.appending(path: "project")
        let renamed = root.appending(path: "renamed")
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: false)
        let first = try ScriptNotifications(root: project.path)
        let other = try ScriptNotifications(root: root.path)
        let link = "pythilo://run?project=project&script=main.py&arg=hello"
        let request = try first.request([
            "message": "Check your data", "delay": 120.0, "identifier": "daily", "action_url": link, "sound_name": "default",
        ])
        XCTAssertTrue(request.identifier.hasPrefix(ScriptNotifications.prefix))
        XCTAssertFalse(request.identifier.hasPrefix(other.namespace))
        XCTAssertEqual(request.content.userInfo["action_url"] as? String, link)
        XCTAssertEqual(request.content.body, "Check your data")
        XCTAssertNotNil(request.content.sound)
        XCTAssertEqual((request.trigger as? UNTimeIntervalNotificationTrigger)?.timeInterval, 120)
        try FileManager.default.moveItem(at: project, to: renamed)
        XCTAssertEqual(try ScriptNotifications(root: renamed.path).identifier("daily"), request.identifier)
    }

    func testNotificationValidationBeforePromptingForAccess() throws {
        let service = try ScriptNotifications(root: FileManager.default.temporaryDirectory.path)
        let calendar = try service.request(["title": "Meeting", "trigger": ["hour": 12, "minute": 15, "repeats": true]])
        let trigger = try XCTUnwrap(calendar.trigger as? UNCalendarNotificationTrigger)
        XCTAssertTrue(trigger.repeats)
        XCTAssertEqual(trigger.dateComponents.minute, 15)
        XCTAssertNil(try service.request(["message": "Now"]).trigger)
        XCTAssertThrowsError(try service.request(["message": "Bad time", "trigger": ["hour": 32]]))
        XCTAssertThrowsError(try service.request(["message": "Bad time", "trigger": ["repeats": true]]))
        XCTAssertThrowsError(try service.request(["message": "Bad time", "delay": -1.0]))
        XCTAssertThrowsError(try service.request(["message": "Bad time", "delay": Double.nan]))
        XCTAssertThrowsError(try service.request(["identifier": "", "message": "Bad ID"]))
        for url in ["https://run", "pythilo://join", "pythilo://open@other", "pythilo://run/extra", "pythilo://open#code"] {
            XCTAssertThrowsError(try service.request(["message": "Unsafe link", "action_url": url]))
        }
    }

    func testOnlySelectedContactFieldsCrossTheBridge() {
        let contact = CNMutableContact()
        contact.givenName = "Alex"
        contact.familyName = "Example"
        contact.phoneNumbers = [CNLabeledValue(label: CNLabelPhoneNumberMobile, value: CNPhoneNumber(stringValue: "5550101"))]
        contact.emailAddresses = [CNLabeledValue(label: CNLabelWork, value: "alex@example.org")]
        let snapshot = ScriptContactPicker.snapshot(contact)
        XCTAssertEqual(snapshot["first_name"] as? String, "Alex")
        XCTAssertEqual(snapshot["last_name"] as? String, "Example")
        XCTAssertEqual(snapshot["phone"] as? [[String]], [[CNLabelPhoneNumberMobile, "5550101"]])
        XCTAssertEqual(snapshot["email"] as? [[String]], [[CNLabelWork, "alex@example.org"]])
        XCTAssertEqual(Set(snapshot.keys), ["first_name", "middle_name", "last_name", "full_name", "organization", "phone", "email"])
    }

    #if targetEnvironment(simulator)
    func testCancellingSystemPickersDismissesWithoutSelection() async throws {
        let session = RunSession.shared
        let ready = Date().addingTimeInterval(20)
        while session.phase != .idle || session.pythonVersion == nil || ScriptBridge.presenter?.viewIfLoaded?.window == nil {
            guard Date() < ready else { throw XCTSkip("A foreground test window is required.") }
            try await Task.sleep(for: .milliseconds(25))
        }
        let root = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let path = root.appending(path: "picker.py")
        for statement in ["import contacts; contacts.pick_person()", "import photos; photos.pick_asset()"] {
            let presenter = try await ScriptBridge.pickerPresenter()
            try statement.write(to: path, atomically: true, encoding: .utf8)
            session.clearOutput()
            let id = try XCTUnwrap(session.submit(
                ["kind": "script", "path": path.path, "root": root.path, "cwd": root.path],
                label: "Picker cancellation", localScript: true
            ))
            defer { if session.activeRunID == id { session.stop() } }
            let deadline = Date().addingTimeInterval(12)
            while session.phase != .idle && (presenter.presentedViewController?.isBeingPresented ?? true) && Date() < deadline {
                try await Task.sleep(for: .milliseconds(25))
            }
            let output = session.output.map(\.text).joined()
            let picker = try XCTUnwrap(presenter.presentedViewController, statement + output)
            XCTAssertTrue(picker is CNContactPickerViewController || picker is PHPickerViewController, String(describing: picker))
            session.stop()
            let dismissDeadline = Date().addingTimeInterval(6)
            while session.phase != .idle || presenter.presentedViewController != nil {
                guard Date() < dismissDeadline else { return XCTFail("Picker didn't dismiss on Stop: " + statement) }
                try await Task.sleep(for: .milliseconds(25))
            }
            XCTAssertEqual(session.lastOutcome?.id, id)
            XCTAssertEqual(session.lastOutcome?.status, "cancelled", session.output.map(\.text).joined())
        }
    }
    #endif

    /// Exercise the modules in CPython without requesting a system permission
    /// or accessing personal data on the test device.
    func testLocalScriptServicesBeforeStartingSensors() async throws {
        let root = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let path = root.appending(path: "main.py")
        try #"""
        import contacts, location, motion, notification, photos
        from unittest.mock import patch
        assert contacts.localized_label("custom") == "custom"
        with patch.object(contacts, "_call", side_effect=[None, {"phone": [["work", "5550101"]]}]):
            assert contacts.pick_person() is None
            assert contacts.pick_person().phone == [("work", "5550101")]
        assert location.get_location() is None
        assert isinstance(location.is_authorized(), bool)
        location.stop_updates()
        assert motion.get_gravity() is None
        assert motion.get_user_acceleration() is None
        assert motion.get_attitude() is None
        assert motion.get_magnetic_field() is None
        motion.stop_updates()
        assert notification.get_scheduled() == []
        try:
            notification.schedule('bad delay', delay=-3)
        except ValueError:
            pass
        else:
            raise AssertionError("Negative delay accepted")
        try:
            notification.schedule('unsupported', action_url='file:///tmp/script.py')
        except RuntimeError:
            pass
        else:
            raise AssertionError("Unsupported notification link accepted")
        with open('selected.png', 'wb') as image:
            image.write(b'\x89PNG')
        data = photos.Asset('selected.png', 'public.png').get_image_data()
        assert data.uti == 'public.png' and data.read() == b'\x89PNG'
        with patch.object(photos, "_call", side_effect=[[], [{"path": "selected.png", "uti": "public.png"}]]):
            assert photos.pick_asset() is None
            assert photos.pick_image(multi=True) == [data.getvalue()]
        print("services ready")
        """#.write(to: path, atomically: true, encoding: .utf8)

        let session = RunSession.shared
        let id = try XCTUnwrap(session.submit(
            ["kind": "script", "path": path.path, "root": root.path, "cwd": root.path],
            label: "script services", localScript: true
        ))
        let deadline = Date().addingTimeInterval(30)
        while session.phase != .idle || session.lastOutcome?.id != id {
            guard Date() < deadline else {
                session.stop()
                return XCTFail("Script service calls did not finish")
            }
            try await Task.sleep(for: .milliseconds(25))
        }
        let output = session.output.map(\.text).joined()
        XCTAssertEqual(session.lastOutcome?.code, 0, output)
        XCTAssertTrue(output.contains("services ready"), output)
    }
}
