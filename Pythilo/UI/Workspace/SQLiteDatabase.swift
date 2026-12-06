import Foundation
import SQLite3

/// One value read from SQLite, kept with its storage class so NULL, numbers and
/// blobs are shown and edited for what they are.
enum SQLiteValue: Hashable, Sendable {
    case null
    case integer(Int64)
    case real(Double)
    case text(String)
    /// A blob as read for display: only its length is kept.
    case blob(Int)
    /// A blob to write, such as a file chosen to replace a value.
    case bytes(Data)

    var display: String {
        switch self {
        case .null: return "NULL"
        case let .integer(value): return String(value)
        case let .real(value): return String(value)
        case let .text(value): return value
        case let .blob(count): return "BLOB, \(count) bytes"
        case let .bytes(data): return "BLOB, \(data.count) bytes"
        }
    }

    var isNumber: Bool {
        switch self {
        case .integer, .real: return true
        default: return false
        }
    }

    var isBlob: Bool {
        switch self {
        case .blob, .bytes: return true
        default: return false
        }
    }

    /// SQLite's name for the storage class, as `typeof()` reports it.
    var storageClass: String {
        switch self {
        case .null: return "null"
        case .integer: return "integer"
        case .real: return "real"
        case .text: return "text"
        case .blob, .bytes: return "blob"
        }
    }
}

/// What one run of SQL returned: the rows of the last statement that produced
/// any, and what the statements changed.
struct SQLiteResult: Sendable {
    var columns: [String] = []
    var rows: [[SQLiteValue]] = []
    var changes = 0
    /// More rows existed than were kept. For a read-only statement reading stopped there.
    var truncated = false
    /// How many rows the last row-producing statement returned in all; known
    /// when it ran to the end.
    var returned: Int?
    var isQuery: Bool { !columns.isEmpty }
}

struct SQLiteColumn: Identifiable, Hashable, Sendable {
    let name: String
    let type: String
    let notNull: Bool
    let defaultValue: String?
    /// The column's place in the primary key, from 1; 0 when it is not part of it.
    let primaryKey: Int
    /// From `table_xinfo`: 0 a normal column, 1 hidden, 2 and 3 generated.
    let hidden: Int
    var id: String { name }

    var isGenerated: Bool { hidden == 2 || hidden == 3 }

    enum Affinity: String, Sendable { case integer, text, blob, real, numeric }

    /// The affinity SQLite gives the declared type (section 3.1 of "Datatypes In SQLite").
    var affinity: Affinity {
        let declared = type.uppercased()
        if declared.contains("INT") { return .integer }
        if declared.contains("CHAR") || declared.contains("CLOB") || declared.contains("TEXT") { return .text }
        if declared.isEmpty || declared.contains("BLOB") { return .blob }
        if declared.contains("REAL") || declared.contains("FLOA") || declared.contains("DOUB") { return .real }
        return .numeric
    }
}

struct SQLiteForeignKey: Hashable, Sendable, Identifiable {
    let id: Int
    var from: [String]
    let table: String
    var to: [String]
    let onUpdate: String
    let onDelete: String
}

struct SQLiteIndex: Hashable, Sendable, Identifiable {
    let name: String
    let unique: Bool
    /// "c" made by CREATE INDEX, "u" by a UNIQUE constraint, "pk" by the primary key.
    let origin: String
    let columns: [String]
    let sql: String?
    var id: String { name }
}

struct SQLiteTable: Identifiable, Hashable, Sendable {
    let name: String
    /// "table", "view" or "virtual".
    let kind: String
    let sql: String
    let withoutRowID: Bool
    let strict: Bool
    var id: String { name }
}

/// How one row of a table is found again for an update or a delete. A position
/// in the grid is never used: it changes when anything else changes.
enum SQLiteRowIdentity: Hashable, Sendable {
    /// The table's rowid, under a name no column of the table hides.
    case rowid(alias: String)
    /// The primary key, every column of it, in key order.
    case primaryKey([String])
    /// No safe key: the rows are shown read-only, for this reason.
    case none(String)

    var isEditable: Bool {
        if case .none = self { return false }
        return true
    }

    /// Expressions that select the key, in order.
    var keyExpressions: [String] {
        switch self {
        case let .rowid(alias): return [alias]
        case let .primaryKey(columns): return columns.map(SQLiteDatabase.quote)
        case .none: return []
        }
    }

    /// The WHERE clause that matches exactly the row with these key values.
    var whereClause: String {
        keyExpressions.map { "\($0) IS ?" }.joined(separator: " AND ")
    }

    var readOnlyReason: String? {
        if case let .none(reason) = self { return reason }
        return nil
    }

    static func of(_ table: SQLiteTable, columns: [SQLiteColumn]) -> SQLiteRowIdentity {
        switch table.kind {
        case "view": return .none("A view is read-only here. Change the tables it reads from.")
        case "virtual": return .none("A virtual table is read-only here. Change it with SQL.")
        default: break
        }
        let names = Set(columns.map { $0.name.lowercased() })
        let key = columns.filter { $0.primaryKey > 0 }.sorted { $0.primaryKey < $1.primaryKey }.map(\.name)
        if !table.withoutRowID, let alias = ["rowid", "oid", "_rowid_"].first(where: { !names.contains($0) }) {
            return .rowid(alias: alias)
        }
        if !key.isEmpty { return .primaryKey(key) }
        return .none("This table has no key that picks out one row, so it is read-only here.")
    }
}

