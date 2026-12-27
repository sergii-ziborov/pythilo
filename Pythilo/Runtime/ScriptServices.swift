import ContactsUI
import CoreLocation
import CoreMotion
import Observation
import PhotosUI
import UIKit
import UniformTypeIdentifiers
@preconcurrency import UserNotifications

/// A tap can launch the app before RootView is ready to receive a URL.
@MainActor @Observable
final class ScriptNotificationLinks {
    static let shared = ScriptNotificationLinks()
    var pending: URL?
}

@MainActor
enum ScriptServices {
    private static let notifications = ScriptNotificationDelegate()
    private static var location: ScriptLocation?
    private static var motion: CMMotionManager?
    private static var photos: ScriptPhotoPicker?

    static func install() {
        let center = UNUserNotificationCenter.current()
        if center.delegate == nil { center.delegate = notifications }
    }

    /// A preview only receives a temporary copy of the photo picked here.
    /// Its picker and cleanup are independent of any running script.
    static func pickPreviewPhoto() async throws -> ShortcutRun.File? {
        let picker = ScriptPhotoPicker()
        defer { picker.finish() }
        guard let selected = try await picker.select(multi: false).first,
              let path = selected["path"] else { return nil }
        let type = selected["uti"].flatMap { UTType($0) }
        let data = try await Task.detached(priority: .userInitiated) {
            let file = try FileHandle(forReadingFrom: URL(filePath: path))
            defer { try? file.close() }
            let data = try file.read(upToCount: ShortcutRun.fileLimit + 1) ?? Data()
            try ScriptImage.validate(data)
            return data
        }.value
        try Task.checkCancellation()
        return .init(data: data, filename: "photo." + (type?.preferredFilenameExtension ?? "img"), type: type)
    }

    static func handle(_ op: String, _ arguments: [String: Any]) async throws -> Any {
        try Task.checkCancellation()
        if op.hasPrefix("notification.") {
            guard let root = arguments["_projectRoot"] as? String else { throw ScriptBridgeError("Open a project first.") }
            return try await ScriptNotifications(root: root).handle(op, arguments)
        }
        switch op {
        case "location.start_updates":
            let service = location ?? ScriptLocation()
            location = service
            try await service.start()
        case "location.is_authorized":
            return ScriptLocation.authorized(CLLocationManager().authorizationStatus)
        case "location.get_location":
            if let reading = location?.reading { return reading }
        case "location.stop_updates":
            location?.stop()
            location = nil
        case "motion.start_updates":
            let manager = motion ?? CMMotionManager()
            guard manager.isDeviceMotionAvailable else { throw ScriptBridgeError("Device motion is unavailable on this device.") }
            manager.deviceMotionUpdateInterval = 1.0 / 50
            if !manager.isDeviceMotionActive {
                let frames = CMMotionManager.availableAttitudeReferenceFrames()
                manager.startDeviceMotionUpdates(using: frames.contains(.xArbitraryCorrectedZVertical)
                                                 ? .xArbitraryCorrectedZVertical : .xArbitraryZVertical)
            }
            motion = manager
        case "motion.stop_updates":
            motion?.stopDeviceMotionUpdates()
            motion = nil
        case "motion.get_gravity", "motion.get_user_acceleration", "motion.get_attitude", "motion.get_magnetic_field":
            guard let data = motion?.deviceMotion else { return NSNull() }
            if op == "motion.get_attitude" { return [data.attitude.roll, data.attitude.pitch, data.attitude.yaw] }
            if op == "motion.get_magnetic_field" {
                let magnetic = data.magneticField
                return [magnetic.field.x, magnetic.field.y, magnetic.field.z, Int(magnetic.accuracy.rawValue)] as [Any]
            }
            let vector = op == "motion.get_gravity" ? data.gravity : data.userAcceleration
            return [vector.x, vector.y, vector.z]
        case "contacts.pick_person":
            return try await ScriptContactPicker().select()
        case "contacts.localized_label":
            guard let label = arguments["label"] as? String else { throw ScriptBridgeError("Expected a contact label.") }
            return CNLabeledValue<NSString>.localizedString(forLabel: label)
        case "photos.pick_asset":
            let picker = photos ?? ScriptPhotoPicker()
            photos = picker
            return try await picker.select(multi: arguments["multi"] as? Bool == true)
        default:
            throw ScriptBridgeError("Unknown iOS operation: \(op)")
        }
        return NSNull()
    }

