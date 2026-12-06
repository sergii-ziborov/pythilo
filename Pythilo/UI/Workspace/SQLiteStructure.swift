import Darwin
import Foundation
import SQLite3

// MARK: Column drafts

/// A column as it is being designed: for a new table, or to add to one.
struct SQLiteColumnDraft: Identifiable, Hashable, Sendable {
    enum Default: String, CaseIterable, Sendable {
        case none = "None", value = "A value", null = "NULL", now = "Current date and time", today = "Today's date"
        /// A default written as an expression, kept as it is; only an existing column has one.
        case expression = "An expression"

        /// The kinds offered for a new column.
        static let offered: [Default] = [.none, .value, .null, .now, .today]
    }

    enum OnDelete: String, CaseIterable, Sendable {
        case noAction = "NO ACTION", cascade = "CASCADE", setNull = "SET NULL", restrict = "RESTRICT"

        var explanation: String {
            switch self {
            case .noAction: "A referenced row cannot be deleted while rows point to it."
            case .cascade: "Deleting the referenced row deletes these rows too."
            case .setNull: "Deleting the referenced row leaves NULL here."
            case .restrict: "A referenced row cannot be deleted while rows point to it, checked at once."
            }
        }
    }

    /// The declared types offered, with what each stores. "" declares no type.
    static let types: [(name: String, meaning: String)] = [
        ("INTEGER", "Whole numbers"),
        ("TEXT", "Text"),
        ("REAL", "Numbers with a fraction"),
        ("NUMERIC", "Numbers, kept exact where possible"),
        ("BLOB", "Bytes, such as an image"),
        ("", "Any value"),
    ]

    var id = UUID()
    var name = ""
    var type = "TEXT"
    var primaryKey = false
    var autoIncrement = false
    var notNull = false
    var unique = false
    var defaultKind = Default.none
    var defaultText = ""
    /// The table this column points to, and the column there; "" is its primary key.
    var references: String?
    var referencesColumn = ""
    var onDelete = OnDelete.noAction

    static func key() -> SQLiteColumnDraft {
        SQLiteColumnDraft(name: "id", type: "INTEGER", primaryKey: true)
    }

    /// Columns most tables need, a tap away.
    static let common: [(title: String, column: SQLiteColumnDraft)] = [
        ("name, text, required", SQLiteColumnDraft(name: "name", type: "TEXT", notNull: true)),
        ("email, text, unique", SQLiteColumnDraft(name: "email", type: "TEXT", unique: true)),
        ("price, real", SQLiteColumnDraft(name: "price", type: "REAL")),
        ("quantity, integer, default 0", SQLiteColumnDraft(name: "quantity", type: "INTEGER", notNull: true, defaultKind: .value, defaultText: "0")),
        ("done, 0 or 1, default 0", SQLiteColumnDraft(name: "done", type: "INTEGER", notNull: true, defaultKind: .value, defaultText: "0")),
        ("created_at, set when added", SQLiteColumnDraft(name: "created_at", type: "TEXT", notNull: true, defaultKind: .now)),
        ("notes, text", SQLiteColumnDraft(name: "notes", type: "TEXT")),
    ]
}

// MARK: Statements