struct SQLitePageRequest: Sendable {
    var table: SQLiteTable
    var identity: SQLiteRowIdentity
    var columns: [SQLiteColumn]
    var filter = ""
    var sortColumn: String?
    var ascending = true
    var offset = 0
    var limit = 100
}

struct SQLitePage: Sendable {
    var result = SQLiteResult()
    /// The key of each row, or nil where the row cannot be edited: a key
    /// that holds a blob is never typed back in.
    var keys: [[SQLiteValue]?] = []
}

/// What a script in the SQL tab did, statement by statement.
struct SQLiteScriptOutcome: Sendable {
    var result = SQLiteResult()
    var statements = 0
    var failure: String?
    /// The statement that failed, counted from 1.
    var failedStatement: Int?
    var stopped = false
    var elapsed: Duration = .zero
    /// A transaction is still open on the connection after the script.
    var inTransaction = false
}

struct SQLiteFailure: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

/// A connection to one SQLite file. Every call runs on the connection's own
/// serial queue, so a long query never holds up the interface, and `interrupt`
/// stops the one running now. The file may be open in Python too, for example
/// under a running Django server, so a call waits briefly for a lock instead
/// of failing at once.
final class SQLiteDatabase: @unchecked Sendable {
    static let header = Data("SQLite format 3\u{0}".utf8)
    static let companions = ["-wal", "-shm", "-journal"]

    let url: URL
    let readOnly: Bool
    /// `PRAGMA foreign_keys` read back after turning it on for this connection.
    private(set) var foreignKeysEnforced = false
    private var handle: OpaquePointer?
    private let queue: DispatchQueue
    private let lock = NSLock()

    /// Opens an existing database. It never creates one: a mistyped path fails
    /// instead of leaving an empty database behind.
    init(url: URL, readOnly: Bool = false) throws {
        self.url = url
        self.readOnly = readOnly
        queue = DispatchQueue(label: "com.pythilo.sqlite.\(url.lastPathComponent)", qos: .userInitiated)
        var opened: OpaquePointer?
        let flags = (readOnly ? SQLITE_OPEN_READONLY : SQLITE_OPEN_READWRITE) | SQLITE_OPEN_NOMUTEX
        guard sqlite3_open_v2(url.path, &opened, flags, nil) == SQLITE_OK, let opened else {
            let message = opened.map { String(cString: sqlite3_errmsg($0)) } ?? "could not open"
            sqlite3_close_v2(opened)
            throw SQLiteFailure(message: message)
        }
        handle = opened
        sqlite3_busy_timeout(opened, 3000)
        sqlite3_extended_result_codes(opened, 1)
        // Foreign keys are off by default on every connection; turn them on and check.
        _ = try? execute("PRAGMA foreign_keys = ON")
        foreignKeysEnforced = (try? execute("PRAGMA foreign_keys"))?.rows.first?.first == .integer(1)
        Self.registry.add(self)
    }

    deinit {
        Self.registry.remove(self)
        if let handle { sqlite3_close_v2(handle) }
    }

    var isClosed: Bool { lock.withLock { handle == nil } }

    /// Closes the connection after whatever runs on it now. A rollback journal
    /// or WAL left by this connection is cleaned up by SQLite itself.
    func close() {
        interrupt()
        queue.sync {
            lock.withLock {
                if let handle { sqlite3_close_v2(handle) }
                handle = nil
            }
        }
    }

    /// Stops the statement running now. Safe from any thread.
    func interrupt() {
        lock.withLock {
            if let handle { sqlite3_interrupt(handle) }
        }
    }

