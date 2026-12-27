import UIKit

/// The C host releases the GIL before entering this bridge. Only its local job
/// thread waits for UIKit. Stop can cancel a suspended picker from the main actor.
@MainActor
final class ScriptBridge {
    let root: String
    let shortcut: ShortcutRun?
    private var locationApproved = false
    private var keychain: ScriptKeychain?
    private lazy var reminders = ScriptReminders()
    private var pending: Task<Data, Error>?
    private var stopped = false

    init(root: String, shortcut: ShortcutRun?) {
        self.root = root
        self.shortcut = shortcut
    }

    static var presenter: UIViewController? {
        var controller = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive }?.keyWindow?.rootViewController
        while let next = controller?.presentedViewController { controller = next }
        return controller
    }

    nonisolated static func call(_ data: Data) throws -> Data {
        guard pyhost_local_script() != 0, !Thread.isMainThread else {
            throw ScriptBridgeError("Run the script locally on the main Python thread to use iOS services.")
        }
        guard data.count <= 12 * 1024 * 1024 else { throw ScriptBridgeError("This iOS request is too large.") }
        let reply = DispatchSemaphore(value: 0)
        nonisolated(unsafe) var result: Result<Data, Error> = .failure(ScriptBridgeError("The script has stopped."))
        Task { @MainActor in
            defer { reply.signal() }
            guard let bridge = RunSession.shared.scriptBridge, !bridge.stopped else { return }
            let task = Task { @MainActor in try await bridge.handle(data) }
            bridge.pending = task
            result = await task.result
            bridge.pending = nil
        }
        reply.wait()
        return try result.get()
    }

    func finish(cancelled: Bool) {
        guard !stopped else { return }
        stopped = true
        pending?.cancel()
        if cancelled { ScriptInteractions.stopSpeaking() }
        ScriptServices.finish()
    }

    private func handle(_ data: Data) async throws -> Data {
        try Task.checkCancellation()
        guard let pair = try JSONSerialization.jsonObject(with: data) as? [Any], pair.count == 2,
              let op = pair.first as? String, var arguments = pair.last as? [String: Any] else {
            throw ScriptBridgeError("Invalid iOS request.")
        }
        arguments["_projectRoot"] = root
        let value: Any
        if op == "shortcuts.active" {
            value = shortcut != nil
        } else if op.hasPrefix("media.") {
            // Only transforms the bytes supplied by the script. No picker,
            // file access or other interactive service runs in a Shortcut.
            return try await ScriptMedia(op, arguments).result()
        } else if let shortcut {
            // An unattended action has no presenter or interactive permissions.
            if op == "console.background" { value = true }
            else { value = try shortcut.setResult(op, arguments) }
        } else if op.hasPrefix("reminders.") {
            value = try await reminders.handle(op, arguments)
        } else if op.hasPrefix("keychain.") {
            guard let service = arguments["service"] as? String, let account = arguments["account"] as? String,
                  (1...512).contains(service.utf8.count), (1...512).contains(account.utf8.count) else {
                throw ScriptBridgeError("Supply a service and account of up to 512 bytes each.")
            }
            if keychain == nil {
                let project = URL(filePath: root).lastPathComponent
                let answer = try await ScriptInteractions.handle("console.alert", [
                    "title": "Allow access to project passwords?",
                    "message": "This script can read, save and delete passwords stored by scripts in \(project) during this run.",
                    "buttons": ["Allow Once"], "fields": []
                ])
                guard answer as? Int == 1 else { throw ScriptBridgeError("Keychain access was cancelled.") }
                keychain = try ScriptKeychain(root: root)
            }
            guard let keychain else { throw ScriptBridgeError("Keychain unavailable.") }
            let password = arguments["password"] as? String
            try Task.checkCancellation()
            let result = try await Task.detached {
                try keychain.perform(op, service: service, account: account, password: password)
            }.value
            value = result as Any? ?? NSNull()
        } else if op == "shortcuts.open_url" {
            guard let text = arguments["url"] as? String,
                  let url = URL(string: text), let scheme = url.scheme?.lowercased(),
                  !["file", "data", "javascript", "about", "blob"].contains(scheme),
                  Self.presenter != nil else { throw ScriptBridgeError("Use an app or web URL while Pythilo is open.") }
            value = await UIApplication.shared.open(url)
        } else if op.hasPrefix("shortcuts.") {
            throw ScriptBridgeError("Return results from a Run Pythilo Script action in Shortcuts.")
        } else if ["clipboard", "console", "speech", "dialogs"].contains(op.split(separator: ".").first ?? "") {
            value = try await ScriptInteractions.handle(op, arguments)
        } else {
            if op == "location.start_updates", !locationApproved {
                let project = URL(filePath: root).lastPathComponent
                let answer = try await ScriptInteractions.handle("console.alert", [
                    "title": "Allow this script to read your location?",
                    "message": "Only allow scripts you trust. Access for \(project) ends when this run finishes.",
                    "buttons": ["Allow Once"], "fields": []
                ])
                guard answer as? Int == 1 else { throw ScriptBridgeError("Location access was cancelled.") }
                locationApproved = true
            }
            value = try await ScriptServices.handle(op, arguments)
        }
        try Task.checkCancellation()
        return try JSONSerialization.data(withJSONObject: value, options: .fragmentsAllowed)
    }
}
