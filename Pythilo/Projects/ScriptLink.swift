import Foundation

struct ScriptBridgeError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

extension Project {
    /// Local identity for saved actions and secrets. Renaming a folder keeps its
    /// identity. Replacing it with another project under the same name does not.
    func automationID() throws -> String {
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        guard attributes[.type] as? FileAttributeType == .typeDirectory,
              let inode = attributes[.systemFileNumber] as? NSNumber,
              let created = attributes[.creationDate] as? Date else {
            throw ScriptBridgeError("Cannot identify the project folder.")
        }
        return "\(inode.stringValue).\(created.timeIntervalSince1970.bitPattern)"
    }
}

/// The URL contains a reference to an existing file. It can never supply source,
/// a shell command, a working directory, or a callback that receives the output.
struct ScriptLink: Equatable, Identifiable {
    let project: String
    let script: String
    var arguments: [String] = []
    var run = true

    var id: String { url.absoluteString }

    var url: URL {
        var link = URLComponents()
        link.scheme = "pythilo"
        link.host = run ? "run" : "open"
        link.queryItems = [URLQueryItem(name: "project", value: project), URLQueryItem(name: "script", value: script)]
            + arguments.map { URLQueryItem(name: "arg", value: $0) }
        return link.url!
    }

    static func parse(_ url: URL) throws -> Self? {
        guard url.scheme?.lowercased() == "pythilo", let host = url.host?.lowercased(),
              ["run", "open"].contains(host) else { return nil }
        guard url.absoluteString.utf8.count <= 32_768, url.user == nil, url.password == nil,
              url.port == nil, url.fragment == nil, url.path.isEmpty,
              let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems,
              items.allSatisfy({ ["project", "script", "arg", "argv"].contains($0.name) && $0.value != nil }),
              items.filter({ $0.name == "project" }).count == 1,
              let project = items.first(where: { $0.name == "project" })?.value,
              items.filter({ $0.name == "script" }).count <= 1 else {
            throw ScriptBridgeError("Invalid Pythilo script link.")
        }
        let script = items.first(where: { $0.name == "script" })?.value ?? "main.py"
        let args = items.filter { $0.name == "arg" || $0.name == "argv" }.compactMap(\.value)
        return ScriptLink(project: project, script: script, arguments: args, run: host == "run")
    }

    /// Check each component, including the project itself. A symlink into
    /// another project, a package folder or a directory ending in .py is invalid.
    func resolve(in root: URL) throws -> Project {
        guard Self.validName(project), script.hasSuffix(".py"), script.utf8.count <= 4096,
              arguments.count <= 256, arguments.reduce(0, { $0 + $1.utf8.count }) <= 1_048_576 else {
            throw ScriptBridgeError("Choose a saved Python script inside a local project.")
        }
        let parts = [project] + script.components(separatedBy: "/")
        var url = root
        for (i, part) in parts.enumerated() {
            guard Self.validName(part) else { throw ScriptBridgeError("Invalid project or script path.") }
            url = url.appending(component: part)
            guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey]),
                  values.isSymbolicLink == false,
                  (i == parts.count - 1 ? values.isRegularFile : values.isDirectory) == true else {
                throw ScriptBridgeError("Cannot find that local project or Python file. Check its name and path.")
            }
        }
        return Project(url: root.appending(component: project, directoryHint: .isDirectory))
    }

    static func validName(_ value: String) -> Bool {
        !value.isEmpty && !value.hasPrefix(".") && !value.contains("/") && !value.contains("\\")
            && value.rangeOfCharacter(from: .controlCharacters) == nil && value.utf8.count <= 255
    }
}