    static func finish() {
        location?.stop()
        location = nil
        motion?.stopDeviceMotionUpdates()
        motion = nil
        photos?.finish()
        photos = nil
    }
}

extension ScriptBridge {
    /// A system picker may return its selection while it is still animating out.
    static func pickerPresenter() async throws -> UIViewController {
        for _ in 0..<50 {
            guard let top = Self.presenter, top.isBeingDismissed || top.isBeingPresented || top is UIAlertController else { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        guard let presenter = Self.presenter, presenter.viewIfLoaded?.window != nil,
              !presenter.isBeingDismissed, !presenter.isBeingPresented, presenter.presentedViewController == nil,
              !(presenter is UIAlertController), !(presenter is UIActivityViewController),
              !(presenter is UIDocumentPickerViewController), !(presenter is PHPickerViewController),
              !(presenter is CNContactPickerViewController) else {
            throw ScriptBridgeError("Return to Pythilo and close other dialogs first.")
        }
        return presenter
    }
}

/// Use a folder's file number so that renaming it (or moving the app container
/// during an update) doesn't disassociate its notifications from the project.
struct ScriptNotifications {
    static let prefix = "pythilo.script."
    let namespace: String

    init(root: String) throws {
        let attributes = try FileManager.default.attributesOfItem(atPath: root)
        guard let number = attributes[.systemFileNumber] as? NSNumber else {
            throw ScriptBridgeError("The project folder has no file identifier.")
        }
        namespace = Self.prefix + number.stringValue + "."
    }

    static func actionURL(_ text: String) -> URL? {
        guard let url = URL(string: text), (try? ScriptLink.parse(url)) != nil else { return nil }
        return url
    }

    func identifier(_ value: String) throws -> String {
        guard (1...160).contains(value.utf8.count), !value.utf8.contains(0) else {
            throw ScriptBridgeError("Use a notification identifier of 1 to 160 UTF-8 bytes without NUL.")
        }
        return namespace + value
    }

    func request(_ arguments: [String: Any]) throws -> UNNotificationRequest {
        let identifier = try identifier(arguments["identifier"] as? String ?? UUID().uuidString)
        let content = UNMutableNotificationContent()
        content.title = arguments["title"] as? String ?? ""
        content.subtitle = arguments["subtitle"] as? String ?? ""
        content.body = arguments["message"] as? String ?? ""
        guard !content.title.isEmpty || !content.body.isEmpty else { throw ScriptBridgeError("Supply a notification message or title.") }
        if let sound = arguments["sound_name"] as? String {
            guard sound == "default" else { throw ScriptBridgeError("Only the default notification sound is supported.") }
            content.sound = .default
        }
        if let text = arguments["action_url"] as? String {
            guard let url = Self.actionURL(text) else { throw ScriptBridgeError("Use a pythilo://open or pythilo://run script link.") }
            content.userInfo = ["action_url": url.absoluteString]
        }
        let delay = arguments["delay"] as? Double ?? 0
        guard (0...315_360_000).contains(delay) else { throw ScriptBridgeError("Use a delay from zero to ten years, in seconds.") }
        let trigger: UNNotificationTrigger?
        if let calendar = arguments["trigger"] as? [String: Any] {
            guard delay == 0 else { throw ScriptBridgeError("Specify either delay or a calendar trigger.") }
            trigger = try Self.calendarTrigger(calendar)
        } else {
            trigger = delay > 0 ? UNTimeIntervalNotificationTrigger(timeInterval: delay, repeats: false) : nil
        }
        return UNNotificationRequest(identifier: identifier, content: content, trigger: trigger)
    }

    private static func calendarTrigger(_ fields: [String: Any]) throws -> UNCalendarNotificationTrigger {
        let ranges: [String: (Calendar.Component, ClosedRange<Int>)] = [
            "year": (.year, 1...9999), "month": (.month, 1...12), "day": (.day, 1...31), "weekday": (.weekday, 1...7),
            "hour": (.hour, 0...23), "minute": (.minute, 0...59), "second": (.second, 0...59),
            "quarter": (.quarter, 1...4), "weekday_ordinal": (.weekdayOrdinal, 1...5),
            "week_of_month": (.weekOfMonth, 1...6), "week_of_year": (.weekOfYear, 1...53),
        ]
        var date = DateComponents()
        guard fields.keys.contains(where: { $0 != "repeats" }) else { throw ScriptBridgeError("Supply a calendar date or time.") }
        for (key, value) in fields where key != "repeats" {
            guard let (component, range) = ranges[key], let integer = value as? Int, range.contains(integer) else {
                throw ScriptBridgeError("Invalid calendar notification field: \(key)")
            }
            date.setValue(integer, for: component)
        }
        let trigger = UNCalendarNotificationTrigger(dateMatching: date, repeats: fields["repeats"] as? Bool ?? false)
        guard trigger.nextTriggerDate() != nil else { throw ScriptBridgeError("This notification has no future delivery date.") }
        return trigger
    }

    @MainActor
    func handle(_ op: String, _ arguments: [String: Any]) async throws -> Any {
        let center = UNUserNotificationCenter.current()
        switch op {
        case "notification.schedule":
            let request = try request(arguments)
            guard try await center.requestAuthorization(options: [.alert, .sound]) else {
                throw ScriptBridgeError("Notifications are disabled for Pythilo in Settings.")
            }
            try Task.checkCancellation()
            try await center.add(request)
            return String(request.identifier.dropFirst(namespace.count))
        case "notification.cancel", "notification.remove_delivered":
            let key = try identifier(arguments["identifier"] as? String ?? "")
            if op == "notification.cancel" { center.removePendingNotificationRequests(withIdentifiers: [key]) }
            else { center.removeDeliveredNotifications(withIdentifiers: [key]) }
        case "notification.cancel_all", "notification.get_scheduled":
            let keys = await center.pendingNotificationRequests().map(\.identifier).filter { $0.hasPrefix(namespace) }
            if op == "notification.get_scheduled" { return keys.map { String($0.dropFirst(namespace.count)) } }
            try Task.checkCancellation()
            center.removePendingNotificationRequests(withIdentifiers: keys)
        case "notification.remove_all_delivered":
            let keys = await center.deliveredNotifications().map(\.request.identifier).filter { $0.hasPrefix(namespace) }
            try Task.checkCancellation()
            center.removeDeliveredNotifications(withIdentifiers: keys)
        default:
            throw ScriptBridgeError("Unknown notification operation.")
        }
        return NSNull()
    }
}

private final class ScriptNotificationDelegate: NSObject, UNUserNotificationCenterDelegate {
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        notification.request.identifier.hasPrefix(ScriptNotifications.prefix) ? [.banner, .list, .sound] : []
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let request = response.notification.request
        guard response.actionIdentifier == UNNotificationDefaultActionIdentifier,
              request.identifier.hasPrefix(ScriptNotifications.prefix),
              let text = request.content.userInfo["action_url"] as? String,
              let url = ScriptNotifications.actionURL(text) else { return }
        await MainActor.run { ScriptNotificationLinks.shared.pending = url }
    }
}

@MainActor
private final class ScriptLocation: NSObject, @preconcurrency CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    private var last: CLLocation?

