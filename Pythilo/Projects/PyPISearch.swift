import Compression
import Foundation

struct PyPIProject: Sendable, Equatable {
    let name: String
    let summary: String
    let version: String
    let releases: [PyPIRelease]

    var recommended: PyPIRelease? { releases.first { $0.isCompatible && !$0.isPrerelease } }
    var url: URL { URL(string: "https://pypi.org/project/")!.appending(component: name, directoryHint: .isDirectory) }
}

struct PyPIRelease: Identifiable, Hashable, Sendable {
    enum Compatibility: String, Sendable, Hashable {
        case compatible, yanked, requiresPython, noPureWheel, unknown
    }

    let version: String
    let isPrerelease: Bool
    let requiresPython: String?
    let compatibility: Compatibility
    var isCompatible: Bool { compatibility == .compatible }
    var id: String { version }
}

enum PyPISearchError: LocalizedError {
    case invalidName, notFound, unavailable, invalidResponse, tooLarge, missingIndex

    var errorDescription: String? {
        switch self {
        case .invalidName: "Enter a package name without options, URLs or version numbers."
        case .notFound: "No project with that name was found on PyPI."
        case .unavailable: "PyPI is unavailable. Try again later."
        case .invalidResponse: "PyPI returned unreadable project details."
        case .tooLarge: "The list of releases is too large to display. Use pip index versions in Terminal."
        case .missingIndex: "Offline suggestions are unavailable. Look up the exact name on PyPI."
        }
    }
}

