import Foundation
import UniformTypeIdentifiers

/// Only the bundled source runs here. Saved projects, including those made
/// from a template, are never read or executed by an example preview.
extension AutomationExample {
    @MainActor
    func runPreview(input: String, photo: ShortcutRun.File? = nil) async throws -> AutomationOutput {
        guard let preview else { throw ScriptBridgeError("Create this project to run it in Pythilo.") }
        guard preview.usesPhoto == (photo != nil) else { throw ScriptBridgeError("Check the input for this example.") }
        let root = FileManager.default.temporaryDirectory.appending(path: "automation-preview-\(UUID())")
        let script = root.appending(path: "example/main.py")
        try FileManager.default.createDirectory(at: script.deletingLastPathComponent(), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try source.write(to: script, atomically: true, encoding: .utf8)
        let link = ScriptLink(project: "example", script: "main.py", arguments: photo == nil ? [input] : [])
        let output = try await ShortcutRun(wantsFiles: preview.filename != nil)
            .execute(link, files: photo.map { [$0] } ?? [], root: root)
        try Task.checkCancellation()
        switch output {
        case .text(let text):
            guard preview.filename == nil else { throw ScriptBridgeError("Enter at least one item.") }
            guard !text.isEmpty else { throw ScriptBridgeError("No result. Try another input.") }
            return .text(text.trimmingCharacters(in: .newlines))
        case .files(let files):
            guard let file = files.first, file.filename == preview.filename else {
                throw ScriptBridgeError("The script did not return the expected file.")
            }
            let type = file.type ?? UTType(filenameExtension: (file.filename as NSString).pathExtension) ?? .data
            if type.conforms(to: .image) { try ScriptImage.validate(file.data) }
            return .file(file.data, file.filename, type)
        }
    }
}

enum AutomationOutput {
    case text(String)
    case file(Data, String, UTType)

    var text: String? {
        switch self {
        case .text(let value): value
        case let .file(data, _, type):
            type.conforms(to: .image) ? nil : String(data: data, encoding: .utf8)?.trimmingCharacters(in: .newlines)
        }
    }
}