    /// Runs `work` on the connection's queue.
    func perform<T: Sendable>(_ work: @escaping @Sendable (SQLiteDatabase) throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            queue.async {
                continuation.resume(with: Result(catching: { try work(self) }))
            }
        }
    }

    static func quote(_ name: String) -> String {
        "\"" + name.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }

    static func isSQLiteFile(_ url: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        return (try? handle.read(upToCount: 16)) == header
    }

    /// True when the header says the database uses a write-ahead log, so a copy
    /// of the main file alone may miss changes still held in its -wal file.
    static func usesWAL(_ url: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        guard let start = try? handle.read(upToCount: 20), start.count == 20 else { return false }
        return start[18] == 2 || start[19] == 2
    }

    // MARK: Statements

    func connection() throws -> OpaquePointer {
        guard let handle = lock.withLock({ handle }) else {
            throw SQLiteFailure(message: "The database was closed. Open it again.")
        }
        return handle
    }

    func failure(_ handle: OpaquePointer) -> SQLiteFailure {
        let code = sqlite3_errcode(handle) & 0xFF
        if code == SQLITE_INTERRUPT { return SQLiteFailure(message: "Stopped.") }
        var message = String(cString: sqlite3_errmsg(handle))
        if code == SQLITE_BUSY || code == SQLITE_LOCKED {
            message += ". Another connection, such as a running Python program, is writing to this database; wait for it to finish or stop it."
        }
        return SQLiteFailure(message: message)
    }

    /// Runs every statement in `sql`. The result holds the rows of the last
    /// statement that returned any, at most `limit` of them, and the number of
    /// rows the statements changed. A read-only statement stops reading after
    /// `limit` rows; one that writes always runs to the end, so a preview
    /// limit never leaves a write half done.
    func execute(_ sql: String, bindings: [SQLiteValue?] = [], limit: Int = 1000) throws -> SQLiteResult {
        let outcome = runScript(sql, bindings: bindings, limit: limit)
        if let failure = outcome.failure { throw SQLiteFailure(message: failure) }
        return outcome.result
    }

    /// Runs a script statement by statement and reports where it stopped.
    func runScript(_ sql: String, bindings: [SQLiteValue?] = [], limit: Int = 500) -> SQLiteScriptOutcome {
        var outcome = SQLiteScriptOutcome()
        let started = ContinuousClock.now
        let handle: OpaquePointer
        do { handle = try connection() } catch {
            outcome.failure = error.localizedDescription
            return outcome
        }
        let before = sqlite3_total_changes64(handle)
        let bytes = Array(sql.utf8CString)
        bytes.withUnsafeBufferPointer { buffer in
            guard let base = buffer.baseAddress else { return }
            var offset = 0
            let length = buffer.count - 1
            while offset < length {
                var statement: OpaquePointer?
                var tail: UnsafePointer<CChar>?
                let code = sqlite3_prepare_v2(handle, base + offset, Int32(length - offset), &statement, &tail)
                let next = tail.map { $0 - base } ?? length
                guard code == SQLITE_OK else {
                    outcome.failure = failure(handle).message
                    outcome.failedStatement = outcome.statements + 1
                    break
                }
                offset = max(next, offset + 1)
                guard let statement else { continue }
                defer { sqlite3_finalize(statement) }
                outcome.statements += 1
                for (index, value) in bindings.enumerated() where sqlite3_bind_parameter_count(statement) > index {
                    bind(value, at: Int32(index + 1), in: statement)
                }
                let count = sqlite3_column_count(statement)
                let readOnly = sqlite3_stmt_readonly(statement) != 0
                var rows: [[SQLiteValue]] = []
                var returned = 0
                var truncated = false
                var failed = false
                while true {
                    let step = sqlite3_step(statement)
                    if step == SQLITE_DONE { break }
                    guard step == SQLITE_ROW else {
                        failed = true
                        break
                    }
                    returned += 1
                    if rows.count < limit {
                        rows.append((0..<count).map { value(statement, $0) })
                    } else {
                        truncated = true
                        // Reading on would only fill rows nobody sees.
                        if readOnly { break }
                    }
                }
                if failed {
                    let error = failure(handle)
                    outcome.stopped = error.message == "Stopped."
                    outcome.failure = error.message
                    outcome.failedStatement = outcome.statements
                    break
                }
                if count > 0 {
                    outcome.result.columns = (0..<count).map { String(cString: sqlite3_column_name(statement, $0)) }
                    outcome.result.rows = rows
                    outcome.result.truncated = truncated
                    outcome.result.returned = truncated && readOnly ? nil : returned
                }
            }
        }
        outcome.result.changes = Int(sqlite3_total_changes64(handle) - before)
        outcome.inTransaction = sqlite3_get_autocommit(handle) == 0
        outcome.elapsed = ContinuousClock.now - started
        return outcome
    }

    var inTransaction: Bool {
        guard let handle = try? connection() else { return false }
        return sqlite3_get_autocommit(handle) == 0
    }

    // MARK: Schema

    /// Schema and integrity checks must consume every row.
    func metadata(_ sql: String, bindings: [SQLiteValue?] = []) throws -> [[SQLiteValue]] {
        try execute(sql, bindings: bindings, limit: .max).rows
    }

    static let userSchemaName = "substr(lower(name), 1, 7) <> 'sqlite_'"

    func tableKinds() throws -> [String: String] {
        Dictionary(uniqueKeysWithValues: try metadata("PRAGMA main.table_list").map { ($0[1].display, $0[2].display) })
    }

    func tables() throws -> [SQLiteTable] {
        let flags = Dictionary(uniqueKeysWithValues: try metadata("PRAGMA main.table_list").map { ($0[1].display, $0) })
        let listed = try metadata("""
            SELECT name, coalesce(sql, '') FROM main.sqlite_schema
            WHERE type IN ('table', 'view') AND \(Self.userSchemaName) ORDER BY type, name
            """)
        return try listed.compactMap { row in
            let name = row[0].display
            guard let flag = flags[name] else { throw SQLiteFailure(message: "The schema changed. Reload the database and try again.") }
            let kind = flag[2].display
            guard kind != "shadow" else { return nil }
            return SQLiteTable(name: name, kind: kind, sql: row[1].display, withoutRowID: flag[4] == .integer(1), strict: flag[5] == .integer(1))
        }
    }

    /// Inline INTEGER PRIMARY KEY DESC has its own primary key index.
    /// A table-level PRIMARY KEY (id DESC) can still alias the rowid.
    func rowidAlias(of table: String, columns: [SQLiteColumn]) throws -> String? {
        let keys = columns.filter { $0.primaryKey > 0 }
        guard keys.count == 1, keys[0].type.uppercased() == "INTEGER" else { return nil }
        let indexes = try metadata("PRAGMA main.index_list(\(Self.quote(table)))")
        return indexes.contains { $0[3] == .text("pk") } ? nil : keys[0].name
    }

    static func hiddenRowID(in columns: [SQLiteColumn]) -> String? {
        let names = Set(columns.map { $0.name.lowercased() })
        return ["rowid", "_rowid_", "oid"].first { !names.contains($0) }
    }

    func columns(of table: String) throws -> [SQLiteColumn] {
        try metadata("PRAGMA main.table_xinfo(\(Self.quote(table)))").compactMap { row in
            guard row.count >= 7 else { return nil }
            let hidden: Int = if case let .integer(value) = row[6] { Int(value) } else { 0 }
            guard hidden != 1 else { return nil }
            let key: Int = if case let .integer(value) = row[5] { Int(value) } else { 0 }
            return SQLiteColumn(
                name: row[1].display,
                type: row[2].display,
                notNull: row[3] == .integer(1),
                defaultValue: row[4] == .null ? nil : row[4].display,
                primaryKey: key,
                hidden: hidden
            )
        }
    }

    func foreignKeys(of table: String) throws -> [SQLiteForeignKey] {
        var keys: [Int: SQLiteForeignKey] = [:]
        for row in try metadata("PRAGMA main.foreign_key_list(\(Self.quote(table)))") where row.count >= 7 {
            guard case let .integer(id) = row[0] else { continue }
            let to = row[4] == .null ? "" : row[4].display
            if keys[Int(id)] == nil {
                keys[Int(id)] = SQLiteForeignKey(id: Int(id), from: [], table: row[2].display, to: [], onUpdate: row[5].display, onDelete: row[6].display)
            }
            keys[Int(id)]?.from.append(row[3].display)
            keys[Int(id)]?.to.append(to)
        }
        return keys.keys.sorted().compactMap { keys[$0] }
    }

    func indexes(of table: String) throws -> [SQLiteIndex] {
        let sql = Dictionary(
            try metadata("SELECT name, sql FROM main.sqlite_schema WHERE type = 'index' AND tbl_name = ?", bindings: [.text(table)]).map { ($0[0].display, $0[1] == .null ? nil : $0[1].display) },
            uniquingKeysWith: { first, _ in first }
        )
        return try metadata("PRAGMA main.index_list(\(Self.quote(table)))").compactMap { row in
            guard row.count >= 4 else { return nil }
            let name = row[1].display
            let columns = (try? metadata("PRAGMA main.index_info(\(Self.quote(name)))").map { $0.count > 2 && $0[2] != .null ? $0[2].display : "(expression)" }) ?? []
            return SQLiteIndex(name: name, unique: row[2] == .integer(1), origin: row[3].display, columns: columns, sql: sql[name] ?? nil)
        }
    }

    // MARK: Rows

    private func filterClause(_ request: SQLitePageRequest) -> (String, [SQLiteValue?]) {
        let text = request.filter.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty, !request.columns.isEmpty else { return ("", []) }
        let pattern = "%" + text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "%", with: "\\%").replacingOccurrences(of: "_", with: "\\_") + "%"
        let used = request.columns
        let clause = " WHERE (" + used.map { "CAST(\(Self.quote($0.name)) AS TEXT) LIKE ? ESCAPE '\\'" }.joined(separator: " OR ") + ")"
        return (clause, Array(repeating: .text(pattern), count: used.count))
    }

    /// One page of a table or view, in an order that does not change between
    /// pages: the chosen column, then the row's key.
    func page(_ request: SQLitePageRequest) throws -> SQLitePage {
        let keys = request.identity.keyExpressions
        let selectList = (keys.enumerated().map { "\($0.element) AS \"__pythilo_key\($0.offset)\"" } + ["*"]).joined(separator: ", ")
        var sql = "SELECT \(selectList) FROM main.\(Self.quote(request.table.name))"
        let (filter, bindings) = filterClause(request)
        sql += filter
        var order: [String] = []
        if let column = request.sortColumn {
            order.append("\(Self.quote(column)) \(request.ascending ? "ASC" : "DESC")")
        }
        if keys.isEmpty {
            // Without a key, every column takes part, so equal rows are the only ties.
            let positions = request.columns.indices.map { String($0 + 1) }
            order += positions
        } else {
            order += keys
        }
        if !order.isEmpty { sql += " ORDER BY " + order.joined(separator: ", ") }
        sql += " LIMIT \(max(1, request.limit)) OFFSET \(max(0, request.offset))"
        let loaded = try execute(sql, bindings: bindings, limit: request.limit)
        var page = SQLitePage()
        page.result = loaded
        page.result.columns = Array(loaded.columns.dropFirst(keys.count))
        page.result.rows = loaded.rows.map { Array($0.dropFirst(keys.count)) }
        page.keys = loaded.rows.map { row in
            guard !keys.isEmpty else { return nil }
            let key = Array(row.prefix(keys.count))
            return key.contains(where: \.isBlob) ? nil : key
        }
        return page
    }

    func count(_ request: SQLitePageRequest) throws -> Int {
        let (filter, bindings) = filterClause(request)
        let counted = try execute("SELECT count(*) FROM main.\(Self.quote(request.table.name))" + filter, bindings: bindings)
        if case let .integer(value) = counted.rows.first?.first { return Int(value) }
        return 0
    }

    /// Runs one change that must touch exactly one row, inside a savepoint, so
    /// a key that no longer matches changes nothing.
    func changeOne(_ sql: String, bindings: [SQLiteValue?]) throws {
        let handle = try connection()
        _ = try execute("SAVEPOINT pythilo_edit")
        do {
            let before = sqlite3_total_changes64(handle)
            _ = try execute(sql, bindings: bindings)
            let changed = sqlite3_total_changes64(handle) - before
            guard changed >= 1 else {
                throw SQLiteFailure(message: "That row is no longer there: something else changed or deleted it. Reload and try again.")
            }
            _ = try execute("RELEASE pythilo_edit")
        } catch {
            _ = try? execute("ROLLBACK TO pythilo_edit")
            _ = try? execute("RELEASE pythilo_edit")
            throw error
        }
    }

    func update(table: String, identity: SQLiteRowIdentity, key: [SQLiteValue], values: [(String, SQLiteValue)]) throws {
        guard identity.isEditable, key.count == identity.keyExpressions.count else {
            throw SQLiteFailure(message: identity.readOnlyReason ?? "This row cannot be changed here.")
        }
        guard !values.isEmpty else { return }
        let assignments = values.map { "\(Self.quote($0.0)) = ?" }.joined(separator: ", ")
        try changeOne("UPDATE main.\(Self.quote(table)) SET \(assignments) WHERE \(identity.whereClause)", bindings: values.map(\.1) + key)
    }

    func insert(table: String, values: [(String, SQLiteValue)]) throws {
        let quoted = Self.quote(table)
        if values.isEmpty {
            _ = try execute("INSERT INTO main.\(quoted) DEFAULT VALUES")
        } else {
            let names = values.map { Self.quote($0.0) }.joined(separator: ", ")
            let marks = Array(repeating: "?", count: values.count).joined(separator: ", ")
            _ = try execute("INSERT INTO main.\(quoted) (\(names)) VALUES (\(marks))", bindings: values.map(\.1))
        }
    }

    func delete(table: String, identity: SQLiteRowIdentity, key: [SQLiteValue]) throws {
        guard identity.isEditable, key.count == identity.keyExpressions.count else {
            throw SQLiteFailure(message: identity.readOnlyReason ?? "This row cannot be deleted here.")
        }
        try changeOne("DELETE FROM main.\(Self.quote(table)) WHERE \(identity.whereClause)", bindings: key)
    }

    /// The bytes of one blob, found by the row's key.
    func blob(table: String, column: String, identity: SQLiteRowIdentity, key: [SQLiteValue]) throws -> Data {
        let handle = try connection()
        var statement: OpaquePointer?
        let sql = "SELECT \(Self.quote(column)) FROM main.\(Self.quote(table)) WHERE \(identity.whereClause)"
        guard sqlite3_prepare_v2(handle, sql, -1, &statement, nil) == SQLITE_OK, let statement else { throw failure(handle) }
        defer { sqlite3_finalize(statement) }
        for (index, value) in key.enumerated() { bind(value, at: Int32(index + 1), in: statement) }
        guard sqlite3_step(statement) == SQLITE_ROW else { throw SQLiteFailure(message: "That row is no longer there.") }
        let count = Int(sqlite3_column_bytes(statement, 0))
        guard count > 0, let bytes = sqlite3_column_blob(statement, 0) else { return Data() }
        return Data(bytes: bytes, count: count)
    }

    // MARK: Checks, snapshots and exports

    /// `PRAGMA integrity_check`: "ok", or what is wrong.
    func integrityCheck() throws -> [String] {
        try execute("PRAGMA main.integrity_check(100)", limit: 100).rows.map { $0.first?.display ?? "" }
    }

    /// A consistent copy of a database through SQLite's backup API, which reads
    /// committed data from the WAL as well as the main file. The copy is a
    /// single file with a rollback journal, ready to open anywhere.
    static func snapshot(from source: URL, to destination: URL) throws {
        var from: OpaquePointer?
        guard sqlite3_open_v2(source.path, &from, SQLITE_OPEN_READWRITE | SQLITE_OPEN_NOMUTEX, nil) == SQLITE_OK, let from else {
            let message = from.map { String(cString: sqlite3_errmsg($0)) } ?? "could not open"
            sqlite3_close_v2(from)
            throw SQLiteFailure(message: message)
        }
        defer { sqlite3_close_v2(from) }
        sqlite3_busy_timeout(from, 3000)
        try? FileManager.default.removeItem(at: destination)
        for suffix in companions { try? FileManager.default.removeItem(atPath: destination.path + suffix) }
        var to: OpaquePointer?
        guard sqlite3_open_v2(destination.path, &to, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_NOMUTEX, nil) == SQLITE_OK, let to else {
            let message = to.map { String(cString: sqlite3_errmsg($0)) } ?? "could not create the copy"
            sqlite3_close_v2(to)
            throw SQLiteFailure(message: message)
        }
        guard let backup = sqlite3_backup_init(to, "main", from, "main") else {
            let message = String(cString: sqlite3_errmsg(to))
            sqlite3_close_v2(to)
            throw SQLiteFailure(message: message)
        }
        var attempts = 0
        var code: Int32
        repeat {
            code = sqlite3_backup_step(backup, -1)
            if code == SQLITE_BUSY || code == SQLITE_LOCKED {
                attempts += 1
                Thread.sleep(forTimeInterval: 0.1)
            }
        } while (code == SQLITE_OK || code == SQLITE_BUSY || code == SQLITE_LOCKED) && attempts < 50
        sqlite3_backup_finish(backup)
        guard code == SQLITE_DONE else {
            let message = String(cString: sqlite3_errstr(code))
            sqlite3_close_v2(to)
            try? FileManager.default.removeItem(at: destination)
            throw SQLiteFailure(message: "Could not copy the database: \(message)")
        }
        // One self-contained file: no -wal beside it.
        sqlite3_exec(to, "PRAGMA journal_mode = DELETE", nil, nil, nil)
        sqlite3_close_v2(to)
        guard isSQLiteFile(destination) else {
            throw SQLiteFailure(message: "The copy did not come out as a SQLite database.")
        }
    }

    /// Makes a new, initialised database file, empty or holding `script`.
    static func create(at url: URL, script: String? = nil) throws {
        guard !FileManager.default.fileExists(atPath: url.path) else {
            throw SQLiteFailure(message: "\(url.lastPathComponent) already exists.")
        }
        var made: OpaquePointer?
        guard sqlite3_open_v2(url.path, &made, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_NOMUTEX, nil) == SQLITE_OK, let made else {
            let message = made.map { String(cString: sqlite3_errmsg($0)) } ?? "could not create"
            sqlite3_close_v2(made)
            throw SQLiteFailure(message: message)
        }
        var error: UnsafeMutablePointer<CChar>?
        // A new database stays a zero-byte file until something writes; setting
        // the user version writes the header page.
        var code = sqlite3_exec(made, "PRAGMA user_version = 0", nil, nil, &error)
        if code == SQLITE_OK, let script {
            code = sqlite3_exec(made, "PRAGMA foreign_keys = ON; BEGIN; \(script); COMMIT;", nil, nil, &error)
        }
        let message = error.map { String(cString: $0) }
        sqlite3_free(error)
        sqlite3_close_v2(made)
        guard code == SQLITE_OK else {
            try? FileManager.default.removeItem(at: url)
            throw SQLiteFailure(message: message ?? "Could not create the database.")
        }
    }

    enum ExportFormat: String, CaseIterable, Sendable {
        case csv = "CSV", json = "JSON"
        var fileExtension: String { rawValue.lowercased() }
    }

    /// Writes every row `sql` returns to a file, a few rows at a time. Blobs go
    /// out as base64. Only a statement that reads can be exported this way.
    func export(_ sql: String, bindings: [SQLiteValue?] = [], format: ExportFormat, to destination: URL) throws -> Int {
        let handle = try connection()
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &statement, nil) == SQLITE_OK, let statement else { throw failure(handle) }
        defer { sqlite3_finalize(statement) }
        guard sqlite3_stmt_readonly(statement) != 0 else {
            throw SQLiteFailure(message: "Only a query that reads can be exported. Run statements that change data first, then export a SELECT.")
        }
        for (index, value) in bindings.enumerated() { bind(value, at: Int32(index + 1), in: statement) }
        FileManager.default.createFile(atPath: destination.path, contents: nil)
        let file = try FileHandle(forWritingTo: destination)
        defer { try? file.close() }
        let count = sqlite3_column_count(statement)
        let names = (0..<count).map { String(cString: sqlite3_column_name(statement, $0)) }
        var buffer = Data()
        func flush(force: Bool = false) throws {
            if force || buffer.count > 256 * 1024 {
                try file.write(contentsOf: buffer)
                buffer.removeAll(keepingCapacity: true)
            }
        }
        if format == .csv {
            buffer.append(Data((names.map(CSV.field).joined(separator: ",") + "\r\n").utf8))
        } else {
            buffer.append(Data("[".utf8))
        }
        var rows = 0
        while true {
            let step = sqlite3_step(statement)
            if step == SQLITE_DONE { break }
            guard step == SQLITE_ROW else { throw failure(handle) }
            var cells: [String] = []
            var object: [String] = []
            for index in 0..<count {
                let type = sqlite3_column_type(statement, index)
                switch format {
                case .csv:
                    switch type {
                    case SQLITE_NULL: cells.append("")
                    case SQLITE_BLOB: cells.append(blobBase64(statement, index))
                    default: cells.append(CSV.field(value(statement, index).display))
                    }
                case .json:
                    let json: String = switch type {
                    case SQLITE_NULL: "null"
                    case SQLITE_INTEGER: String(sqlite3_column_int64(statement, index))
                    case SQLITE_FLOAT: sqlite3_column_double(statement, index).isFinite ? String(sqlite3_column_double(statement, index)) : "null"
                    case SQLITE_BLOB: "{\"base64\":\"\(blobBase64(statement, index))\"}"
                    default: JSONText.quote(value(statement, index).display)
                    }
                    object.append("\(JSONText.quote(names[Int(index)])):\(json)")
                }
            }
            if format == .csv {
                buffer.append(Data((cells.joined(separator: ",") + "\r\n").utf8))
            } else {
                buffer.append(Data(((rows == 0 ? "\n  " : ",\n  ") + "{" + object.joined(separator: ",") + "}").utf8))
            }
            rows += 1
            try flush()
        }
        if format == .json { buffer.append(Data((rows == 0 ? "]\n" : "\n]\n").utf8)) }
        try flush(force: true)
        return rows
    }

    private func blobBase64(_ statement: OpaquePointer, _ index: Int32) -> String {
        let count = Int(sqlite3_column_bytes(statement, index))
        guard count > 0, let bytes = sqlite3_column_blob(statement, index) else { return "" }
        return Data(bytes: bytes, count: count).base64EncodedString()
    }

    // MARK: CSV import

    struct CSVImport: Sendable {
        var table: String
        /// Make the table, with these column types, before inserting.
        var create: [(name: String, type: String)]?
        /// The table column for each CSV column; nil skips that CSV column.
        var targets: [String?]
        /// Each cell as text; nil is NULL, as JSON null is.
        var rows: [[String?]]
        var emptyIsNull: Bool
        /// "ABORT", "IGNORE" or "REPLACE".
        var conflict: String
        /// Row numbers in the file start here, for error messages.
        var firstLine: Int
    }

    struct CSVImportResult: Sendable {
        var inserted = 0
        var skipped = 0
    }

    /// Imports every row in one transaction: on any error nothing is kept.
    func importCSV(_ plan: CSVImport) throws -> CSVImportResult {
        let handle = try connection()
        guard sqlite3_get_autocommit(handle) != 0 else {
            throw SQLiteFailure(message: "A transaction is open on this connection. Commit or roll it back first.")
        }
        let used = plan.targets.enumerated().compactMap { index, name in name.map { (index, $0) } }
        guard !used.isEmpty else { throw SQLiteFailure(message: "Choose at least one column to import.") }
        let types: [String: String] = Dictionary((plan.create ?? []).map { ($0.name, $0.type) }, uniquingKeysWith: { first, _ in first })
        var outcome = CSVImportResult()
        _ = try execute("BEGIN IMMEDIATE")
        do {
            if let create = plan.create {
                let definition = create.map { "\(Self.quote($0.name)) \($0.type)" }.joined(separator: ", ")
                _ = try execute("CREATE TABLE main.\(Self.quote(plan.table)) (\(definition))")
            }
            let names = used.map { Self.quote($0.1) }.joined(separator: ", ")
            let marks = Array(repeating: "?", count: used.count).joined(separator: ", ")
            let sql = "INSERT OR \(plan.conflict) INTO main.\(Self.quote(plan.table)) (\(names)) VALUES (\(marks))"
            var statement: OpaquePointer?
            guard sqlite3_prepare_v2(handle, sql, -1, &statement, nil) == SQLITE_OK, let statement else { throw failure(handle) }
            defer { sqlite3_finalize(statement) }
            for (number, row) in plan.rows.enumerated() {
                sqlite3_reset(statement)
                sqlite3_clear_bindings(statement)
                let before = sqlite3_total_changes64(handle)
                for (position, column) in used.enumerated() {
                    let cell: String? = column.0 < row.count ? row[column.0] : ""
                    let text = cell ?? ""
                    let value: SQLiteValue
                    if cell == nil || (text.isEmpty && plan.emptyIsNull) {
                        value = .null
                    } else if types[column.1] == "INTEGER", let number = Int64(text.trimmingCharacters(in: .whitespaces)) {
                        value = .integer(number)
                    } else if types[column.1] == "REAL", let number = Double(text.trimmingCharacters(in: .whitespaces)) {
                        value = .real(number)
                    } else {
                        value = .text(text)
                    }
                    bind(value, at: Int32(position + 1), in: statement)
                }
                let step = sqlite3_step(statement)
                guard step == SQLITE_DONE else {
                    let reason = failure(handle).message
                    throw SQLiteFailure(message: "Line \(plan.firstLine + number): \(reason). Nothing was imported.")
                }
                if sqlite3_total_changes64(handle) > before { outcome.inserted += 1 } else { outcome.skipped += 1 }
            }
            _ = try execute("COMMIT")
        } catch {
            _ = try? execute("ROLLBACK")
            throw error
        }
        return outcome
    }

    // MARK: Values

    func value(_ statement: OpaquePointer, _ index: Int32) -> SQLiteValue {
        switch sqlite3_column_type(statement, index) {
        case SQLITE_INTEGER: return .integer(sqlite3_column_int64(statement, index))
        case SQLITE_FLOAT: return .real(sqlite3_column_double(statement, index))
        case SQLITE_TEXT:
            // Text first, then its length: a NUL inside the text is kept.
            guard let text = sqlite3_column_text(statement, index) else { return .text("") }
            let count = Int(sqlite3_column_bytes(statement, index))
            return .text(String(decoding: UnsafeBufferPointer(start: text, count: count), as: UTF8.self))
        case SQLITE_BLOB: return .blob(Int(sqlite3_column_bytes(statement, index)))
        default: return .null
        }
    }

    func bind(_ value: SQLiteValue?, at index: Int32, in statement: OpaquePointer) {
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        switch value ?? .null {
        case .null, .blob: sqlite3_bind_null(statement, index)
        case let .integer(number): sqlite3_bind_int64(statement, index, number)
        case let .real(number): sqlite3_bind_double(statement, index, number)
        case let .text(text):
            // The length is passed, so a NUL inside the text is stored too.
            let length = Int32(text.utf8.count)
            text.withCString { pointer in
                _ = sqlite3_bind_text(statement, index, pointer, length, transient)
            }
        case let .bytes(data):
            data.withUnsafeBytes { buffer in
                if let base = buffer.baseAddress, !buffer.isEmpty {
                    _ = sqlite3_bind_blob(statement, index, base, Int32(buffer.count), transient)
                } else {
                    _ = sqlite3_bind_zeroblob(statement, index, 0)
                }
            }
        }
    }

    // MARK: Open connections

    /// Every open connection, so a file can be closed before it is moved or deleted.
    private static let registry = Registry()

    private final class Registry: @unchecked Sendable {
        private let lock = NSLock()
        private var entries: [ObjectIdentifier: Weak] = [:]
        private struct Weak { weak var database: SQLiteDatabase? }

        func add(_ database: SQLiteDatabase) {
            lock.withLock { entries[ObjectIdentifier(database)] = Weak(database: database) }
        }

        func remove(_ database: SQLiteDatabase) {
            lock.withLock { _ = entries.removeValue(forKey: ObjectIdentifier(database)) }
        }

        func open(under path: String) -> [SQLiteDatabase] {
            lock.withLock {
                entries.values.compactMap(\.database).filter {
                    let file = $0.url.standardizedFileURL.path
                    return file == path || file.hasPrefix(path + "/")
                }
            }
        }
    }

    /// Closes this app's connections to the file at `url`, or to files inside
    /// it, so the database and its journal move or go away together.
    static func closeConnections(under url: URL) {
        for database in registry.open(under: url.standardizedFileURL.path) { database.close() }
    }
}