/// Suggestions are entirely local. Only a validated, normalized project name
/// can be sent to the official JSON endpoint. No package files are downloaded.
actor PyPISearch {
    static let shared = PyPISearch()
    private let index: URL?
    private let session: URLSession
    private var cache: [String: (date: Date, detail: PyPIProject)] = [:]

    init(index: URL? = Bundle.main.url(forResource: "PyPINames", withExtension: "bin")) {
        self.index = index
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 12
        config.timeoutIntervalForResource = 24
        config.httpShouldSetCookies = false
        config.urlCache = nil
        config.httpMaximumConnectionsPerHost = 2
        session = URLSession(configuration: config)
    }

    // Display names and ranking for common prefixes. The index covers the rest.
    private static let popular = [
        "Django", "requests", "Flask", "fastapi", "numpy", "torch", "pandas", "matplotlib", "scipy",
        "pytest", "Pillow", "pydantic", "beautifulsoup4", "SQLAlchemy", "httpx", "aiohttp", "openai",
        "python-dotenv", "openpyxl", "PyYAML", "rich", "click", "typer", "tqdm", "sympy", "networkx",
        "scikit-learn", "transformers", "tensorflow", "uvicorn", "starlette", "Jinja2", "packaging",
        "pip", "cryptography", "PyJWT", "python-dateutil", "pytz", "tzdata", "colorama", "Markdown",
        "PyMySQL", "psycopg", "redis", "celery", "boto3", "paramiko", "selenium", "httpcore", "urllib3",
        "djangorestframework", "django-filter", "django-allauth", "django-cors-headers", "Flask-SQLAlchemy",
        "pytest-asyncio", "pytest-cov", "tomli", "tomli-w", "attrs", "anyio", "Pygments", "tabulate",
        "python-telegram-bot", "discord.py", "qrcode", "Faker", "reportlab", "pypdf", "lxml", "black",
    ]

    nonisolated static func quickSuggestions(_ query: String) -> [String] {
        guard let prefix = normalized(query, prefix: true), prefix.count >= 2 else { return [] }
        let matches = popular.filter { normalized($0)?.hasPrefix(prefix) == true }
        if let exact = matches.first(where: { normalized($0) == prefix }) {
            return [exact] + matches.filter { $0 != exact }
        }
        return matches
    }

    func suggestions(_ query: String) async throws -> [String] {
        guard let prefix = Self.normalized(query, prefix: true), prefix.count >= 2 else { return [] }
        let quick = Self.quickSuggestions(query)
        guard let index else { throw PyPISearchError.missingIndex }
        try Task.checkCancellation()
        let matches = try await Task.detached(priority: .userInitiated) {
            try PyPINameIndex.matches(prefix, in: index)
        }.value
        try Task.checkCancellation()
        // Prefer well-known packages to short lookalikes (e.g. djan -> Django).
        var seen = Set<String>()
        return Array((quick + matches).filter {
            guard let name = Self.normalized($0) else { return false }
            return seen.insert(name).inserted
        }.prefix(20))
    }

    func project(_ name: String) async throws -> PyPIProject {
        guard let key = Self.normalized(name) else { throw PyPISearchError.invalidName }
        try Task.checkCancellation()
        if let hit = cache[key], Date().timeIntervalSince(hit.date) < 300 { return hit.detail }
        let url = URL(string: "https://pypi.org/pypi/")!.appending(component: key).appending(component: "json")
        var request = URLRequest(url: url)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("Pythilo (https://pythilo.com)", forHTTPHeaderField: "User-Agent")
        let (file, response) = try await session.download(for: request)
        defer { try? FileManager.default.removeItem(at: file) }
        guard let http = response as? HTTPURLResponse, http.url?.host == "pypi.org", http.url?.scheme == "https"
        else { throw PyPISearchError.invalidResponse }
        if http.statusCode == 404 { throw PyPISearchError.notFound }
        guard http.statusCode == 200 else { throw PyPISearchError.unavailable }
        try Task.checkCancellation()
        let detail = try await Task.detached(priority: .userInitiated) {
            guard let size = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= 16 * 1024 * 1024 else {
                throw PyPISearchError.tooLarge
            }
            return try Self.decode(Data(contentsOf: file, options: .mappedIfSafe), expected: key)
        }.value
        try Task.checkCancellation()
        if cache.count >= 8, let oldest = cache.min(by: { $0.value.date < $1.value.date })?.key {
            cache.removeValue(forKey: oldest)
        }
        cache[key] = (Date(), detail)
        return detail
    }

    /// PEP 503 comparison with the PyPI project-name grammar. Validate the
    /// whole input first, so a command is never trimmed down to its first word.
    nonisolated static func normalized(_ input: String, prefix: Bool = false) -> String? {
        guard (1...200).contains(input.utf8.count) else { return nil }
        var bytes: [UInt8] = []
        for c in input.utf8 {
            switch c {
            case 65...90: bytes.append(c + 32)
            case 97...122, 48...57: bytes.append(c)
            case 45, 46, 95:
                guard !bytes.isEmpty else { return nil }
                if bytes.last != 45 { bytes.append(45) }
            default: return nil
            }
        }
        guard prefix || bytes.last != 45 else { return nil }
        let result = String(decoding: bytes, as: UTF8.self)
        if result.count >= 16 {
            let tokens = ["pypi-age", "github-pat-", "ghp-", "gho-", "ghs-", "ghr-", "ghu-", "xoxb-", "xoxp-",
                          "sk-", "rk-live-", "pk-live-", "npm-", "akia", "asia", "glpat-", "aiza"]
            guard !tokens.contains(where: { result.hasPrefix($0) }) else { return nil }
        }
        if result.count >= 32 && result.allSatisfy(\.isHexDigit) { return nil }
        return result
    }

    nonisolated static func decode(_ data: Data, expected: String) throws -> PyPIProject {
        guard let response = try? JSONDecoder().decode(PyPIResponse.self, from: data),
              normalized(response.info.name) == expected, PyPIVersion(response.info.version) != nil else {
            throw PyPISearchError.invalidResponse
        }
        var versions: [(PyPIVersion, PyPIRelease)] = []
        for (version, files) in response.releases {
            guard let parsed = PyPIVersion(version), !files.isEmpty else { continue }
            let requirement = version == response.info.version ? response.info.requires_python : nil
            let (compatibility, spec) = PyPIResponse.compatibility(files, fallback: requirement)
            versions.append((parsed, PyPIRelease(version: version, isPrerelease: parsed.isPrerelease,
                                                requiresPython: spec, compatibility: compatibility)))
        }
        versions.sort { $0.0 == $1.0 ? $0.1.version > $1.1.version : $0.0 > $1.0 }
        return PyPIProject(name: response.info.name, summary: response.info.summary ?? "",
                           version: response.info.version, releases: versions.map(\.1))
    }
}

