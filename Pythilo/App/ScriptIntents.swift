import AppIntents
import Foundation

/// Look up the folder identity again at execution time. A shortcut configured
/// before a project was deleted must never run another project with its name.
struct ShortcutProject: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Pythilo Project"
    static let defaultQuery = Query()
    let id: String
    let name: String
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)") }

    init(_ project: Project) throws {
        id = try project.automationID()
        name = project.name
    }

    struct Query: EntityStringQuery {
        @MainActor
        func suggestedEntities() async throws -> [ShortcutProject] {
            let store = ProjectStore.shared
            store.refresh()
            return store.projects.filter { ScriptLink.validName($0.name) }.compactMap { try? ShortcutProject($0) }
        }

        func entities(for identifiers: [String]) async throws -> [ShortcutProject] {
            try await suggestedEntities().filter { identifiers.contains($0.id) }
        }

        func entities(matching string: String) async throws -> [ShortcutProject] {
            try await suggestedEntities().filter { $0.name.localizedCaseInsensitiveContains(string) }
        }
    }

    @MainActor
    func run(script: String, arguments: [String]?, files: [IntentFile]?, wantsFiles: Bool) async throws -> ShortcutRun.Output {
        guard let current = try await Self.defaultQuery.entities(for: [id]).first else {
            throw ScriptBridgeError("Choose an existing Pythilo project on this device.")
        }
        let link = ScriptLink(project: current.name, script: script, arguments: arguments ?? [])
        // IntentFile.data may load an entire shared file. Check the disk size
        // first, then enforce the aggregate limit as each item is received.
        let inputFiles = files ?? []
        let tooLarge = ScriptBridgeError("Choose up to 32 input files with up to 8 MiB in total.")
        guard inputFiles.count <= 32 else { throw tooLarge }
        var remaining = ShortcutRun.fileLimit
        let inputs = try inputFiles.map { file in
            try Task.checkCancellation()
            if let url = file.fileURL, let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize,
               size > remaining { throw tooLarge }
            let data = file.data
            guard data.count <= remaining else { throw tooLarge }
            remaining -= data.count
            return ShortcutRun.File(data: data, filename: file.filename, type: file.type)
        }
        return try await ShortcutRun(wantsFiles: wantsFiles).execute(link, files: inputs, root: ProjectStore.shared.root)
    }
}

struct RunPythiloScript: AppIntent {
    static let title: LocalizedStringResource = "Run Pythilo Script"
    static let description = IntentDescription("Run a saved Python file. Arguments and temporary file paths go in sys.argv. Returns printed text or shortcuts.set_output_text().")
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    @Parameter(title: "Project") var project: ShortcutProject
    @Parameter(title: "Script", default: "main.py") var script: String
    @Parameter(title: "Arguments") var arguments: [String]?
    @Parameter(title: "Input Files") var files: [IntentFile]?

    static var parameterSummary: some ParameterSummary {
        Summary("Run \(\.$script) in \(\.$project)") {
            \.$arguments
            \.$files
        }
    }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> {
        let output = try await project.run(script: script, arguments: arguments, files: files, wantsFiles: false)
        guard case let .text(text) = output else { throw ScriptBridgeError("Use the file action to return files.") }
        return .result(value: text)
    }
}

struct RunPythiloScriptForFiles: AppIntent {
    static let title: LocalizedStringResource = "Run Pythilo Script for Files"
    static let description = IntentDescription("Return files from shortcuts.set_output_data(), set_output_image() or set_output_files(). Printed text becomes output.txt.")
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    @Parameter(title: "Project") var project: ShortcutProject
    @Parameter(title: "Script", default: "main.py") var script: String
    @Parameter(title: "Arguments") var arguments: [String]?
    @Parameter(title: "Input Files") var files: [IntentFile]?

    static var parameterSummary: some ParameterSummary {
        Summary("Run \(\.$script) in \(\.$project) for files") {
            \.$arguments
            \.$files
        }
    }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<[IntentFile]> {
        let output = try await project.run(script: script, arguments: arguments, files: files, wantsFiles: true)
        let result: [IntentFile]
        switch output {
        case let .files(files):
            result = files.map { IntentFile(data: $0.data, filename: $0.filename, type: $0.type) }
        case let .text(text):
            result = [IntentFile(data: Data(text.utf8), filename: "output.txt", type: .plainText)]
        }
        return .result(value: result)
    }
}