    static func authorized(_ status: CLAuthorizationStatus) -> Bool {
        status == .authorizedWhenInUse || status == .authorizedAlways
    }

    func start() async throws {
        manager.delegate = self
        if manager.authorizationStatus == .notDetermined {
            _ = try await ScriptBridge.pickerPresenter()
            try Task.checkCancellation()
            manager.requestWhenInUseAuthorization()
            let deadline = ContinuousClock.now.advanced(by: .seconds(90))
            while manager.authorizationStatus == .notDetermined {
                guard ContinuousClock.now < deadline else { throw ScriptBridgeError("Location permission timed out.") }
                try await Task.sleep(for: .milliseconds(100))
            }
        }
        try Task.checkCancellation()
        guard Self.authorized(manager.authorizationStatus) else { throw ScriptBridgeError("Location access is disabled in Settings.") }
        manager.startUpdatingLocation()
    }

    func stop() {
        manager.stopUpdatingLocation()
        manager.delegate = nil
        last = nil
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        last = locations.last
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        if (error as? CLError)?.code != .locationUnknown { last = nil }
    }

    var reading: [String: Double]? {
        guard Self.authorized(manager.authorizationStatus), let last, last.horizontalAccuracy >= 0 else { return nil }
        return [
            "latitude": last.coordinate.latitude, "longitude": last.coordinate.longitude, "timestamp": last.timestamp.timeIntervalSince1970,
            "altitude": last.altitude, "horizontal_accuracy": last.horizontalAccuracy, "vertical_accuracy": last.verticalAccuracy,
            "speed": last.speed, "course": last.course,
        ]
    }
}