/// Generated by scripts/build-pypi-names.py. A little-endian table points to
/// sorted DEFLATE streams by the first two normalized ASCII characters.
private enum PyPINameIndex {
    static func matches(_ prefix: String, in file: URL) throws -> [String] {
        let alphabet = Array("-0123456789abcdefghijklmnopqrstuvwxyz".utf8)
        let key = Array(prefix.utf8.prefix(2))
        guard let first = alphabet.firstIndex(of: key[0]), let second = alphabet.firstIndex(of: key[1]) else { return [] }
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        func number() throws -> Int {
            guard let bytes = try handle.read(upToCount: 4), bytes.count == 4 else { throw PyPISearchError.missingIndex }
            return bytes.withUnsafeBytes { Int(UInt32(littleEndian: $0.loadUnaligned(as: UInt32.self))) }
        }
        guard try handle.read(upToCount: 4) == Data("PYN1".utf8) else { throw PyPISearchError.missingIndex }
        try handle.seek(toOffset: UInt64(4 + 4 * (first * alphabet.count + second)))
        let start = try number(), end = try number()
        if start == end { return [] }
        guard (5...2_097_156).contains(end - start) else { throw PyPISearchError.missingIndex }
        try handle.seek(toOffset: UInt64(start))
        let size = try number()
        guard (2...2_097_152).contains(size),
              let compressed = try handle.read(upToCount: end - start - 4), compressed.count == end - start - 4 else {
            throw PyPISearchError.missingIndex
        }
        var body = Data(count: size)
        let written = body.withUnsafeMutableBytes { output in
            compressed.withUnsafeBytes { input in
                compression_decode_buffer(output.bindMemory(to: UInt8.self).baseAddress!, size,
                                          input.bindMemory(to: UInt8.self).baseAddress!, input.count, nil, COMPRESSION_ZLIB)
            }
        }
        guard written == size else { throw PyPISearchError.missingIndex }
        let needle = Data(("\n" + prefix.dropFirst(2)).utf8)
        guard var start = body.range(of: needle)?.lowerBound else { return [] }
        var names: [String] = []
        while names.count < 80, body[start...].starts(with: needle),
              let end = body[(start + 1)...].firstIndex(of: 10) {
            names.append(prefix.prefix(2) + String(decoding: body[(start + 1)..<end], as: UTF8.self))
            start = end
        }
        return names.sorted { $0.count == $1.count ? $0 < $1 : $0.count < $1.count }
    }
}

private struct PyPIResponse: Decodable {
    struct Info: Decodable {
        let name: String
        let version: String
        let summary: String?
        let requires_python: String?
    }
    struct File: Decodable {
        let filename: String
        let packagetype: String
        let requires_python: String?
        let yanked: Bool?

        var pure: Bool {
            guard packagetype == "bdist_wheel", filename.hasSuffix("-none-any.whl") else { return false }
            let fields = filename.split(separator: "-")
            guard fields.count >= 5 else { return false }
            return fields[fields.count - 3].split(separator: ".").contains { tag in
                tag == "py3" || tag == "cp314" || (tag.hasPrefix("py3") && (0...14).contains(Int(tag.dropFirst(3)) ?? -1))
            }
        }
    }
    let info: Info
    let releases: [String: [File]]

    static func compatibility(_ files: [File], fallback: String?) -> (PyPIRelease.Compatibility, String?) {
        let available = files.filter { $0.yanked != true }
        guard !available.isEmpty else { return (.yanked, files.first?.requires_python ?? fallback) }
        let wheels = available.filter(\.pure)
        guard !wheels.isEmpty else { return (.noPureWheel, available.first?.requires_python ?? fallback) }
        var unknown = false
        for file in wheels {
            let requirement = file.requires_python ?? fallback
            switch PyPIVersion.supportsRuntime(requirement) {
            case true: return (.compatible, requirement)
            case false: continue
            default: unknown = true
            }
        }
        return (unknown ? .unknown : .requiresPython, wheels.first?.requires_python ?? fallback)
    }
}

