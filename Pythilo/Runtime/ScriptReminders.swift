import EventKit
import Foundation

/// Validate the complete draft before asking for access or creating an EventKit object.
struct ScriptReminderDraft {
    let title: String
    let notes: String
    let priority: Int
    let completed: Bool
    let url: URL?
    let due: DateComponents?
    let alarms: [Date]

    init(_ arguments: [String: Any]) throws {
        guard let title = arguments["title"] as? String, !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              let notes = arguments["notes"] as? String, let priority = arguments["priority"] as? Int,
              (0...9).contains(priority), let completed = arguments["completed"] as? Bool,
              let alarms = arguments["alarms"] as? [Double], arguments["identifier"] == nil else {
            throw ScriptBridgeError("Provide a new reminder with a title and a priority from 0 to 9.")
        }
        self.title = title
        self.notes = notes
        self.priority = priority
        self.completed = completed
        self.alarms = try alarms.map(Self.date)
        if let raw = arguments["url"], !(raw is NSNull) {
            guard let text = raw as? String, let link = URL(string: text), link.host != nil,
                  ["http", "https"].contains(link.scheme?.lowercased() ?? "") else {
                throw ScriptBridgeError("Use a web URL for a reminder link.")
            }
            url = link
        } else { url = nil }
        if let raw = arguments["due"], !(raw is NSNull) {
            guard let timestamp = raw as? Double else { throw ScriptBridgeError("Use a datetime for the due date.") }
            // EventKit raises an exception for a non-Gregorian calendar, including
            // locales in which the user's current calendar is not Gregorian.
            let calendar = Calendar(identifier: .gregorian)
            due = calendar.dateComponents([.calendar, .timeZone, .year, .month, .day, .hour, .minute, .second],
                                          from: try Self.date(timestamp))
        } else { due = nil }
    }

    private static func date(_ timestamp: Double) throws -> Date {
        guard (-62_135_596_800..<253_402_300_800).contains(timestamp) else {
            throw ScriptBridgeError("Use a date from year 1 through 9999.")
        }
        return Date(timeIntervalSince1970: timestamp)
    }
}

/// One instance per local run. No EventKit object exists until the person
/// approves the project prompt. The only write path creates a fresh EKReminder.
@MainActor
final class ScriptReminders {
    private typealias Record = [String: any Sendable]
    private var store: EKEventStore?
    private var asked = false
    private var authorization: CheckedContinuation<Bool, Error>?
    private var fetch: CheckedContinuation<[Record], Error>?
    private var request: Any?
    private let confirm: (String) async throws -> Bool

    init(confirm: @escaping @MainActor (String) async throws -> Bool = { project in
        let answer = try await ScriptInteractions.handle("console.alert", [
            "title": "Allow this script to use Reminders?",
            "message": "During this run, the script in \(project) can read all your reminder lists and add new reminders. Only allow scripts you trust.",
            "buttons": ["Allow Once"], "fields": []
        ])
        return answer as? Int == 1
    }) {
        self.confirm = confirm
    }

    func handle(_ op: String, _ arguments: [String: Any]) async throws -> Any {
        try Task.checkCancellation()
        guard let root = arguments["_projectRoot"] as? String,
              ["reminders.calendars", "reminders.default", "reminders.calendar", "reminders.list", "reminders.create"].contains(op) else {
            throw ScriptBridgeError("Unknown Reminders operation.")
        }
        let draft = op == "reminders.create" ? try ScriptReminderDraft(arguments) : nil
        let store = try await authorizedStore(project: URL(filePath: root).lastPathComponent)
        try Task.checkCancellation()
        if op == "reminders.calendars" { return store.calendars(for: .reminder).map(Self.list) }
        if op == "reminders.default" {
            guard let calendar = store.defaultCalendarForNewReminders() else { return NSNull() }
            return Self.list(calendar)
        }
        var selected: EKCalendar?
        if let raw = arguments["calendar"], !(raw is NSNull) {
            guard let id = raw as? String, let calendar = store.calendars(for: .reminder).first(where: { $0.calendarIdentifier == id }) else {
                if op == "reminders.calendar" { return NSNull() }
                throw ScriptBridgeError("This reminder list is unavailable.")
            }
            selected = calendar
        }
        if op == "reminders.calendar" {
            guard let selected else { return NSNull() }
            return Self.list(selected)
        }
        if let draft {
            guard let calendar = selected ?? store.defaultCalendarForNewReminders(), calendar.allowsContentModifications else {
                throw ScriptBridgeError("Choose a writable list in Reminders.")
            }
            let item = EKReminder(eventStore: store)
            item.calendar = calendar
            item.title = draft.title
            item.notes = draft.notes
            item.priority = draft.priority
            item.url = draft.url
            if let due = draft.due {
                item.startDateComponents = due
                item.dueDateComponents = due
            }
            for date in draft.alarms { item.addAlarm(EKAlarm(absoluteDate: date)) }
            item.isCompleted = draft.completed
            try Task.checkCancellation()
            try store.save(item, commit: true)
            return Self.snapshot(item)
        }
        let calendars = selected.map { [$0] }
        let predicate: NSPredicate
        switch arguments["completed"] as? Bool {
        case true: predicate = store.predicateForCompletedReminders(withCompletionDateStarting: nil, ending: nil, calendars: calendars)
        case false: predicate = store.predicateForIncompleteReminders(withDueDateStarting: nil, ending: nil, calendars: calendars)
        default: predicate = store.predicateForReminders(in: calendars)
        }
        return try await read(store, predicate)
    }