/// The system picker grants access only to the chosen items. Copy one file at a
/// time off the main thread, without holding a second base64 copy in the bridge.
@MainActor
private final class ScriptPhotoPicker: NSObject, PHPickerViewControllerDelegate, UIAdaptivePresentationControllerDelegate {
    private let directory = FileManager.default.temporaryDirectory.appending(path: "picked-\(UUID().uuidString)")
    private var continuation: CheckedContinuation<[[String: String]], Error>?
    private var picker: PHPickerViewController?
    private var progress: Progress?
    private var remaining = ArraySlice<PHPickerResult>()
    private var files = [[String: String]]()

    func select(multi: Bool) async throws -> [[String: String]] {
        guard continuation == nil else { throw ScriptBridgeError("The photo picker is already open.") }
        let presenter = try await ScriptBridge.pickerPresenter()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return try await withTaskCancellationHandler {
            try Task.checkCancellation()
            return try await withCheckedThrowingContinuation { continuation in
                self.continuation = continuation
                var config = PHPickerConfiguration()
                config.filter = .images
                config.selectionLimit = multi ? 10 : 1
                if multi { config.selection = .ordered }
                config.preferredAssetRepresentationMode = .current
                let picker = PHPickerViewController(configuration: config)
                picker.delegate = self
                self.picker = picker
                presenter.present(picker, animated: true) { [weak self] in
                    // Contacts and Photos can prepare their remote view asynchronously.
                    // Stop can arrive before UIKit attaches the presentation controller.
                    if self?.continuation == nil, !picker.isBeingDismissed { picker.dismiss(animated: false) }
                    else { picker.presentationController?.delegate = self }
                }
                Task { @MainActor [weak self, weak picker] in
                    try? await Task.sleep(for: .seconds(8))
                    guard let self, let picker, self.picker === picker, picker.presentingViewController == nil,
                          picker.viewIfLoaded?.window == nil else { return }
                    self.complete(.failure(ScriptBridgeError("The photo picker could not be presented.")))
                }
            }
        } onCancel: {
            Task { @MainActor [weak self] in self?.finish() }
        }
    }

    func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
        if presentationController.presentedViewController === picker { complete(.success([])) }
    }

    func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
        guard self.picker === picker else { return }
        self.picker = nil
        remaining = results[...]
        picker.dismiss(animated: true) { [weak self] in self?.copyNext() }
    }

    private func copyNext() {
        guard continuation != nil else { return }
        guard let result = remaining.popFirst() else { return complete(.success(files)) }
        let provider = result.itemProvider
        guard let type = provider.registeredContentTypes.first(where: { $0.conforms(to: .image) }) else {
            return complete(.failure(ScriptBridgeError("The selected item has no readable image.")))
        }
        let destination = directory.appending(path: UUID().uuidString)
        let identifier = type.identifier
        progress = provider.loadFileRepresentation(forTypeIdentifier: identifier) { [weak self] url, error in
            do {
                guard let url else { throw error ?? ScriptBridgeError("The selected photo could not be read.") }
                // The provider deletes the file when this callback returns.
                try FileManager.default.copyItem(at: url, to: destination)
                Task { @MainActor [weak self] in
                    guard let self, self.continuation != nil else { return }
                    self.files.append(["path": destination.path, "uti": identifier])
                    self.copyNext()
                }
            } catch {
                Task { @MainActor [weak self] in self?.complete(.failure(error)) }
            }
        }
    }

    private func complete(_ result: Result<[[String: String]], Error>) {
        picker = nil
        progress = nil
        files = []
        remaining = []
        continuation?.resume(with: result)
        continuation = nil
    }

    func finish() {
        picker?.dismiss(animated: false)
        progress?.cancel()
        complete(.failure(CancellationError()))
        try? FileManager.default.removeItem(at: directory)
    }
}