/// Public PEP 440 versions used by the PyPI JSON API. Parse each version
/// once for sorting. Unrecognized constraints must not imply compatibility.
private struct PyPIVersion: Comparable {
    private static let pattern = try! NSRegularExpression(
        pattern: #"^v?(?:([0-9]+)!)?([0-9]+(?:\.[0-9]+)*)(?:[-_.]?(alpha|a|beta|b|rc|c|pre|preview)[-_.]?([0-9]*))?(?:-([0-9]+)|[-_.]?(post|rev|r)[-_.]?([0-9]*))?(?:[-_.]?(dev)[-_.]?([0-9]*))?$"#,
        options: .caseInsensitive
    )
    // Must match the CPython patch level supplied in Vendor/Python.xcframework.
    private static let runtime = PyPIVersion("3.14.10")!
    let epoch: Int
    let release: [Int]
    let phase: Int
    let pre: Int
    let post: Int
    let dev: Int
    var isPrerelease: Bool { phase < 3 || dev < Int.max }

    init?(_ string: String) {
        guard string.utf8.count <= 200 else { return nil }
        let text = string as NSString
        guard let match = Self.pattern.firstMatch(in: string, range: NSRange(location: 0, length: text.length)),
              match.range.length == text.length else { return nil }
        func group(_ n: Int) -> String? {
            let range = match.range(at: n)
            return range.location == NSNotFound ? nil : text.substring(with: range)
        }
        guard let components = group(2)?.split(separator: ".") else { return nil }
        release = components.compactMap { Int($0) }
        guard release.count == components.count else { return nil }
        epoch = group(1).flatMap(Int.init) ?? 0
        pre = group(4).flatMap(Int.init) ?? 0
        post = group(5).flatMap(Int.init) ?? (group(6) == nil ? -1 : group(7).flatMap(Int.init) ?? 0)
        dev = group(8) == nil ? .max : group(9).flatMap(Int.init) ?? 0
        switch group(3)?.lowercased() {
        case "a", "alpha": phase = 0
        case "b", "beta": phase = 1
        case .some: phase = 2
        case nil: phase = post < 0 && dev < Int.max ? -1 : 3
        }
    }

    private func component(_ i: Int) -> Int { i < release.count ? release[i] : 0 }
    private func sharesPrefix(_ other: Self, length: Int) -> Bool {
        epoch == other.epoch && (0..<length).allSatisfy { component($0) == other.component($0) }
    }

    static func < (lhs: Self, rhs: Self) -> Bool {
        if lhs.epoch != rhs.epoch { return lhs.epoch < rhs.epoch }
        for i in 0..<max(lhs.release.count, rhs.release.count) where lhs.component(i) != rhs.component(i) {
            return lhs.component(i) < rhs.component(i)
        }
        return (lhs.phase, lhs.pre, lhs.post, lhs.dev) < (rhs.phase, rhs.pre, rhs.post, rhs.dev)
    }

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.sharesPrefix(rhs, length: max(lhs.release.count, rhs.release.count))
            && (lhs.phase, lhs.pre, lhs.post, lhs.dev) == (rhs.phase, rhs.pre, rhs.post, rhs.dev)
    }

    static func supportsRuntime(_ spec: String?) -> Bool? {
        guard let spec, !spec.isEmpty else { return true }
        for raw in spec.split(separator: ",") {
            let clause = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let op = ["===", "==", "!=", ">=", "<=", "~=", ">", "<"].first(where: { clause.hasPrefix($0) }) else {
                return nil
            }
            let rhs = clause.dropFirst(op.count).trimmingCharacters(in: .whitespaces)
            if rhs.hasSuffix(".*") {
                guard op == "==" || op == "!=", let other = Self(String(rhs.dropLast(2))),
                      !other.isPrerelease, other.post < 0 else { return nil }
                if runtime.sharesPrefix(other, length: other.release.count) != (op == "==") { return false }
                continue
            }
            guard let other = Self(rhs) else { return nil }
            let matches: Bool
            switch op {
            case "===": matches = rhs == runtime.release.map(String.init).joined(separator: ".")
            case "==": matches = runtime == other
            case "!=": matches = runtime != other
            case ">": matches = runtime > other
            case "<": matches = runtime < other
            case ">=": matches = runtime >= other
            case "<=": matches = runtime <= other
            case "~=":
                guard other.release.count >= 2 else { return nil }
                matches = runtime >= other && runtime.sharesPrefix(other, length: other.release.count - 1)
            default: return nil
            }
            if !matches { return false }
        }
        return true
    }
}
