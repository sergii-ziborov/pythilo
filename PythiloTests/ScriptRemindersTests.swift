import XCTest
@testable import Pythilo

/// Exercise authorization and validation paths without reading or writing the
/// device's reminders, even when another script already has iOS permission.
@MainActor
final class ScriptRemindersTests: XCTestCase {
    private var sample: [String: Any] {
        ["_projectRoot": "/Projects/Planning", "title": "Pick up parcel", "notes": "Locker 6",
         "priority": 5, "completed": false, "due": 1_803_456_000.0, "alarms": [1_803_455_400.0]]
    }

    func testValidateDraftBeforeEventKit() throws {
        let draft = try ScriptReminderDraft(sample)
        XCTAssertEqual(draft.priority, 5)
        XCTAssertEqual(draft.due?.calendar?.identifier, .gregorian)
        XCTAssertEqual(draft.due?.date?.timeIntervalSince1970, 1_803_456_000)
        XCTAssertEqual(draft.alarms.first?.timeIntervalSince1970, 1_803_455_400)
        let invalid: [String: Any] = [
            "priority": 10, "title": "  ", "due": Double.infinity, "url": "javascript:alert(1)",
            "identifier": "existing", "alarms": [Double.nan],
        ]
        for (key, value) in invalid {
            var fields = sample
            fields[key] = value
            XCTAssertThrowsError(try ScriptReminderDraft(fields), key)
        }
    }

    func testDeniedAccessIsRememberedOnlyForThisRun() async throws {
        var prompts: [String] = []
        for _ in 0..<2 {
            let service = ScriptReminders { name in prompts.append(name); return false }
            for op in ["reminders.create", "reminders.list"] {
                do {
                    _ = try await service.handle(op, sample)
                    XCTFail("Denied reminder operation succeeded")
                } catch is ScriptBridgeError { }
            }
        }
        XCTAssertEqual(prompts, ["Planning", "Planning"])
    }

    func testStopDuringApprovalPreventsAccess() async throws {
        let service = ScriptReminders { _ in
            withUnsafeCurrentTask { $0?.cancel() }
            return true
        }
        let job = Task { @MainActor in _ = try await service.handle("reminders.create", sample) }
        do {
            try await job.value
            XCTFail("Cancelled reminder operation succeeded")
        } catch is CancellationError { }
    }

    func testPythonReminderAPIWithoutSystemAccess() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "reminders-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appending(path: "main.py")
        try """
        from datetime import datetime
        import reminders
        from unittest.mock import patch
        calendar = {"title": "Test", "identifier": "local-list"}
        saved = {"identifier": "id", "calendar": calendar}
        snapshot = dict(saved, title="Task", notes="Test", priority=3, due=60, alarms=[0], completed=True, completion=120)
        with patch.object(reminders, "_call", side_effect=[calendar, saved, [snapshot]]) as call:
            tasks = reminders.Calendar.default_calendar()
            reminder = reminders.Reminder(tasks)
            reminder.title = "Task"
            reminder.notes = "Test"
            reminder.due_date = datetime.fromtimestamp(60)
            reminder.alarms = [reminders.Alarm(datetime.fromtimestamp(0))]
            reminder.save()
            assert call.call_args.kwargs["calendar"] == "local-list"
            assert call.call_args.kwargs["alarms"] == [0.0]
            assert call.call_args.kwargs["due"] == 60.0
            completed, = reminders.get_completed_reminders(tasks)
            call.assert_called_with("reminders.list", calendar="local-list", completed=True)
            assert completed.calendar == tasks and completed.completed
            assert completed.completion_date == datetime.fromtimestamp(120)
            assert completed.alarms[0].date == datetime.fromtimestamp(0)
            for row in (reminder, completed):
                try:
                    row.save()
                except RuntimeError:
                    pass
                else:
                    raise AssertionError("Existing reminder was not read-only")
            assert call.call_count == 3
        """.write(to: file, atomically: true, encoding: .utf8)
        let session = RunSession.shared
        let id = try XCTUnwrap(session.submit([
            "kind": "script", "path": file.path, "root": root.path, "cwd": root.path
        ], label: "Reminder API"))
        let deadline = Date().addingTimeInterval(30)
        while session.lastOutcome?.id != id {
            guard Date() < deadline else {
                if session.activeRunID == id { session.stop() }
                XCTFail("Timed out waiting for reminder API test")
                return
            }
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertEqual(session.lastOutcome?.status, "finished", session.output.map(\.text).joined())
    }
}