/// Writes the statements the structure tools run, so what they do can be read,
/// copied to the SQL tab and learned from.
enum SQLiteDDL {
    /// A name as SQL: bare when it is a plain word, otherwise in double quotes.
    static func name(_ text: String) -> String {
        let plain = text.range(of: #"^[A-Za-z_][A-Za-z0-9_]*$"#, options: .regularExpression) != nil
        return plain && !reserved.contains(text.uppercased()) ? text : SQLiteDatabase.quote(text)
    }

    private static let reserved = Set(SyntaxHighlighter.sqlKeywordList)

    /// Text typed for a default or a value: a number stays a number where the
    /// column takes numbers; anything else is quoted text.
    static func literal(_ text: String, type: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        let affinity = SQLiteColumn(name: "", type: type, notNull: false, defaultValue: nil, primaryKey: 0, hidden: 0).affinity
        if affinity != .text, !trimmed.isEmpty, CSV.isInteger(trimmed) || CSV.isReal(trimmed) { return trimmed }
        return "'" + text.replacingOccurrences(of: "'", with: "''") + "'"
    }

    static func definition(_ column: SQLiteColumnDraft, inlineKey: Bool) -> String {
        var parts = [name(column.name)]
        if !column.type.isEmpty { parts.append(column.type) }
        if column.primaryKey, inlineKey {
            parts.append("PRIMARY KEY")
            if column.autoIncrement, column.type == "INTEGER" { parts.append("AUTOINCREMENT") }
        }
        if column.notNull { parts.append("NOT NULL") }
        if column.unique, !column.primaryKey { parts.append("UNIQUE") }
        if let clause = defaultClause(column) { parts.append(clause) }
        if let table = column.references {
            var clause = "REFERENCES \(name(table))"
            if !column.referencesColumn.isEmpty { clause += "(\(name(column.referencesColumn)))" }
            if column.onDelete != .noAction { clause += " ON DELETE \(column.onDelete.rawValue)" }
            parts.append(clause)
        }
        return parts.joined(separator: " ")
    }

    static func createTable(_ table: String, columns: [SQLiteColumnDraft]) -> String {
        let keys = columns.filter(\.primaryKey)
        var lines = columns.map { "    " + definition($0, inlineKey: keys.count == 1) }
        if keys.count > 1 { lines.append("    PRIMARY KEY (\(keys.map { name($0.name) }.joined(separator: ", ")))") }
        return "CREATE TABLE \(name(table)) (\n" + lines.joined(separator: ",\n") + "\n);"
    }

    /// SQLite cannot add a UNIQUE column, so a unique index comes after it.
    static func addColumn(_ table: String, _ column: SQLiteColumnDraft) -> String {
        var plain = column
        plain.unique = false
        plain.primaryKey = false
        var sql = "ALTER TABLE \(name(table)) ADD COLUMN \(definition(plain, inlineKey: false));"
        if column.unique {
            sql += "\n" + createIndex(table, columns: [column.name], unique: true, named: indexName(table, [column.name], unique: true))
        }
        return sql
    }

    /// Why SQLite would refuse to add this column, said before it is tried.
    static func addColumnProblem(_ column: SQLiteColumnDraft, existing: [SQLiteColumn]) -> String? {
        let trimmed = column.name.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty { return "Give the column a name." }
        if existing.contains(where: { $0.name.lowercased() == trimmed.lowercased() }) { return "The table already has a column named \(trimmed)." }
        if column.notNull, column.defaultKind == .none || column.defaultKind == .null {
            return "A NOT NULL column needs a default here, because the rows already in the table get it."
        }
        if column.defaultKind == .now || column.defaultKind == .today {
            return "SQLite cannot add a column whose default is the current time to a table that exists. Use a value, or set the time when you insert."
        }
        return nil
    }

    static func renameTable(_ table: String, to new: String) -> String {
        "ALTER TABLE \(name(table)) RENAME TO \(name(new));"
    }

    static func renameColumn(_ table: String, _ column: String, to new: String) -> String {
        "ALTER TABLE \(name(table)) RENAME COLUMN \(name(column)) TO \(name(new));"
    }

    static func dropColumn(_ table: String, _ column: String) -> String {
        "ALTER TABLE \(name(table)) DROP COLUMN \(name(column));"
    }

    static func drop(_ table: SQLiteTable) -> String {
        "DROP \(table.kind == "view" ? "VIEW" : "TABLE") \(name(table.name));"
    }

    static func empty(_ table: String) -> String {
        "DELETE FROM \(name(table));"
    }

    static func indexName(_ table: String, _ columns: [String], unique: Bool) -> String {
        ([table] + columns + (unique ? ["unique"] : [])).joined(separator: "_")
            .replacingOccurrences(of: #"[^A-Za-z0-9_]"#, with: "_", options: .regularExpression)
    }

    static func createIndex(_ table: String, columns: [String], unique: Bool, named index: String) -> String {
        "CREATE \(unique ? "UNIQUE " : "")INDEX \(name(index)) ON \(name(table)) (\(columns.map(name).joined(separator: ", ")));"
    }

    static func dropIndex(_ index: String) -> String {
        "DROP INDEX \(name(index));"
    }

    /// A table's CREATE statement with another name, for a copy.
    static func renamingCreate(_ sql: String, to new: String) -> String? {
        let pattern = #"^\s*CREATE\s+TABLE\s+(?:IF\s+NOT\s+EXISTS\s+)?(?:"(?:[^"]|"")*"|\[[^\]]*\]|`[^`]*`|[^\s(]+)"#
        guard let range = sql.range(of: pattern, options: [.regularExpression, .caseInsensitive]) else { return nil }
        return sql.replacingCharacters(in: range, with: "CREATE TABLE \(name(new))")
    }

    // MARK: Statements to start from

    struct Template: Identifiable {
        let title: String
        let symbol: String
        let sql: String
        var id: String { title }
    }

    /// Statements for the SQL tab, written for the table in view.
    static func templates(table: String?, columns: [SQLiteColumn], foreignKeys: [SQLiteForeignKey], withoutRowID: Bool) -> [Template] {
        let t = table.map(name) ?? "items"
        let visible = columns.filter { !$0.isGenerated }
        let keyColumn = columns.first { $0.primaryKey == 1 }?.name ?? "rowid"
        let key = name(keyColumn)
        let text = visible.first { $0.affinity == .text && $0.primaryKey == 0 }?.name ?? visible.first { $0.primaryKey == 0 }?.name ?? "name"
        let alias = rowidAlias(columns: columns, withoutRowID: withoutRowID)
        let insertable = visible.filter { $0.name != alias }
        let sample: (SQLiteColumn) -> String = { column in
            switch column.affinity {
            case .integer, .numeric: "1"
            case .real: "9.99"
            case .blob: "NULL"
            case .text: "'\(column.name)'"
            }
        }
        var join = "SELECT *\nFROM \(t)\nJOIN other ON other.id = \(t).other_id;"
        if let foreign = foreignKeys.first, let from = foreign.from.first {
            let to = foreign.to.first.flatMap { $0.isEmpty ? nil : $0 } ?? "rowid"
            join = "SELECT \(t).*, \(name(foreign.table)).*\nFROM \(t)\nJOIN \(name(foreign.table)) ON \(name(foreign.table)).\(name(to)) = \(t).\(name(from));"
        }
        return [
            Template(title: "Read rows", symbol: "list.bullet.rectangle", sql: "SELECT *\nFROM \(t)\nLIMIT 100;"),
            Template(title: "Filter rows", symbol: "line.3.horizontal.decrease", sql: "SELECT *\nFROM \(t)\nWHERE \(name(text)) LIKE '%a%'\nORDER BY \(key);"),
            Template(title: "Count by group", symbol: "chart.bar", sql: "SELECT \(name(text)), COUNT(*) AS n\nFROM \(t)\nGROUP BY \(name(text))\nORDER BY n DESC;"),
            Template(title: "Join a table", symbol: "arrow.triangle.merge", sql: join),
            Template(title: "Insert a row", symbol: "plus.square", sql: insertable.isEmpty
                     ? "INSERT INTO \(t) DEFAULT VALUES;"
                     : "INSERT INTO \(t) (\(insertable.map { name($0.name) }.joined(separator: ", ")))\nVALUES (\(insertable.map(sample).joined(separator: ", ")));"),
            Template(title: "Update rows", symbol: "pencil", sql: "UPDATE \(t)\nSET \(name(text)) = 'new value'\nWHERE \(key) = 1;"),
            Template(title: "Delete rows", symbol: "trash", sql: "DELETE FROM \(t)\nWHERE \(key) = 1;"),
            Template(title: "Create a table", symbol: "tablecells.badge.ellipsis", sql: "CREATE TABLE notes (\n    id INTEGER PRIMARY KEY,\n    title TEXT NOT NULL,\n    body TEXT,\n    created_at TEXT DEFAULT CURRENT_TIMESTAMP\n);"),
            Template(title: "Add a column", symbol: "rectangle.split.3x1", sql: "ALTER TABLE \(t) ADD COLUMN new_column TEXT;"),
            Template(title: "Create an index", symbol: "bolt", sql: "CREATE INDEX \(name(indexName(table ?? "items", [text], unique: false))) ON \(t) (\(name(text)));"),
            Template(title: "Create a view", symbol: "eye", sql: "CREATE VIEW \(name((table ?? "items") + "_view")) AS\nSELECT *\nFROM \(t);"),
            Template(title: "Transaction", symbol: "arrow.uturn.backward", sql: "BEGIN;\n\n-- changes here\n\nCOMMIT;"),
        ]
    }

    /// The column that is the table's rowid under another name: a lone
    /// INTEGER PRIMARY KEY in a table that has a rowid.
    static func rowidAlias(columns: [SQLiteColumn], withoutRowID: Bool) -> String? {
        let keys = columns.filter { $0.primaryKey > 0 }
        guard !withoutRowID, keys.count == 1, keys[0].type.uppercased() == "INTEGER" else { return nil }
        return keys[0].name
    }
}

// MARK: Changes, copies, dumps and imports

extension SQLiteDatabase {
    /// Runs statements that change structure or rows as one unit: all of
    /// them, or, when one fails, none. Returns the rows changed.
    @discardableResult
    func change(_ sql: String) throws -> Int {
        let handle = try connection()
        let before = sqlite3_total_changes64(handle)
        _ = try execute("SAVEPOINT pythilo_change")
        let outcome = runScript(sql, limit: 1)
        if let failure = outcome.failure {
            _ = try? execute("ROLLBACK TO pythilo_change")
            _ = try? execute("RELEASE pythilo_change")
            throw SQLiteFailure(message: failure)
        }
        _ = try execute("RELEASE pythilo_change")
        return Int(sqlite3_total_changes64(handle) - before)
    }

    /// A new table with the same columns and rules, and its rows when asked.
    /// Indexes and triggers stay with the original.
    func duplicateTable(_ source: String, as target: String, withRows: Bool) throws {
        let found = try execute("SELECT sql FROM main.sqlite_schema WHERE type = 'table' AND name = ?", bindings: [.text(source)])
        guard case let .text(sql)? = found.rows.first?.first, let created = SQLiteDDL.renamingCreate(sql, to: target) else {
            throw SQLiteFailure(message: "Only a table can be duplicated.")
        }
        var script = created + ";"
        if withRows {
            let names = try columns(of: source).filter { !$0.isGenerated }.map { SQLiteDDL.name($0.name) }.joined(separator: ", ")
            script += "\nINSERT INTO \(SQLiteDDL.name(target)) (\(names)) SELECT \(names) FROM \(SQLiteDDL.name(source));"
        }
        try change(script)
    }

    /// Adds a copy of one row. A rowid alias is left out, so the copy gets a new one.
    func duplicateRow(table: SQLiteTable, columns: [SQLiteColumn], identity: SQLiteRowIdentity, key: [SQLiteValue]) throws {
        guard identity.isEditable, key.count == identity.keyExpressions.count else {
            throw SQLiteFailure(message: identity.readOnlyReason ?? "This row cannot be copied here.")
        }
        let alias = table.withoutRowID ? nil : try rowidAlias(of: table.name, columns: columns)
        let names = columns.filter { !$0.isGenerated && $0.name != alias }.map { Self.quote($0.name) }.joined(separator: ", ")
        let quoted = Self.quote(table.name)
        let sql = names.isEmpty
            ? "INSERT INTO main.\(quoted) DEFAULT VALUES"
            : "INSERT INTO main.\(quoted) (\(names)) SELECT \(names) FROM main.\(quoted) WHERE \(identity.whereClause)"
        try changeOne(sql, bindings: names.isEmpty ? [] : key)
    }

    /// Inserts rows in one unit. With `skippingConflicts`, a row that breaks a
    /// UNIQUE, NOT NULL or CHECK rule is skipped; otherwise it stops everything.
    func insertRows(table: String, columns: [String], rows: [[SQLiteValue]], skippingConflicts: Bool) throws -> CSVImportResult {
        let handle = try connection()
        var outcome = CSVImportResult()
        let verb = skippingConflicts ? "INSERT OR IGNORE" : "INSERT OR ABORT"
        let sql = columns.isEmpty
            ? "\(verb) INTO main.\(Self.quote(table)) DEFAULT VALUES"
            : "\(verb) INTO main.\(Self.quote(table)) (\(columns.map(Self.quote).joined(separator: ", "))) VALUES (\(Array(repeating: "?", count: columns.count).joined(separator: ", ")))"
        _ = try execute("SAVEPOINT pythilo_rows")
        do {
            var statement: OpaquePointer?
            guard sqlite3_prepare_v2(handle, sql, -1, &statement, nil) == SQLITE_OK, let statement else { throw failure(handle) }
            defer { sqlite3_finalize(statement) }
            for (number, row) in rows.enumerated() {
                sqlite3_reset(statement)
                sqlite3_clear_bindings(statement)
                for (index, value) in row.prefix(columns.count).enumerated() { bind(value, at: Int32(index + 1), in: statement) }
                let before = sqlite3_total_changes64(handle)
                guard sqlite3_step(statement) == SQLITE_DONE else {
                    throw SQLiteFailure(message: "Row \(number + 1): \(failure(handle).message). Nothing was added.")
                }
                if sqlite3_total_changes64(handle) > before { outcome.inserted += 1 } else { outcome.skipped += 1 }
            }
            _ = try execute("RELEASE pythilo_rows")
        } catch {
            _ = try? execute("ROLLBACK TO pythilo_rows")
            _ = try? execute("RELEASE pythilo_rows")
            throw error
        }
        return outcome
    }

    // MARK: SQL dump

    /// Writes SQL that rebuilds the database, or only the tables named: each
    /// CREATE statement, then INSERTs for every row, then indexes, triggers
    /// and, for the whole database, views. Returns the rows written.
    @discardableResult
    func dumpSQL(tables only: [String]? = nil, to destination: URL) throws -> Int {
        let handle = try connection()
        _ = try execute("SAVEPOINT pythilo_sql_export")
        var reading = true
        defer {
            if reading {
                _ = try? execute("ROLLBACK TO pythilo_sql_export")
                _ = try? execute("RELEASE pythilo_sql_export")
            }
        }
        let kinds = try tableKinds()
        let schema = try metadata("""
            SELECT type, name, tbl_name, sql FROM main.sqlite_schema
            WHERE sql IS NOT NULL AND \(Self.userSchemaName) ORDER BY rowid
            """)
        let wanted = only.map(Set.init)
        let entries = schema.map { (type: $0[0].display, name: $0[1].display, table: $0[2].display, sql: $0[3].display) }
        let tables = entries.filter { $0.type == "table" && kinds[$0.name] != "shadow" && (wanted?.contains($0.name) ?? true) }
        for entry in tables where kinds[entry.name] == "virtual" {
            let tokens = SQLiteCreateTable.tokens(Array(entry.sql))
            let module = tokens.firstIndex { $0.kind == .word && $0.upper == "USING" }
                .flatMap { tokens.dropFirst($0 + 1).first }
                .map(SQLiteCreateTable.unquote)
            let contentOption = zip(tokens, tokens.dropFirst()).contains {
                SQLiteCreateTable.unquote($0.0).lowercased() == "content" && $0.1.isSymbol("=")
            }
            guard module?.lowercased() == "fts5", !contentOption else {
                throw SQLiteFailure(message: "SQL export cannot reproduce the virtual table \(entry.name). Export a SQLite snapshot to keep it.")
            }
        }

        let temporary = destination.deletingLastPathComponent().appending(path: ".pythilo-export-\(UUID().uuidString)")
        try Data().write(to: temporary, options: .withoutOverwriting)
        defer { try? FileManager.default.removeItem(at: temporary) }
        let file = try FileHandle(forWritingTo: temporary)
        defer { try? file.close() }
        var buffer = Data()
        func write(_ text: String) throws {
            buffer.append(Data(text.utf8))
            if buffer.count > 256 * 1024 {
                try file.write(contentsOf: buffer)
                buffer.removeAll(keepingCapacity: true)
            }
        }

        try write("PRAGMA foreign_keys = OFF;\nBEGIN TRANSACTION;\n")
        var written = 0
        for entry in tables {
            try write("\n" + entry.sql + ";\n")
            let columns = try columns(of: entry.name)
            let withoutRowID = try metadata("SELECT wr FROM pragma_table_list WHERE schema = 'main' AND name = ?", bindings: [.text(entry.name)]).first?.first == .integer(1)
            var fields = columns.filter { !$0.isGenerated }.map { Self.quote($0.name) }
            if !withoutRowID, try rowidAlias(of: entry.name, columns: columns) == nil {
                guard let rowid = Self.hiddenRowID(in: columns) else {
                    throw SQLiteFailure(message: "\(entry.name) hides its rowid. Export a SQLite snapshot to keep its row identities.")
                }
                fields.insert(rowid, at: 0)
            }
            let list = fields.joined(separator: ", ")
            let insert = "INSERT OR ABORT INTO \(SQLiteDDL.name(entry.name)) (\(list)) VALUES ("
            var statement: OpaquePointer?
            let select = "SELECT \(list) FROM main.\(Self.quote(entry.name))"
            guard sqlite3_prepare_v2(handle, select, -1, &statement, nil) == SQLITE_OK, let statement else { throw failure(handle) }
            defer { sqlite3_finalize(statement) }
            while true {
                let step = sqlite3_step(statement)
                if step == SQLITE_DONE { break }
                guard step == SQLITE_ROW else { throw failure(handle) }
                let values = (0..<Int32(fields.count)).map { Self.sqlLiteral(statement, $0) }
                try write(insert + values.joined(separator: ", ") + ");\n")
                written += 1
            }
        }
        if try !metadata("SELECT 1 FROM main.sqlite_schema WHERE name = 'sqlite_sequence'").isEmpty {
            let exported = Set(tables.map(\.name))
            for row in try metadata("SELECT name, seq FROM main.sqlite_sequence") where exported.contains(row[0].display) {
                let name = "'" + row[0].display.replacingOccurrences(of: "'", with: "''") + "'"
                let sequence: String
                switch row[1] {
                case let .integer(value): sequence = String(value)
                case .null: sequence = "NULL"
                default: throw SQLiteFailure(message: "A sequence value cannot be reproduced as SQL. Export a SQLite snapshot.")
                }
                try write("\nDELETE FROM sqlite_sequence WHERE name = \(name);\n")
                try write("INSERT INTO sqlite_sequence (name, seq) VALUES (\(name), \(sequence));\n")
            }
        }
        for entry in entries where entry.type != "table" && kinds[entry.table] != "shadow" {
            if let wanted, entry.type == "view" || !wanted.contains(entry.table) { continue }
            try write("\n" + entry.sql + ";\n")
        }
        try write("\nCOMMIT;\n")
        try file.write(contentsOf: buffer)
        try file.close()
        _ = try execute("RELEASE pythilo_sql_export")
        reading = false
        guard rename(temporary.path, destination.path) == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        return written
    }

    /// One value as an SQL literal that reads back the same.
    static func sqlLiteral(_ statement: OpaquePointer, _ index: Int32) -> String {
        switch sqlite3_column_type(statement, index) {
        case SQLITE_NULL: return "NULL"
        case SQLITE_INTEGER: return String(sqlite3_column_int64(statement, index))
        case SQLITE_FLOAT:
            let number = sqlite3_column_double(statement, index)
            if number.isNaN { return "NULL" }
            if number.isInfinite { return number > 0 ? "1e999" : "-1e999" }
            return "\(number)"
        case SQLITE_BLOB:
            let count = Int(sqlite3_column_bytes(statement, index))
            guard count > 0, let bytes = sqlite3_column_blob(statement, index) else { return "X''" }
            return "X'" + hex(Data(bytes: bytes, count: count)) + "'"
        default:
            let count = Int(sqlite3_column_bytes(statement, index))
            guard let text = sqlite3_column_text(statement, index) else { return "''" }
            let data = Data(bytes: text, count: count)
            // A NUL cannot sit inside a quoted string.
            if data.contains(0) { return "CAST(X'\(hex(data))' AS TEXT)" }
            return "'" + String(decoding: data, as: UTF8.self).replacingOccurrences(of: "'", with: "''") + "'"
        }
    }

    private static func hex(_ data: Data) -> String {
        let digits = Array("0123456789ABCDEF".utf8)
        var out = [UInt8]()
        out.reserveCapacity(data.count * 2)
        for byte in data {
            out.append(digits[Int(byte >> 4)])
            out.append(digits[Int(byte & 0x0F)])
        }
        return String(decoding: out, as: UTF8.self)
    }

    // MARK: SQL import

    struct SQLImportResult: Sendable {
        var statements = 0
        var changes = 0
    }

    /// Runs a script of statements as one unit: on an error nothing is kept.
    /// A script with its own BEGIN, as a dump has, runs as written and is
    /// rolled back if it stops inside its transaction.
    func importSQL(_ script: String) throws -> SQLImportResult {
        let handle = try connection()
        guard sqlite3_get_autocommit(handle) != 0 else {
            throw SQLiteFailure(message: "A transaction is open on this connection. Commit or roll it back first.")
        }
        let enforced = (try? execute("PRAGMA foreign_keys"))?.rows.first?.first == .integer(1)
        // A dump turns foreign keys off while it loads; this connection gets them back.
        defer { if enforced { _ = try? execute("PRAGMA foreign_keys = ON") } }
        // BEGIN as a statement of its own; a trigger's BEGIN is followed by its body.
        let ownTransaction = script.range(of: #"(?im)^\s*BEGIN(?:\s+(?:DEFERRED|IMMEDIATE|EXCLUSIVE))?(?:\s+TRANSACTION)?\s*;"#, options: .regularExpression) != nil
        if !ownTransaction { _ = try execute("BEGIN IMMEDIATE") }
        let outcome = runScript(script, limit: 1)
        if let failure = outcome.failure {
            let open = sqlite3_get_autocommit(handle) == 0
            if open { _ = try? execute("ROLLBACK") }
            let kept = !open && (outcome.failedStatement ?? 1) > 1
            throw SQLiteFailure(message: "Statement \(outcome.failedStatement ?? 1): \(failure). " + (kept ? "The statements before it ran." : "Nothing was imported."))
        }
        if sqlite3_get_autocommit(handle) == 0 { _ = try execute("COMMIT") }
        return SQLImportResult(statements: outcome.statements, changes: outcome.result.changes)
    }

    // MARK: Sample rows

    /// Made-up rows for a table, from each column's name and type. Columns with
    /// a default keep it, a rowid alias is left to SQLite, and a foreign key
    /// takes values that exist in the table it points to.
    func sampleRows(table: SQLiteTable, count: Int, seed: UInt64) throws -> (columns: [String], rows: [[SQLiteValue]]) {
        let columns = try self.columns(of: table.name)
        let keys = try foreignKeys(of: table.name)
        let unique = Set(try indexes(of: table.name).filter { $0.unique && $0.columns.count == 1 }.map { $0.columns[0] })
        let alias = table.withoutRowID ? nil : try rowidAlias(of: table.name, columns: columns)
        var parents: [(columns: [String], rows: [[SQLiteValue]])] = []
        let writable = Set(columns.filter { !$0.isGenerated && $0.name != alias }.map(\.name))
        var assigned: Set<String> = []
        for key in keys where !writable.isDisjoint(with: key.from) {
            guard writable.isSuperset(of: key.from), assigned.isDisjoint(with: key.from) else {
                throw SQLiteFailure(message: "These foreign keys overlap or use generated values. Add rows with the row editor.")
            }
            let target: [String]
            if key.to.allSatisfy(\.isEmpty) {
                target = try self.columns(of: key.table).filter { $0.primaryKey > 0 }
                    .sorted { $0.primaryKey < $1.primaryKey }.map(\.name)
            } else {
                target = key.to
            }
            guard target.count == key.from.count else {
                throw SQLiteFailure(message: "The foreign key to \(key.table) does not match its primary key.")
            }
            let names = target.map(Self.quote)
            let complete = names.map { "\($0) IS NOT NULL" }.joined(separator: " AND ")
            let sql = "SELECT DISTINCT \(names.joined(separator: ", ")) FROM main.\(Self.quote(key.table)) WHERE \(complete) LIMIT 500"
            let rows = try execute(sql, limit: 500).rows
            if rows.isEmpty, columns.contains(where: { key.from.contains($0.name) && ($0.notNull || $0.primaryKey > 0) }) {
                throw SQLiteFailure(message: "Add rows to \(key.table) before generating rows for \(table.name).")
            }
            parents.append((key.from, rows))
            assigned.formUnion(key.from)
        }
        // Numbered after the rows there, so unique values do not repeat earlier ones.
        var start = 1
        for sql in ["SELECT max(rowid) FROM main.\(Self.quote(table.name))", "SELECT count(*) FROM main.\(Self.quote(table.name))"] {
            if case let .integer(value)? = (try? execute(sql))?.rows.first?.first {
                start = Int(value) + 1
                break
            }
        }
        let filled = columns.filter { column in
            writable.contains(column.name) && (column.defaultValue == nil || column.primaryKey > 0 || assigned.contains(column.name))
        }
        var generator = SampleData.Generator(seed: seed)
        let rows = (0..<count).map { offset in
            var references: [String: SQLiteValue] = [:]
            for parent in parents {
                let chosen = parent.rows.randomElement(using: &generator) ?? Array(repeating: .null, count: parent.columns.count)
                for (column, value) in zip(parent.columns, chosen) { references[column] = value }
            }
            return filled.map { column -> SQLiteValue in
                if let value = references[column.name] { return value }
                return SampleData.value(for: column, table: table.name, row: start + offset, unique: unique.contains(column.name) || column.primaryKey > 0, using: &generator)
            }
        }
        return (filled.map(\.name), rows)
    }
}

// MARK: Sample data

/// Plausible values for a column, chosen from its name, then its type.
enum SampleData {
    /// SplitMix64: the same seed gives the same rows, so a preview is what gets added.
    struct Generator: RandomNumberGenerator {
        var state: UInt64
        init(seed: UInt64) { state = seed }
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
    }

    enum Kind: Equatable {
        case email, firstName, lastName, personName, username, itemName, title, city, country, phone, url, address
        case date, dateTime, year, age, quantity, money, rating, score, flag, status, sentence, code, color, category, uuid
        case latitude, longitude, generic
    }

    static let firstNames = ["Ana", "Ben", "Chen", "Dara", "Eli", "Fatima", "Gus", "Hana", "Ivan", "Jade", "Kofi", "Lena", "Marco", "Nia", "Omar", "Priya", "Quinn", "Rosa", "Sam", "Tara", "Uma", "Victor", "Wen", "Yara", "Zoe"]
    static let lastNames = ["Adams", "Brooks", "Costa", "Diaz", "Evans", "Fischer", "Garcia", "Hughes", "Ito", "Jensen", "Kim", "Lopez", "Moreau", "Novak", "Okafor", "Patel", "Rossi", "Silva", "Tanaka", "Ueda", "Varga", "Weber", "Young", "Zhang"]
    static let adjectives = ["amber", "blue", "bright", "calm", "cedar", "coral", "compact", "golden", "light", "quiet", "silver", "small", "smart", "solid", "swift", "travel", "wooden"]
    static let things = ["lamp", "chair", "desk", "kettle", "notebook", "backpack", "bottle", "camera", "clock", "headphones", "jacket", "keyboard", "mug", "plant pot", "speaker", "tent", "umbrella", "watch"]
    static let topics = ["Python", "SQLite", "gardening", "cooking", "travel", "music", "astronomy", "chess", "design", "running"]
    static let cities = ["Lisbon", "Nairobi", "Osaka", "Toronto", "Kraków", "Austin", "Seoul", "Bogotá", "Lyon", "Melbourne", "Cairo", "Oslo"]
    static let countries = ["Portugal", "Kenya", "Japan", "Canada", "Poland", "United States", "South Korea", "Colombia", "France", "Australia", "Egypt", "Norway"]
    static let streets = ["Market Street", "Oak Avenue", "River Road", "Station Lane", "Hill Street", "Park Row"]
    static let categories = ["books", "garden", "kitchen", "music", "office", "outdoor", "sport", "tools", "toys", "travel"]
    static let statuses = ["new", "active", "paused", "done"]
    static let colors = ["red", "orange", "yellow", "green", "blue", "purple", "black", "white"]
    static let sentences = [
        "Arrived on time and works well.",
        "Needs a second look next week.",
        "Bought for the spring project.",
        "Kept in the top drawer.",
        "Ask before lending it out.",
        "Replaced the old one.",
        "Good value for the price.",
        "Check the battery first.",
    ]
    /// Tables of things with titles rather than product names.
    private static let works = ["book", "post", "article", "movie", "film", "song", "album", "course", "lesson", "note", "recipe", "event", "project", "task", "episode", "podcast", "game", "chapter"]
    private static let people = ["user", "people", "person", "customer", "student", "employee", "member", "author", "contact", "staff", "teacher", "client", "patient", "player", "friend", "owner", "reader"]

    static func kind(column: String, table: String) -> Kind {
        let name = column.lowercased()
        let parts = Set(name.split(whereSeparator: { $0 == "_" || $0 == " " }).map(String.init))
        func has(_ words: String...) -> Bool { words.contains { parts.contains($0) || name == $0 } }
        func contains(_ words: String...) -> Bool { words.contains { name.contains($0) } }
        if contains("email", "e_mail") { return .email }
        if has("uuid", "guid") { return .uuid }
        if contains("first_name", "firstname", "given_name") { return .firstName }
        if contains("last_name", "lastname", "surname", "family_name") { return .lastName }
        if has("username", "login", "handle", "nickname") { return .username }
        if has("full_name", "fullname", "person", "author", "customer", "owner", "student", "employee", "contact", "teacher") { return .personName }
        if name == "name" || has("name") {
            let owner = table.lowercased()
            if people.contains(where: { owner.contains($0) }) { return .personName }
            return works.contains(where: { owner.contains($0) }) ? .title : .itemName
        }
        if has("title", "subject", "headline") { return .title }
        if has("city", "town") { return .city }
        if has("country") { return .country }
        if has("phone", "mobile", "tel", "telephone") { return .phone }
        if has("url", "website", "link", "homepage", "site") { return .url }
        if has("address", "street") { return .address }
        if has("lat", "latitude") { return .latitude }
        if has("lon", "lng", "longitude") { return .longitude }
        if name.hasPrefix("is_") || name.hasPrefix("has_") || name.hasPrefix("can_") { return .flag }
        if has("code", "sku", "serial", "isbn", "ref", "reference", "barcode") { return .code }
        if has("year") { return .year }
        if has("age") { return .age }
        if has("date", "day", "born", "birthday", "birth", "dob", "deadline", "due", "joined", "hired", "since", "purchased", "bought", "ordered", "shipped", "delivered", "expires") { return .date }
        if name.hasSuffix("_at") || has("time", "timestamp", "datetime", "created", "updated", "modified", "taken", "returned", "checked", "started", "ended") { return .dateTime }
        if has("price", "cost", "amount", "total", "salary", "balance", "fee", "budget", "revenue", "paid") { return .money }
        if has("qty", "quantity", "count", "stock", "pages", "number", "num", "copies", "items", "size") { return .quantity }
        if has("rating", "stars") { return .rating }
        if has("score", "grade", "points", "percent", "progress") { return .score }
        if has("active", "enabled", "done", "completed", "flag", "visible", "verified", "published", "archived") { return .flag }
        if has("status", "state") { return .status }
        if has("description", "notes", "note", "comment", "comments", "text", "body", "bio", "summary", "content", "message", "details") { return .sentence }
        if has("color", "colour") { return .color }
        if has("category", "type", "kind", "genre", "tag", "group", "department", "topic") { return .category }
        return .generic
    }

    static func value(for column: SQLiteColumn, table: String, row: Int, unique: Bool, using generator: inout Generator) -> SQLiteValue {
        let affinity = column.affinity
        let kind = kind(column: column.name, table: table)
        func pick(_ list: [String]) -> String { list.randomElement(using: &generator) ?? list[0] }
        func number(_ range: ClosedRange<Int>) -> Int { Int.random(in: range, using: &generator) }
        let epoch = 1_704_067_200 + number(0...729) * 86_400 + number(8...19) * 3600 + number(0...3) * 900
        let date = Date(timeIntervalSince1970: TimeInterval(epoch))
        let suffix = unique ? "-\(row)" : ""

        // Numbers first, for a column that stores numbers whatever its name says.
        switch kind {
        case .year: return .integer(Int64(unique ? 1900 + row : number(1990...2025)))
        case .age: return .integer(Int64(number(18...80)))
        case .quantity: return .integer(Int64(unique ? row : number(0...120)))
        case .rating: return .integer(Int64(number(1...5)))
        case .score: return .integer(Int64(number(0...100)))
        case .flag: return .integer(Int64(number(0...1)))
        case .money:
            let cents = number(199...99_999)
            return affinity == .integer ? .integer(Int64(cents / 100)) : .real(Double(cents) / 100)
        case .latitude: return .real(Double(number(-60_000...60_000)) / 1000)
        case .longitude: return .real(Double(number(-180_000...180_000)) / 1000)
        case .date, .dateTime:
            if affinity == .integer || affinity == .numeric { return .integer(Int64(epoch)) }
            if affinity == .real { return .real(Double(epoch)) }
        default: break
        }
        if affinity == .integer || affinity == .numeric { return .integer(Int64(unique ? row : number(1...1000))) }
        if affinity == .real { return .real(unique ? Double(row) + 0.5 : Double(number(0...100_000)) / 100) }
        if affinity == .blob, column.type.uppercased().contains("BLOB") {
            return .bytes(Data((0..<8).map { _ in UInt8.random(in: 0...255, using: &generator) }))
        }

        let first = pick(firstNames), last = pick(lastNames)
        let text: String = switch kind {
        case .email: "\(first.lowercased()).\(last.lowercased())\(unique ? String(row) : String(number(1...99)))@example.com"
        case .firstName: first + suffix
        case .lastName: last + suffix
        case .personName: "\(first) \(last)" + suffix
        case .username: "\(first.lowercased())_\(last.lowercased().prefix(1))\(unique ? row : number(1...99))"
        case .itemName: "\(pick(adjectives).capitalized) \(pick(things))" + suffix
        case .title: Self.title(pick(adjectives), pick(nouns), pick(topics), number(0...2)) + (unique ? ", part \(row)" : "")
        case .city: pick(cities) + suffix
        case .country: pick(countries) + suffix
        case .phone: "+1 555 \(String(format: "%04d", unique ? row % 10_000 : number(100...9999)))"
        case .url: "https://example.com/\(pick(topics).lowercased())/\(unique ? row : number(1...999))"
        case .address: "\(number(1...240)) \(pick(streets))" + suffix
        case .date: Self.format(date, "yyyy-MM-dd")
        case .dateTime: Self.format(date, "yyyy-MM-dd HH:mm")
        case .status: pick(statuses) + suffix
        case .sentence: pick(sentences)
        case .code: "\(String(column.name.uppercased().filter(\.isLetter).prefix(3)))-\(String(format: "%05d", unique ? row : number(1...99_999)))"
        case .color: pick(colors) + suffix
        case .category: pick(categories) + suffix
        case .uuid: Self.uuid(using: &generator)
        default: "\(column.name) \(row)"
        }
        return .text(text)
    }

    static let nouns = ["garden", "river", "map", "letter", "harbor", "lantern", "orchard", "window", "compass", "island", "bridge", "notebook"]

    private static func title(_ adjective: String, _ noun: String, _ topic: String, _ form: Int) -> String {
        switch form {
        case 0: "The \(adjective.capitalized) \(noun.capitalized)"
        case 1: "Notes on \(topic)"
        default: "A Guide to \(topic.prefix(1).uppercased() + topic.dropFirst())"
        }
    }

    private static func uuid(using generator: inout Generator) -> String {
        let hex = (0..<16).map { _ in String(format: "%02x", UInt8.random(in: 0...255, using: &generator)) }.joined()
        let digits = Array(hex)
        func part(_ from: Int, _ count: Int) -> String { String(digits[from..<(from + count)]) }
        return "\(part(0, 8))-\(part(8, 4))-4\(part(13, 3))-a\(part(17, 3))-\(part(20, 12))"
    }

    private static func format(_ date: Date, _ pattern: String) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = pattern
        return formatter.string(from: date)
    }
}

// MARK: JSON rows

/// An array of JSON objects read as a table: a column per key, in the order
/// the keys first appear, and a row per object. null stays NULL; true and
/// false become 1 and 0; a nested object or array is kept as JSON text.
enum JSONRows {
    static func parse(_ text: String) throws -> (columns: [String], rows: [[String?]]) {
        guard let data = text.data(using: .utf8) else { throw SQLiteFailure(message: "The text is not UTF-8.") }
        let parsed: Any
        do {
            parsed = try JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
        } catch {
            throw SQLiteFailure(message: "This is not valid JSON: \(error.localizedDescription)")
        }
        var items: [Any]
        if let array = parsed as? [Any] {
            items = array
        } else if let object = parsed as? [String: Any], let array = object.values.first(where: { $0 is [Any] }) as? [Any], object.count == 1 {
            items = array
        } else if let object = parsed as? [String: Any] {
            items = [object]
        } else {
            throw SQLiteFailure(message: "Expected an array of objects, such as [{\"name\": \"Ana\"}].")
        }
        if items.allSatisfy({ $0 is [Any] }) {
            let width = items.map { ($0 as? [Any])?.count ?? 0 }.max() ?? 0
            let columns = (0..<width).map { "column\($0 + 1)" }
            return (columns, items.map { item in
                let values = item as? [Any] ?? []
                return (0..<width).map { $0 < values.count ? cell(values[$0]) : nil }
            })
        }
        guard items.allSatisfy({ $0 is [String: Any] }) else {
            throw SQLiteFailure(message: "Every item of the array has to be an object, such as {\"name\": \"Ana\"}.")
        }
        let objects = items.compactMap { $0 as? [String: Any] }
        var seen = Set<String>()
        var keys: [String] = []
        for object in objects {
            for key in object.keys.sorted(by: { position(of: $0, in: text) < position(of: $1, in: text) }) where seen.insert(key).inserted {
                keys.append(key)
            }
        }
        return (keys, objects.map { object in keys.map { key in object[key].flatMap(cell) } })
    }

    private static func position(of key: String, in text: String) -> Int {
        guard let range = text.range(of: "\"" + key + "\"") else { return .max }
        return text.distance(from: text.startIndex, to: range.lowerBound)
    }

    private static func cell(_ value: Any) -> String? {
        switch value {
        case is NSNull: return nil
        case let number as NSNumber:
            if CFGetTypeID(number) == CFBooleanGetTypeID() { return number.boolValue ? "1" : "0" }
            if CFNumberIsFloatType(number as CFNumber) { return "\(number.doubleValue)" }
            return number.stringValue
        case let string as String: return string
        default:
            guard JSONSerialization.isValidJSONObject(value),
                  let data = try? JSONSerialization.data(withJSONObject: value, options: [.sortedKeys, .withoutEscapingSlashes]) else { return nil }
            return String(decoding: data, as: UTF8.self)
        }
    }
}
