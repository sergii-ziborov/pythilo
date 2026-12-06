import CryptoKit
import Darwin
import UniformTypeIdentifiers
import Foundation

@MainActor
enum MCPTools {
    private static func tool(_ name: String, _ description: String, _ properties: [String: [String: Any]] = [:], required: [String] = [], readOnly: Bool = false) -> [String: Any] {
        [
            "name": name,
            "description": description,
            "inputSchema": ["type": "object", "properties": properties, "required": required],
            "annotations": ["readOnlyHint": readOnly],
        ]
    }

    static let definitions: [[String: Any]] = [
        tool("capabilities", "What this device can run, and which actions the user allows. Call this first.", readOnly: true),
        tool("list_files", "List the shared project's files.", readOnly: true),
        tool("read_file", "Read a text file. Returns its revision, which write_file needs.", ["path": ["type": "string"]], required: ["path"], readOnly: true),
        tool("write_file", "Create or replace a text file. An existing file needs expected_revision from read_file, and a stale revision is a conflict that writes nothing.", ["path": ["type": "string"], "text": ["type": "string"], "expected_revision": ["type": "string"]], required: ["path", "text"]),
        tool("diagnostics", "Syntax errors and pyflakes findings for a Python file.", ["path": ["type": "string"]], required: ["path"], readOnly: true),
        tool("run", "Run a Python file on the device. Returns its output, exit code, and where it ran. May ask the user first.", ["path": ["type": "string"], "timeout_seconds": ["type": "number"]], required: ["path"]),
        tool("test", "Run pytest on the device. May ask the user first.", ["args": ["type": "string"], "timeout_seconds": ["type": "number"]]),
        tool("stop", "Ask the running code to stop. Reports the real state afterwards through output."),
        tool("output", "The current run's phase and output.", readOnly: true),
        tool("package_install", "Install a pure-Python package into this project. Compiled packages only work if the app bundles them. May ask the user first.", ["package": ["type": "string"]], required: ["package"]),
        tool("git_status", "Branch, head and changed files.", readOnly: true),
        tool("git_diff", "Unified diff of the working folder against HEAD.", ["path": ["type": "string"]], readOnly: true),
        tool("git_commit", "Stage all changes and commit. May ask the user first.", ["message": ["type": "string"]], required: ["message"]),
        tool("git_push", "Push the current branch to origin. Off unless the user allows it."),
    ]

    static let lessonDefinitions = [
        tool("capabilities", "Read the permissions and scope for this connection.", readOnly: true),
        tool("learn_context", "Read the chosen lesson, current code, hint level and last check, without the reference solution.", readOnly: true),
        tool("learn_edit", "Replace the code in the chosen lesson editor, with the revision from learn_context.",
             ["code": ["type": "string"], "expected_revision": ["type": "string"]], required: ["code", "expected_revision"]),
        tool("learn_check", "Start the normal lesson check for a specific code revision, then read the result with learn_context.",
             ["expected_revision": ["type": "string"]], required: ["expected_revision"]),
    ]

    static func textRevision(_ text: String) -> String { revision(Data(text.utf8)) }

    private nonisolated static let hidden: Set<String> = [".git", ".pythilo", "__pycache__", ".DS_Store"]

