import Foundation
import UniformTypeIdentifiers

/// A Shortcuts action owns its input files, result, and stdout. It does not
/// replace a workspace's listeners, clear its output, or interrupt another job.
@MainActor
final class ShortcutRun {
    struct File: Sendable {
        let data: Data
        let filename: String
        let type: UTType?
    }

    enum Output: Sendable {
        case text(String)
        case files([File])
    }

    nonisolated static let fileLimit = 8 * 1024 * 1024
    private static let textLimit = 400_000
    private let wantsFiles: Bool
    private var explicit: Output?
    private var stdout = ""
    private var overflow = false
    private var temporary: URL?
    private var outcome: RunOutcome?

    init(wantsFiles: Bool) { self.wantsFiles = wantsFiles }

    func markOverflow() { overflow = true }

    func append(_ text: String) {
        guard !overflow, stdout.utf8.count + text.utf8.count <= Self.textLimit else { overflow = true; return }
        stdout += text
    }

    func finish(_ result: RunOutcome) {
        outcome = result
        cleanUp()
    }

    private func cleanUp() {
        if let temporary { try? FileManager.default.removeItem(at: temporary) }
        temporary = nil
    }

    func setResult(_ op: String, _ arguments: [String: Any]) throws -> Any {
        switch op {
        case "shortcuts.text":
            guard let text = arguments["text"] as? String, text.utf8.count <= Self.textLimit else {
                throw ScriptBridgeError("Shortcuts text must be at most 400 KB.")
            }
            explicit = .text(text)
        case "shortcuts.files":
            guard wantsFiles else { throw ScriptBridgeError("Use Run Pythilo Script for Files to return files.") }
            guard let items = arguments["files"] as? [[String: Any]], (1...32).contains(items.count) else {
                throw ScriptBridgeError("Return between 1 and 32 files.")
            }
            var remaining = Self.fileLimit
            explicit = .files(try items.map { item in
                guard let name = item["filename"] as? String, ScriptLink.validName(name),
                      let encoded = item["data"] as? String, let data = Data(base64Encoded: encoded),
                      data.count <= remaining else { throw ScriptBridgeError("Use plain file names and up to 8 MiB in total.") }
                remaining -= data.count
                return File(data: data, filename: name, type: (item["uti"] as? String).flatMap { UTType($0) })
            })
        default:
            throw ScriptBridgeError("This service needs an interactive run in Pythilo.")
        }
        return NSNull()
    }

    private func stage(_ files: [File]) throws -> [String] {
        guard !files.isEmpty else { return [] }
        let folder = FileManager.default.temporaryDirectory.appending(path: "shortcut-\(UUID().uuidString)")
        temporary = folder
        var remaining = Self.fileLimit
        return try files.enumerated().map { index, file in
            guard index < 32, ScriptLink.validName(file.filename), file.data.count <= remaining else {
                throw ScriptBridgeError("Choose up to 32 files with plain names and up to 8 MiB in total.")
            }
            remaining -= file.data.count
            let directory = folder.appending(component: String(index))
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let target = directory.appending(component: file.filename)
            try file.data.write(to: target, options: .atomic)
            return target.path
        }
    }

    func execute(_ link: ScriptLink, files: [File] = [], root: URL, timeout: Duration = .seconds(20)) async throws -> Output {
        let session = RunSession.shared
        try Task.checkCancellation()
        guard !session.isAnythingRunning else { throw ScriptBridgeError("Python is busy. Try again after the current run ends.") }
        guard session.hostError == nil else { throw ScriptBridgeError("Python could not start.") }
        let project = try link.resolve(in: root)
        guard !ProjectDependencies.refresh(project).contains(where: { !ContentStore.shared.ready($0) }) else {
            throw ScriptBridgeError("Open Project downloads in Pythilo and download this project's packages first.")
        }
        var submitted = false
        defer { if !submitted { cleanUp() } }
        let args = try link.arguments + stage(files)
        let job: [String: Any] = [
            "kind": "script", "path": project.url.appending(path: link.script).path,
            "root": project.url.path, "cwd": project.url.path, "args": args
        ]
        guard let id = session.submit(job, label: "Shortcuts · \(link.script)", localScript: true, shortcut: self) else {
            throw ScriptBridgeError("Could not start the script.")
        }
        submitted = true
        let deadline = ContinuousClock.now.advanced(by: timeout)
        do {
            while outcome == nil {
                guard ContinuousClock.now < deadline else { throw ScriptBridgeError("The script exceeded the Shortcuts time limit.") }
                guard session.hostError == nil else { throw ScriptBridgeError("The Python host reported an error.") }
                try await Task.sleep(for: .milliseconds(20))
            }
        } catch {
            if session.activeRunID == id { session.stop() }
            throw error
        }
        guard let outcome, outcome.code == 0, outcome.status == "finished" else {
            throw ScriptBridgeError(outcome?.error.map { "\($0.type): \($0.message)" } ?? "The script stopped without a result.")
        }
        if let explicit { return explicit }
        guard !overflow else { throw ScriptBridgeError("Printed output exceeds 400 KB. Return a smaller result or a file.") }
        return .text(stdout)
    }
}