/// The contact picker supplies a one-time snapshot. No store, contact
/// identifier or permission to enumerate the user's address book is needed.
@MainActor
final class ScriptContactPicker: NSObject, @preconcurrency CNContactPickerDelegate, UIAdaptivePresentationControllerDelegate {
    private var picker: CNContactPickerViewController?
    private var continuation: CheckedContinuation<Void, Error>?
    private var selection: Any = NSNull()

    func select() async throws -> Any {
        let presenter = try await ScriptBridge.pickerPresenter()
        try await withTaskCancellationHandler {
            try Task.checkCancellation()
            try await withCheckedThrowingContinuation { continuation in
                self.continuation = continuation
                let picker = CNContactPickerViewController()
                picker.delegate = self
                self.picker = picker
                presenter.present(picker, animated: true) { [weak self] in
                    // Contacts and Photos can prepare their remote view asynchronously.
                    // Stop can arrive before UIKit attaches the presentation controller.
                    if self?.continuation == nil, !picker.isBeingDismissed { picker.dismiss(animated: false) }
                    else { picker.presentationController?.delegate = self }
                }
                Task { @MainActor [weak self, weak picker] in
                    try? await Task.sleep(for: .seconds(8))
                    guard let self, let picker, self.picker === picker, picker.presentingViewController == nil,
                          picker.viewIfLoaded?.window == nil else { return }
                    self.complete(.failure(ScriptBridgeError("The contact picker could not be presented.")))
                }
            }
        } onCancel: {
            Task { @MainActor [weak self] in
                self?.picker?.dismiss(animated: false)
                self?.complete(.failure(CancellationError()))
            }
        }
        try Task.checkCancellation()
        return selection
    }

    func contactPickerDidCancel(_ picker: CNContactPickerViewController) { complete(.success(())) }

    func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
        complete(.success(()))
    }

    func contactPicker(_ picker: CNContactPickerViewController, didSelect contact: CNContact) {
        selection = Self.snapshot(contact)
        complete(.success(()))
    }

    private func complete(_ result: Result<Void, Error>) {
        picker = nil
        continuation?.resume(with: result)
        continuation = nil
    }

    static func snapshot(_ contact: CNContact) -> [String: Any] {
        // Reading an unfetched property throws an Objective-C exception.
        let given = contact.isKeyAvailable(CNContactGivenNameKey) ? contact.givenName : ""
        let family = contact.isKeyAvailable(CNContactFamilyNameKey) ? contact.familyName : ""
        let middle = contact.isKeyAvailable(CNContactMiddleNameKey) ? contact.middleName : ""
        let organization = contact.isKeyAvailable(CNContactOrganizationNameKey) ? contact.organizationName : ""
        let keys = CNContactFormatter.descriptorForRequiredKeys(for: .fullName)
        let formatted = contact.areKeysAvailable([keys]) ? CNContactFormatter.string(from: contact, style: .fullName) : nil
        let fallback = [given, middle, family].filter { !$0.isEmpty }.joined(separator: " ")
        let phone = contact.isKeyAvailable(CNContactPhoneNumbersKey)
            ? contact.phoneNumbers.map { [$0.label ?? "", $0.value.stringValue] } : []
        let email = contact.isKeyAvailable(CNContactEmailAddressesKey)
            ? contact.emailAddresses.map { [$0.label ?? "", $0.value as String] } : []
        return [
            "first_name": given, "middle_name": middle, "last_name": family,
            "full_name": formatted ?? (fallback.isEmpty ? organization : fallback),
            "organization": organization, "phone": phone, "email": email,
        ]
    }
}