/// Reads and writes RFC 4180 CSV: quoted fields, doubled quotes, line breaks inside quotes.
enum CSV {
    static func field(_ text: String) -> String {
        guard text.contains(where: { $0 == "," || $0 == "\"" || $0 == "\n" || $0 == "\r" || $0 == ";" || $0 == "\t" }) else { return text }
        return "\"" + text.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }

    /// The delimiter that splits the first line into the most fields, outside quotes.
    static func guessDelimiter(_ text: String) -> Character {
        let firstLine = text.prefix { $0 != "\n" && $0 != "\r" && $0 != "\r\n" }
        var counts: [Character: Int] = [",": 0, ";": 0, "\t": 0]
        var quoted = false
        for character in firstLine {
            if character == "\"" { quoted.toggle() } else if !quoted, let count = counts[character] { counts[character] = count + 1 }
        }
        // A comma wins a tie.
        var best: Character = ","
        for candidate: Character in [";", "\t"] where counts[candidate, default: 0] > counts[best, default: 0] {
            best = candidate
        }
        return best
    }

    static func parse(_ text: String, delimiter: Character) -> [[String]] {
        var rows: [[String]] = []
        var row: [String] = []
        var field = ""
        var quoted = false
        var afterQuote = false
        var iterator = text.makeIterator()
        var pending: Character? = nil
        func next() -> Character? {
            if let character = pending { pending = nil; return character }
            return iterator.next()
        }
        while let character = next() {
            if quoted {
                if character == "\"" {
                    if let following = next() {
                        if following == "\"" { field.append("\"") } else { quoted = false; afterQuote = true; pending = following }
                    } else {
                        quoted = false
                    }
                } else {
                    field.append(character)
                }
                continue
            }
            switch character {
            case "\"" where field.isEmpty && !afterQuote:
                quoted = true
            case delimiter:
                row.append(field); field = ""; afterQuote = false
            case "\r\n", "\n", "\r":
                row.append(field); field = ""; afterQuote = false
                rows.append(row); row = []
            default:
                field.append(character)
            }
        }
        if !field.isEmpty || !row.isEmpty {
            row.append(field)
            rows.append(row)
        }
        return rows.filter { !($0.count == 1 && $0[0].isEmpty) }
    }