    private func authorizedStore(project: String) async throws -> EKEventStore {
        if !asked {
            asked = true
            guard try await confirm(project) else { throw ScriptBridgeError("Reminders access was cancelled.") }
            try Task.checkCancellation()
            let candidate = EKEventStore()
            if EKEventStore.authorizationStatus(for: .reminder) == .notDetermined {
                let granted = try await requestAccess(candidate)
                try Task.checkCancellation()
                guard granted else { throw ScriptBridgeError("Reminders access was denied in iOS.") }
            }
            store = candidate
        }
        guard let store, EKEventStore.authorizationStatus(for: .reminder) == .fullAccess else {
            throw ScriptBridgeError("Reminders access is unavailable for this run. Check Pythilo's permissions in Settings.")
        }
        return store
    }

    private func requestAccess(_ store: EKEventStore) async throws -> Bool {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                authorization = continuation
                store.requestFullAccessToReminders { [weak self] granted, error in
                    Task { @MainActor in
                        guard let self, let permission = self.authorization else { return }
                        self.authorization = nil
                        if let error { permission.resume(throwing: error) }
                        else { permission.resume(returning: granted) }
                    }
                }
            }
        } onCancel: {
            Task { @MainActor in
                self.authorization?.resume(throwing: CancellationError())
                self.authorization = nil
            }
        }
    }

    private func read(_ store: EKEventStore, _ predicate: NSPredicate) async throws -> [Record] {
        let rows: [Record] = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                fetch = continuation
                request = store.fetchReminders(matching: predicate) { @Sendable [weak self] reminders in
                    let result = reminders?.map(Self.snapshot)
                    Task { @MainActor in
                        guard let self, let fetch = self.fetch else { return }
                        self.fetch = nil
                        self.request = nil
                        if let result { fetch.resume(returning: result) }
                        else { fetch.resume(throwing: ScriptBridgeError("Unable to read reminders.")) }
                    }
                }
            }
        } onCancel: {
            Task { @MainActor in
                if let request = self.request { self.store?.cancelFetchRequest(request) }
                self.fetch?.resume(throwing: CancellationError())
                self.fetch = nil
                self.request = nil
            }
        }
        try Task.checkCancellation()
        return rows
    }

    private nonisolated static func list(_ calendar: EKCalendar) -> Record {
        ["identifier": calendar.calendarIdentifier, "title": calendar.title]
    }

    private nonisolated static func snapshot(_ item: EKReminder) -> Record {
        var row: Record = [
            "identifier": item.calendarItemIdentifier, "title": item.title ?? "", "priority": item.priority,
            "completed": item.isCompleted, "alarms": (item.alarms ?? []).compactMap { $0.absoluteDate?.timeIntervalSince1970 },
        ]
        row["notes"] = item.notes
        row["url"] = item.url?.absoluteString
        row["calendar"] = item.calendar.map(list)
        row["completion"] = item.completionDate?.timeIntervalSince1970
        if let due = item.dueDateComponents {
            row["due"] = Calendar(identifier: .gregorian).date(from: due)?.timeIntervalSince1970
        }
        return row
    }
}