    static func listFiles(in root: URL) -> [String] {
        let root = canonicalRoot(root)
        var info = stat()
        guard lstat(root.path, &info) == 0, info.st_mode & mode_t(S_IFMT) == mode_t(S_IFDIR) else { return [] }
        var result: [String] = []
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey]
        guard let walker = FileManager.default.enumerator(at: root, includingPropertiesForKeys: Array(keys)) else { return [] }
        let base = root.path + "/"
        for case let url as URL in walker {
            guard !hidden.contains(url.lastPathComponent),
                  let values = try? url.resourceValues(forKeys: keys), values.isSymbolicLink == false,
                  url.path.hasPrefix(base) else {
                walker.skipDescendants()
                continue
            }
            let relative = String(url.path.dropFirst(base.count))
            if values.isRegularFile == true, (try? safePath(relative, root: root)) != nil {
                result.append(relative)
            }
            if result.count >= 5000 { break }
        }
        return result.sorted()
    }

    /// Validates each path component without following symlinks. Only a text
    /// creation may use a path whose parents or final file do not exist yet.
    static func safePath(_ value: Any?, root: URL, allowMissing: Bool = false) throws -> String {
        let parts = try pathComponents(value)
        var parent = canonicalRoot(root)
        var rootInfo = stat()
        guard lstat(parent.path, &rootInfo) == 0, rootInfo.st_mode & mode_t(S_IFMT) == mode_t(S_IFDIR) else {
            throw MCPFailure("The shared project directory is unavailable.")
        }
        for (index, name) in parts.enumerated() {
            parent.append(path: name)
            var info = stat()
            if lstat(parent.path, &info) != 0 {
                if errno == ENOENT, allowMissing { break }
                throw fileError(parts.joined(separator: "/"))
            }
            let expected = index == parts.count - 1 ? S_IFREG : S_IFDIR
            guard info.st_mode & mode_t(S_IFMT) == mode_t(expected), index != parts.count - 1 || info.st_nlink == 1 else {
                throw MCPFailure("Use a regular file inside the shared project, without symbolic links.")
            }
        }
        return parts.joined(separator: "/")
    }

    private static func canonicalRoot(_ root: URL) -> URL {
        root.deletingLastPathComponent().resolvingSymlinksInPath().appending(path: root.lastPathComponent)
    }

    private static func pathComponents(_ value: Any?) throws -> [String] {
        guard let raw = value as? String, !raw.isEmpty else { throw MCPFailure("path is required.") }
        let parts = raw.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard !raw.utf8.contains(0), !parts.contains(where: { $0.isEmpty || $0 == "." || $0 == ".." || ($0.lowercased().hasPrefix(".pythilo-write-") || hidden.contains($0.lowercased())) }) else {
            throw MCPFailure("Use a project-relative path outside Pythilo's private folders.")
        }
        return parts
    }

    private static let textNames: Set<String> = ["dockerfile", "makefile", "license", "readme", "procfile", ".gitignore", ".gitattributes", ".editorconfig", ".env"]
    private static let textExtensions: Set<String> = ["py", "pyi", "ipynb", "toml", "yaml", "yml", "jsonl", "sql", "ts", "tsx", "jsx", "lock", "ini", "cfg", "conf", "env", "svg"]

    private static func isBinaryPath(_ path: String) -> Bool {
        let ext = URL(fileURLWithPath: path).pathExtension.lowercased()
        let knownBinary = ["db", "sqlite", "sqlite3", "pt", "pth", "onnx", "npy", "npz", "pkl", "pyc", "wasm", "pdf", "zip"]
        if knownBinary.contains(ext) { return true }
        if let type = UTType(filenameExtension: ext) {
            return type.conforms(to: .image) || type.conforms(to: .audiovisualContent) || type.conforms(to: .archive) || type.conforms(to: .executable)
        }
        return false
    }

    private static func isTextPath(_ path: String) -> Bool {
        let url = URL(fileURLWithPath: path)
        let ext = url.pathExtension.lowercased()
        return textNames.contains(url.lastPathComponent.lowercased()) || textExtensions.contains(ext) ||
            UTType(filenameExtension: ext)?.conforms(to: .text) == true
    }

    /// Opens each directory relative to an already checked directory descriptor.
    /// Neither a symlink swap nor a dangling link can redirect the file I/O.
    private static func withParent<T>(of path: String, in root: URL, create: Bool = false, _ action: (Int32, String) throws -> T) throws -> T {
        let parts = try pathComponents(path)
        let flags = O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC
        var parent = open(canonicalRoot(root).path, flags)
        guard parent >= 0 else { throw fileError(path) }
        defer { close(parent) }
        for part in parts.dropLast() {
            var child = openat(parent, part, flags)
            if child < 0, errno == ENOENT, create {
                if mkdirat(parent, part, 0o755) != 0, errno != EEXIST { throw fileError(path) }
                child = openat(parent, part, flags)
            }
            guard child >= 0 else { throw fileError(path) }
            close(parent)
            parent = child
        }
        return try action(parent, parts[parts.count - 1])
    }

    private static func fileError(_ path: String) -> MCPFailure {
        let code = errno
        return MCPFailure("Cannot access \(path): \(String(cString: strerror(code))).")
    }

    private static func readText(_ name: String, parent: Int32) throws -> (Data, stat)? {
        let fd = openat(parent, name, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        if fd < 0, errno == ENOENT { return nil }
        guard fd >= 0 else { throw fileError(name) }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? file.close() }
        var info = stat()
        guard fstat(fd, &info) == 0 else { throw fileError(name) }
        guard info.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG), info.st_nlink == 1 else {
            throw MCPFailure("This tool requires a regular, unlinked project file.")
        }
        let data = try file.readToEnd() ?? Data()
        guard !data.contains(0), String(data: data, encoding: .utf8) != nil else {
            throw MCPFailure("This file is not UTF-8 text.")
        }
        return (data, info)
    }

    static func readText(at path: String, in root: URL) throws -> (text: String, revision: String) {
        try withParent(of: path, in: root) { parent, name in
            guard isTextPath(name) || !isBinaryPath(name) else {
                throw MCPFailure("This file type is unavailable to the text tool.")
            }
            guard let (data, _) = try readText(name, parent: parent) else { throw MCPFailure("The file does not exist.") }
            return (String(decoding: data, as: UTF8.self), revision(data))
        }
    }

    static func writeText(_ text: String, at path: String, in root: URL, expectedRevision: String?) throws -> String {
        guard isTextPath(path) || (expectedRevision != nil && !isBinaryPath(path)) else {
            throw MCPFailure("Use a supported text file type.")
        }
        let data = Data(text.utf8)
        guard !data.contains(0) else { throw MCPFailure("Text cannot contain NUL bytes.") }
        return try withParent(of: path, in: root, create: expectedRevision == nil) { parent, name in
            let original = try readText(name, parent: parent)
            guard original.map({ revision($0.0) }) == expectedRevision else {
                throw MCPFailure("Conflict: read the file again and send its current revision before replacing it.")
            }
            let temp = ".pythilo-write-\(UUID().uuidString)"
            let fd = openat(parent, temp, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o644)
            guard fd >= 0 else { throw fileError(name) }
            defer { _ = unlinkat(parent, temp, 0) }
            let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
            defer { try? file.close() }
            if let original, fchmod(fd, original.1.st_mode & 0o777) != 0 { throw fileError(name) }
            try file.write(contentsOf: data)
            try file.synchronize()
            if let (previous, info) = original {
                guard let (current, currentInfo) = try readText(name, parent: parent),
                      current == previous, currentInfo.st_ino == info.st_ino, currentInfo.st_dev == info.st_dev else {
                    throw MCPFailure("Conflict: the file changed while saving.")
                }
                guard renameat(parent, temp, parent, name) == 0 else { throw fileError(name) }
            } else {
                guard linkat(parent, temp, parent, name, 0) == 0 else { throw fileError(name) }
            }
            return revision(data)
        }
    }

    private static func revision(_ data: Data) -> String {
        SHA256.hash(data: data).prefix(12).map { String(format: "%02x", $0) }.joined()
    }

    static func outputText(limit: Int = 40_000) -> String {
        let text = RunSession.shared.output.map(\.text).joined()
        return text.count > limit ? "[earlier output trimmed]\n" + text.suffix(limit) : text
    }

    static func check(_ source: String, path: String) async throws -> [[String: Any]] {
        let token = UUID().uuidString
        let session = RunSession.shared
        let previous = session.onProblems
        defer { session.onProblems = previous }
        let problems: [PythonProblem] = await withCheckedContinuation { continuation in
            var resumed = false
            session.onProblems = { received, receivedPath, found in
                if received == token, !resumed {
                    resumed = true
                    continuation.resume(returning: found)
                } else {
                    previous?(received, receivedPath, found)
                }
            }
            session.analyze(["action": "check", "token": token, "path": path, "source": source])
        }
        return problems.map { ["line": $0.line, "column": $0.column, "severity": $0.severity, "message": $0.message] }
    }
}