    /// The column type a new table gets: INTEGER or REAL when every non-empty
    /// value reads as one, otherwise TEXT.
    static func inferType(_ values: [String]) -> String {
        let filled = values.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard !filled.isEmpty else { return "TEXT" }
        if filled.allSatisfy(isInteger) { return "INTEGER" }
        if filled.allSatisfy(isReal) { return "REAL" }
        return "TEXT"
    }
}

extension CSV {
    /// A whole number that would read back the same: "007" stays text, as a code would.
    static func isInteger(_ text: String) -> Bool {
        let digits = text.hasPrefix("-") ? String(text.dropFirst()) : text
        guard !digits.isEmpty, digits.allSatisfy(\.isASCII), digits.allSatisfy(\.isNumber), Int64(text) != nil else { return false }
        return digits == "0" || !digits.hasPrefix("0")
    }

    static func isReal(_ text: String) -> Bool {
        guard text.allSatisfy({ $0.isASCII && ($0.isNumber || "+-.eE".contains($0)) }), let value = Double(text) else { return false }
        // "007" or "-01" is a code with a leading zero, not a number; "0.5" is a number.
        let digits = text.drop { $0 == "-" || $0 == "+" }
        if digits.count > 1, digits.first == "0", digits.dropFirst().first?.isNumber == true { return false }
        return value.isFinite
    }
}

enum JSONText {
    static func quote(_ text: String) -> String {
        var result = "\""
        for scalar in text.unicodeScalars {
            switch scalar {
            case "\"": result += "\\\""
            case "\\": result += "\\\\"
            case "\n": result += "\\n"
            case "\r": result += "\\r"
            case "\t": result += "\\t"
            default:
                if scalar.value < 0x20 { result += String(format: "\\u%04x", scalar.value) } else { result.unicodeScalars.append(scalar) }
            }
        }
        return result + "\""
    }
}
