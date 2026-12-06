import Foundation
import SQLite3

// MARK: Reading a CREATE TABLE statement

/// Finds the columns of a CREATE TABLE statement, so one column can be
/// changed while the rest of the statement stays exactly as it was written.
enum SQLiteCreateTable {
    struct Token {
        enum Kind { case word, quoted, string, number, symbol }
        let kind: Kind
        let text: String
        /// Where the token is, in characters of the statement.
        let start: Int
        let end: Int
        var upper: String { text.uppercased() }
        func isSymbol(_ symbol: String) -> Bool { kind == .symbol && text == symbol }
    }

    /// One rule of a column as written, such as `NOT NULL` or `DEFAULT 0`.
    struct Constraint: Equatable {
        /// The word that starts it: PRIMARY, NOT, NULL, UNIQUE, CHECK, DEFAULT,
        /// COLLATE, REFERENCES, GENERATED or AS.
        let kind: String
        let text: String
        /// For DEFAULT, the value after the word.
        let value: String?
    }

    struct Column {
        let name: String
        /// The name as written, quotes and all.
        let written: String
        /// The declared type as written, or "".
        let type: String
        let constraints: [Constraint]
        /// The whole definition, in characters of the statement.
        let range: Range<Int>
    }

    static let constraintWords: Set<String> = ["CONSTRAINT", "PRIMARY", "NOT", "NULL", "UNIQUE", "CHECK", "DEFAULT", "COLLATE", "REFERENCES", "GENERATED", "AS"]
    private static let tableConstraintWords: Set<String> = ["CONSTRAINT", "PRIMARY", "UNIQUE", "CHECK", "FOREIGN"]

    static func tokens(_ c: [Character]) -> [Token] {
        var found: [Token] = []
        var i = 0
        func add(_ kind: Token.Kind, from start: Int) {
            found.append(Token(kind: kind, text: String(c[start..<i]), start: start, end: i))
        }
        func isWord(_ character: Character) -> Bool { character.isLetter || character.isNumber || character == "_" || character == "$" }
        while i < c.count {
            let character = c[i]
            let next: Character? = i + 1 < c.count ? c[i + 1] : nil
            let start = i
            if character.isWhitespace {
                i += 1
            } else if character == "-", next == "-" {
                while i < c.count, c[i] != "\n" { i += 1 }
            } else if character == "/", next == "*" {
                i += 2
                while i < c.count, !(c[i] == "*" && i + 1 < c.count && c[i + 1] == "/") { i += 1 }
                i = min(i + 2, c.count)
            } else if character == "'" || character == "\"" || character == "`" {
                i += 1
                while i < c.count {
                    if c[i] == character {
                        if i + 1 < c.count, c[i + 1] == character { i += 2; continue }
                        i += 1
                        break
                    }
                    i += 1
                }
                add(character == "'" ? .string : .quoted, from: start)
            } else if character == "[" {
                while i < c.count, c[i] != "]" { i += 1 }
                i = min(i + 1, c.count)
                add(.quoted, from: start)
            } else if character.isNumber || character == ".", character.isNumber || next?.isNumber == true {
                i += 1
                while i < c.count {
                    if isWord(c[i]) || c[i] == "." { i += 1; continue }
                    if c[i] == "+" || c[i] == "-", c[i - 1] == "e" || c[i - 1] == "E" { i += 1; continue }
                    break
                }
                add(.number, from: start)
            } else if isWord(character) {
                while i < c.count, isWord(c[i]) { i += 1 }
                add(.word, from: start)
            } else {
                i += 1
                add(.symbol, from: start)
            }
        }
        return found
    }

    static func unquote(_ token: Token) -> String {
        let text = token.text
        guard token.kind == .quoted || token.kind == .string, text.count >= 2, let first = text.first else { return text }
        let inner = String(text.dropFirst().dropLast())
        return switch first {
        case "[": inner
        default: inner.replacingOccurrences(of: String(repeating: first, count: 2), with: String(first))
        }
    }

    /// The column definitions, in order; nil when the statement has no list
    /// of columns, as `CREATE TABLE t AS SELECT …` has not.
    static func columns(in sql: String) -> [Column]? {
        let characters = Array(sql)
        let all = tokens(characters)
        guard let open = all.firstIndex(where: { $0.isSymbol("(") }),
              !all[..<open].contains(where: { $0.kind == .word && $0.upper == "AS" }) else { return nil }
        var depth = 0
        var close: Int?
        for index in open..<all.count {
            if all[index].isSymbol("(") { depth += 1 }
            if all[index].isSymbol(")") {
                depth -= 1
                if depth == 0 { close = index; break }
            }
        }
        guard let close else { return nil }
        var parts: [Range<Int>] = []
        var start = open + 1
        depth = 0
        for index in (open + 1)..<close {
            let token = all[index]
            if token.isSymbol("(") { depth += 1 }
            if token.isSymbol(")") { depth -= 1 }
            if token.isSymbol(","), depth == 0 {
                parts.append(start..<index)
                start = index + 1
            }
        }
        parts.append(start..<close)
        return parts.compactMap { column(Array(all[$0]), characters) }
    }

    private static func column(_ t: [Token], _ characters: [Character]) -> Column? {
        guard let first = t.first, [.word, .quoted, .string].contains(first.kind),
              !(first.kind == .word && tableConstraintWords.contains(first.upper)) else { return nil }
        func text(_ from: Int, _ to: Int) -> String { String(characters[t[from].start..<t[to].end]) }

        // The type: words up to the first rule, and a size such as (10, 2).
        var j = 1
        while j < t.count, t[j].kind == .word, !constraintWords.contains(t[j].upper) { j += 1 }
        if j > 1, j < t.count, t[j].isSymbol("(") {
            var depth = 0
            while j < t.count {
                if t[j].isSymbol("(") { depth += 1 }
                if t[j].isSymbol(")") {
                    depth -= 1
                    if depth == 0 { j += 1; break }
                }
                j += 1
            }
        }
        let type = j > 1 ? text(1, j - 1) : ""

        // The rules, each from its first word to the next rule's.
        struct Segment { var kind: String; var start: Int; var keyword: Int; var end: Int }
        var segments: [Segment] = []
        var depth = 0
        for k in j..<t.count {
            let token = t[k]
            if depth == 0, token.kind == .word, constraintWords.contains(token.upper) {
                let word = token.upper
                let previous = t[k - 1].upper
                let next = k + 1 < t.count ? t[k + 1].upper : ""
                if let current = segments.last {
                    // Words that belong to the rule being read: ON DELETE SET NULL,
                    // NOT DEFERRABLE, GENERATED ALWAYS AS, DEFAULT NULL, NOT NULL.
                    let belongs = (current.kind == "REFERENCES" && ((word == "NULL" || word == "DEFAULT") && previous == "SET" || word == "NOT" && next == "DEFERRABLE"))
                        || (current.kind == "GENERATED" && word == "AS")
                        || (current.kind == "DEFAULT" && k == current.keyword + 1)
                        || (current.kind == "NOT" && word == "NULL" && k == current.keyword + 1)
                        || (current.kind == "CONSTRAINT" && k == current.keyword + 1)
                    if current.kind == "CONSTRAINT", k > current.keyword + 1 {
                        // CONSTRAINT name NOT NULL is one rule, of the kind after its name.
                        segments[segments.count - 1].kind = word
                        segments[segments.count - 1].keyword = k
                    } else if !belongs {
                        segments.append(Segment(kind: word, start: k, keyword: k, end: k + 1))
                    }
                } else {
                    segments.append(Segment(kind: word, start: k, keyword: k, end: k + 1))
                }
            } else if segments.isEmpty {
                segments.append(Segment(kind: "", start: k, keyword: k, end: k + 1))
            }
            if token.isSymbol("(") { depth += 1 }
            if token.isSymbol(")") { depth -= 1 }
            segments[segments.count - 1].end = k + 1
        }
        let constraints = segments.map { segment in
            Constraint(
                kind: segment.kind,
                text: text(segment.start, segment.end - 1),
                value: segment.kind == "DEFAULT" && segment.keyword + 1 < segment.end ? text(segment.keyword + 1, segment.end - 1) : nil
            )
        }
        return Column(name: unquote(first), written: first.text, type: type, constraints: constraints, range: first.start..<t[t.count - 1].end)
    }

    /// The definition with another type, and NOT NULL and the default changed
    /// when they are given; every other rule stays as written.
    static func rewritten(_ column: Column, type: String, notNull: Bool?, defaultClause: String??) -> String {
        var parts = column.constraints.map { (kind: $0.kind, text: $0.text) }
        if let notNull {
            if notNull, !parts.contains(where: { $0.kind == "NOT" }) {
                parts.removeAll { $0.kind == "NULL" }
                insert((kind: "NOT", text: "NOT NULL"), into: &parts)
            } else if !notNull {
                parts.removeAll { $0.kind == "NOT" }
            }
        }
        if case let .some(clause) = defaultClause {
            if let index = parts.firstIndex(where: { $0.kind == "DEFAULT" }) {
                parts.remove(at: index)
                parts.removeAll { $0.kind == "DEFAULT" }
                if let clause { parts.insert((kind: "DEFAULT", text: clause), at: index) }
            } else if let clause {
                insert((kind: "DEFAULT", text: clause), into: &parts)
            }
        }
        return ([column.written] + (type.isEmpty ? [] : [type]) + parts.map(\.text)).joined(separator: " ")
    }

    /// The statement with one column's definition replaced.
    static func replacing(_ column: Column, with definition: String, in sql: String) -> String {
        var characters = Array(sql)
        characters.replaceSubrange(column.range, with: Array(definition))
        return String(characters)
    }

    /// The order rules are usually written in, for where a new one goes.
    private static let order = ["PRIMARY", "NOT", "NULL", "UNIQUE", "CHECK", "DEFAULT", "COLLATE", "REFERENCES", "GENERATED", "AS"]

    private static func insert(_ part: (kind: String, text: String), into parts: inout [(kind: String, text: String)]) {
        let rank = order.firstIndex(of: part.kind) ?? order.count
        let index = parts.firstIndex { (order.firstIndex(of: $0.kind) ?? order.count) > rank } ?? parts.count
        parts.insert(part, at: index)
    }
}

// MARK: Columns as they are

extension SQLiteColumnDraft {
    /// The types a STRICT table accepts.
    static let strictTypes: [(name: String, meaning: String)] = [
        ("INTEGER", "Whole numbers"),
        ("TEXT", "Text"),
        ("REAL", "Numbers with a fraction"),
        ("BLOB", "Bytes, such as an image"),
        ("ANY", "Any value, kept as given"),
    ]

    /// What a declared type keeps, from the affinity SQLite gives it.
    static func meaning(of type: String) -> String {
        switch SQLiteColumn(name: "", type: type, notNull: false, defaultValue: nil, primaryKey: 0, hidden: 0).affinity {
        case .integer: "Whole numbers"
        case .text: "Text"
        case .real: "Numbers with a fraction"
        case .numeric: "Numbers, kept exact where possible"
        case .blob: type.isEmpty ? "Any value" : "Any value, kept as given"
        }
    }

    /// A column of a table, as the editor starts from it.
    init(existing column: SQLiteColumn) {
        self.init(name: column.name, type: column.type, primaryKey: column.primaryKey > 0, notNull: column.notNull)
        (defaultKind, defaultText) = Self.defaultKind(of: column.defaultValue)
    }

    /// The kind of default a column has, from the default as SQLite reports it.
    static func defaultKind(of written: String?) -> (Default, String) {
        guard let written = written?.trimmingCharacters(in: .whitespaces) else { return (.none, "") }
        switch written.uppercased() {
        case "NULL": return (.null, "")
        case "CURRENT_TIMESTAMP": return (.now, "")
        case "CURRENT_DATE": return (.today, "")
        default: break
        }
        if written.count >= 2, written.hasPrefix("'"), written.hasSuffix("'") {
            let inner = String(written.dropFirst().dropLast())
            if !inner.replacingOccurrences(of: "''", with: "").contains("'") {
                return (.value, inner.replacingOccurrences(of: "''", with: "'"))
            }
        }
        if CSV.isInteger(written) || CSV.isReal(written) { return (.value, written) }
        return (.expression, written)
    }

    /// True when `other` has the same name, type, NOT NULL and default.
    func sameAs(_ other: SQLiteColumnDraft) -> Bool {
        name.trimmingCharacters(in: .whitespaces) == other.name && !typeOrRulesDiffer(from: other)
    }

    func typeOrRulesDiffer(from other: SQLiteColumnDraft) -> Bool {
        type != other.type || notNull != other.notNull || defaultDiffers(from: other)
    }

    func defaultDiffers(from other: SQLiteColumnDraft) -> Bool {
        defaultKind != other.defaultKind || [.value, .expression].contains(defaultKind) && defaultText != other.defaultText
    }
}

extension SQLiteDDL {
    static func defaultClause(_ column: SQLiteColumnDraft) -> String? {
        switch column.defaultKind {
        case .none: nil
        case .null: "DEFAULT NULL"
        default: defaultValue(column).map { "DEFAULT " + $0 }
        }
    }

    /// The default as an expression; nil when there is none or it is NULL.
    static func defaultValue(_ column: SQLiteColumnDraft) -> String? {
        switch column.defaultKind {
        case .none, .null: nil
        case .now: "CURRENT_TIMESTAMP"
        case .today: "CURRENT_DATE"
        case .value: literal(column.defaultText, type: column.type)
        case .expression: parenthesized(column.defaultText)
        }
    }

    /// An expression in parentheses, as a default that is not a plain value must be.
    static func parenthesized(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        var depth = 0
        var wrapped = trimmed.hasPrefix("(") && trimmed.hasSuffix(")")
        if wrapped {
            for (offset, character) in trimmed.enumerated() {
                if character == "(" { depth += 1 }
                if character == ")" { depth -= 1 }
                if depth == 0, offset < trimmed.count - 1 { wrapped = false; break }
            }
        }
        return wrapped ? trimmed : "(" + trimmed + ")"
    }
}

// MARK: Changing a column

extension SQLiteDatabase {
    /// What changing a column did to its values, and the statements it ran.
    struct ColumnChange: Sendable, Equatable {
        var script = ""
        /// True when the table was rebuilt, not only a column renamed.
        var rebuilt = false
        var rows = 0
        /// Values stored as another type now, such as the text '42' as 42.
        var converted = 0
        /// Up to three of them, such as `'42' → 42`.
        var examples: [String] = []
        /// Under a number type, values that are not numbers and stay as they are.
        var notNumbers = 0
        /// Empty values given the default, so the column could be required.
        var filled = 0
        fileprivate var dataVersion: SQLiteValue?
        fileprivate var schemaVersion: SQLiteValue?
        fileprivate var connectionChanges: Int64?

        var summary: String {
            var parts: [String] = []
            if converted > 0 {
                parts.append("\(converted.formatted()) value\(converted == 1 ? "" : "s") \(converted == 1 ? "is" : "are") converted" + (examples.first.map { ", such as \($0)" } ?? "") + ".")
            }
            if notNumbers > 0 {
                parts.append("\(notNumbers.formatted()) \(notNumbers == 1 ? "is not a number and stays" : "are not numbers and stay") as \(notNumbers == 1 ? "it is" : "they are").")
            }
            if filled > 0 {
                parts.append("\(filled.formatted()) empty value\(filled == 1 ? " gets" : "s get") the default.")
            }
            if parts.isEmpty {
                parts.append(rows == 0 ? "The table has no rows, so no value changes." : "Every value stays as it is.")
            }
            return parts.joined(separator: " ")
        }
    }

    /// Renames a column, changes its type, NOT NULL or default, or all of
    /// them, as one unit. Only a rename is an ALTER TABLE; anything else
    /// rebuilds the table, since SQLite cannot change a column in place: the
    /// table moves aside, a new one is made from its CREATE statement with
    /// this column changed, the rows are copied over, and the indexes and
    /// triggers are made again. Tables, views and triggers that name it keep
    /// working, because the new table has the old one's name.
    ///
    /// With `keep` false everything is rolled back afterwards, to show what
    /// the change would do.
    @discardableResult
    func changeColumn(table: SQLiteTable, column: String, from old: SQLiteColumnDraft, to new: SQLiteColumnDraft, keep: Bool, preview: ColumnChange? = nil) throws -> ColumnChange {
        let handle = try connection()
        let name = new.name.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { throw SQLiteFailure(message: "Give the column a name.") }
        guard table.kind == "table" else { throw SQLiteFailure(message: "Only a table's columns can be changed.") }
        let renamed = name != column
        let rebuild = new.typeOrRulesDiffer(from: old)
        guard renamed || rebuild else { return ColumnChange() }
        if rebuild, sqlite3_get_autocommit(handle) == 0 {
            throw SQLiteFailure(message: "A transaction is open. Commit or roll it back first: changing a column's type or rules rebuilds the table, which needs a transaction of its own.")
        }
        // Dropping the old table would otherwise delete or refuse the rows
        // that point to it; foreign keys cannot be turned off inside a transaction.
        let enforced = try rebuild && execute("PRAGMA foreign_keys").rows.first?.first == .integer(1)
        if enforced { _ = try execute("PRAGMA foreign_keys = OFF") }
        defer { if enforced { _ = try? execute("PRAGMA foreign_keys = ON") } }

        var outcome = ColumnChange(rebuilt: rebuild)
        var statements: [String] = []
        func run(_ sql: String) throws {
            _ = try execute(sql)
            statements.append(sql.hasSuffix(";") ? sql : sql + ";")
        }

        if rebuild { _ = try execute("BEGIN IMMEDIATE") }
        do {
            _ = try execute("SAVEPOINT pythilo_column")
            let dataVersion = try metadata("PRAGMA main.data_version").first?.first
            let schemaVersion = try metadata("PRAGMA main.schema_version").first?.first
            if let preview, preview.dataVersion != dataVersion || preview.schemaVersion != schemaVersion || preview.connectionChanges != sqlite3_total_changes64(handle) {
                throw SQLiteFailure(message: "The database changed after the preview. Review the refreshed preview before saving.")
            }
            outcome.dataVersion = dataVersion
            outcome.schemaVersion = schemaVersion
            let currentSQL = try metadata("SELECT sql FROM main.sqlite_schema WHERE name = ? AND type = 'table'", bindings: [.text(table.name)])
            guard currentSQL.first?.first == .text(table.sql) else {
                throw SQLiteFailure(message: "The table schema changed. Reload the table before changing its columns.")
            }
            if renamed { try run("ALTER TABLE main.\(Self.quote(table.name)) RENAME COLUMN \(Self.quote(column)) TO \(Self.quote(name))") }
            if rebuild { try rebuildTable(table, column: name, old: old, new: new, run: run, outcome: &outcome) }
            if keep {
                _ = try execute("RELEASE pythilo_column")
                if rebuild { _ = try execute("COMMIT") }
            } else {
                _ = try execute("ROLLBACK TO pythilo_column")
                _ = try execute("RELEASE pythilo_column")
                if rebuild { _ = try execute("ROLLBACK") }
            }
        } catch {
            if rebuild {
                _ = try? execute("ROLLBACK")
            } else {
                _ = try? execute("ROLLBACK TO pythilo_column")
                _ = try? execute("RELEASE pythilo_column")
            }
            throw error
        }

        outcome.connectionChanges = sqlite3_total_changes64(handle)
        if rebuild {
            var script = ["-- SQLite cannot change a column in place, so the table is rebuilt."]
            if enforced { script.append("PRAGMA foreign_keys = OFF;") }
            script.append("BEGIN IMMEDIATE;")
            script += statements
            script.append("COMMIT;")
            if enforced { script.append("PRAGMA foreign_keys = ON;") }
            outcome.script = script.joined(separator: "\n")
        } else {
            outcome.script = statements.joined(separator: "\n")
        }
        return outcome
    }

    private func number(_ sql: String, _ bindings: [SQLiteValue?] = []) throws -> Int {
        if case let .integer(value)? = try execute(sql, bindings: bindings).rows.first?.first { return Int(value) }
        throw SQLiteFailure(message: "SQLite did not return the expected row count.")
    }

    private func rebuildTable(_ table: SQLiteTable, column: String, old: SQLiteColumnDraft, new: SQLiteColumnDraft, run: (String) throws -> Void, outcome: inout ColumnChange) throws {
        let found = try execute("SELECT sql FROM main.sqlite_schema WHERE type = 'table' AND name = ?", bindings: [.text(table.name)])
        guard case let .text(created)? = found.rows.first?.first,
              let definition = SQLiteCreateTable.columns(in: created)?.first(where: { $0.name.lowercased() == column.lowercased() }) else {
            throw SQLiteFailure(message: "The CREATE statement of \(table.name) could not be read here. Change the column with SQL instead.")
        }
        let existing = try self.columns(of: table.name)
        guard let current = existing.first(where: { $0.name.lowercased() == column.lowercased() }) else {
            throw SQLiteFailure(message: "\(table.name) has no column named \(column).")
        }
        let tableName = SQLiteDDL.name(table.name)
        let columnName = SQLiteDDL.name(current.name)
        let typeChanged = new.type != old.type
        // The rowid under a name no column hides, for keeping each row's rowid and order.
        let hiddenRowID = Self.hiddenRowID(in: existing)
        let oldAlias = table.withoutRowID ? nil : try rowidAlias(of: table.name, columns: existing)
        let sourceRowID = (oldAlias.map(Self.quote) ?? hiddenRowID)
        outcome.rows = try number("SELECT count(*) FROM main.\(tableName)")
        if !table.withoutRowID, sourceRowID == nil, outcome.rows > 0 {
            throw SQLiteFailure(message: "This table hides its rowid under all three names. Its row identities cannot be preserved.")
        }

        // A required column needs a value in every row: the default fills the empty ones.
        var fill: String?
        if new.notNull {
            let empty = try number("SELECT count(*) FROM main.\(tableName) WHERE \(columnName) IS NULL")
            if empty > 0 {
                guard let value = SQLiteDDL.defaultValue(new) else {
                    throw SQLiteFailure(message: "\(empty.formatted()) row\(empty == 1 ? " has" : "s have") no value in \(current.name), so it cannot be required yet. Give it a default to fill \(empty == 1 ? "that row" : "them") with, or fill \(empty == 1 ? "it" : "them") in first.")
                }
                fill = value
                outcome.filled = empty
            }
        }

        // What the new type does to the values, tried on a copy of them.
        if typeChanged, !current.isGenerated {
            let probeType = table.strict && new.type.uppercased() == "ANY" ? "" : new.type
            let probe = "temp." + Self.quote("pythilo_probe_\(UUID().uuidString)")
            _ = try execute("CREATE TABLE \(probe) (o, v \(probeType))")
            _ = try execute("INSERT INTO \(probe) SELECT \(columnName), \(columnName) FROM main.\(tableName)" + ((table.withoutRowID ? nil : sourceRowID).map { " ORDER BY \($0)" } ?? ""))
            outcome.converted = try number("SELECT count(*) FROM \(probe) WHERE typeof(o) <> typeof(v)")
            outcome.examples = try execute(
                "SELECT quote(o), quote(v) FROM \(probe) WHERE typeof(o) <> typeof(v) OR CAST(o AS TEXT) IS NOT CAST(v AS TEXT) GROUP BY quote(o) ORDER BY min(rowid) LIMIT 3"
            ).rows.map { row in row.map { String($0.display.prefix(24)) }.joined(separator: " → ") }
            let affinity = SQLiteColumn(name: "", type: probeType, notNull: false, defaultValue: nil, primaryKey: 0, hidden: 0).affinity
            if [.integer, .real, .numeric].contains(affinity) {
                outcome.notNumbers = try number("SELECT count(*) FROM \(probe) WHERE typeof(v) IN ('text', 'blob')")
            }
            _ = try execute("DROP TABLE \(probe)")
        }

        // Everything that goes with the table and is dropped with it.
        let attached = try metadata(
            "SELECT sql FROM main.sqlite_schema WHERE tbl_name = ? COLLATE NOCASE AND type IN ('index', 'trigger') AND sql IS NOT NULL ORDER BY type = 'trigger', rowid",
            bindings: [.text(table.name)]
        ).compactMap { row -> String? in
            if case let .text(sql)? = row.first { return sql }
            return nil
        }
        var sequence: Int64?
        if try number("SELECT count(*) FROM main.sqlite_schema WHERE name = 'sqlite_sequence'") > 0,
           case let .integer(value)? = try metadata("SELECT seq FROM main.sqlite_sequence WHERE name = ?", bindings: [.text(table.name)]).first?.first {
            sequence = value
        }
        let brokenBefore = try metadata("PRAGMA main.foreign_key_check")

        let taken = Set(try metadata("SELECT lower(name) FROM main.sqlite_schema UNION SELECT lower(name) FROM temp.sqlite_schema").map { $0[0].display })
        var aside = table.name + "_old"
        var suffix = 2
        while taken.contains(aside.lowercased()) {
            aside = table.name + "_old\(suffix)"
            suffix += 1
        }

        let rewritten = SQLiteCreateTable.rewritten(
            definition,
            type: typeChanged ? new.type : definition.type,
            notNull: new.notNull != old.notNull ? new.notNull : nil,
            defaultClause: new.defaultDiffers(from: old) ? .some(SQLiteDDL.defaultClause(new)) : .none
        )
        let createSQL = SQLiteCreateTable.replacing(definition, with: rewritten, in: created)

        // With legacy_alter_table on, moving the table aside leaves the
        // references to it in other tables, views and triggers as they are,
        // so they point to the new table once it has the name.
        let legacy = try execute("PRAGMA legacy_alter_table").rows.first?.first == .integer(1)
        if !legacy { try run("PRAGMA legacy_alter_table = ON") }
        do {
            try run("ALTER TABLE main.\(tableName) RENAME TO \(Self.quote(aside))")
        } catch {
            if !legacy { _ = try? execute("PRAGMA legacy_alter_table = OFF") }
            throw error
        }
        if !legacy { try run("PRAGMA legacy_alter_table = OFF") }
        try run(createSQL)

        let newColumns = try columns(of: table.name)
        let newAlias = table.withoutRowID ? nil : try rowidAlias(of: table.name, columns: newColumns)
        let targetRowID = newAlias.map(Self.quote) ?? hiddenRowID
        let copied = existing.filter { !$0.isGenerated }
        var targets = copied.map { Self.quote($0.name) }
        var sources = copied.map { $0.name == current.name && fill != nil ? "coalesce(\(columnName), \(fill ?? "NULL"))" : Self.quote($0.name) }
        if !table.withoutRowID, newAlias == nil, let targetRowID, let sourceRowID {
            targets.insert(targetRowID, at: 0)
            sources.insert(sourceRowID, at: 0)
        }
        let oldTable = "main.\(Self.quote(aside))", newTable = "main.\(tableName)"
        try run("INSERT OR ABORT INTO \(newTable) (\(targets.joined(separator: ", ")))\nSELECT \(sources.joined(separator: ", ")) FROM \(oldTable)")
        guard try number("SELECT count(*) FROM \(newTable)") == outcome.rows else {
            throw SQLiteFailure(message: "The copy changed the number of rows.")
        }
        if outcome.rows > 0 {
            let before: String, after: String
            if table.withoutRowID {
                let keys = existing.filter { $0.primaryKey > 0 }.map { Self.quote($0.name) }
                before = keys.flatMap { ["typeof(\($0))", "hex(CAST(\($0) AS BLOB))"] }.joined(separator: ", ")
                after = before
            } else if let sourceRowID, let targetRowID {
                // A newly added rowid alias may coerce or allocate IDs. Compare each
                // candidate to the old row's ID before accepting the copied key set.
                if let newAlias, newAlias != oldAlias, let index = copied.firstIndex(where: { $0.name == newAlias }),
                   try number("SELECT count(*) FROM \(oldTable) WHERE typeof(\(sources[index])) NOT IN ('integer', 'real', 'text') OR CAST(\(sources[index]) AS NUMERIC) IS NOT \(sourceRowID)") != 0 {
                    throw SQLiteFailure(message: "Changing this key would assign different row IDs.")
                }
                before = sourceRowID
                after = targetRowID
            } else {
                throw SQLiteFailure(message: "The rebuilt table cannot preserve its row IDs.")
            }
            guard try number("SELECT count(*) FROM (SELECT \(before) FROM \(oldTable) EXCEPT SELECT \(after) FROM \(newTable))") == 0 else {
                throw SQLiteFailure(message: "The change would alter existing row identities.")
            }
        }
        try run("DROP TABLE \(oldTable)")
        for sql in attached { try run(sql) }
        if let sequence {
            let quoted = "'" + table.name.replacingOccurrences(of: "'", with: "''") + "'"
            try run("INSERT INTO sqlite_sequence (name, seq) SELECT \(quoted), 0 WHERE NOT EXISTS (SELECT 1 FROM sqlite_sequence WHERE name = \(quoted))")
            try run("UPDATE sqlite_sequence SET seq = max(seq, \(sequence)) WHERE name = \(quoted)")
        }

        let after = try metadata("PRAGMA main.foreign_key_check")
        // WITHOUT ROWID violations have a NULL rowid, so SQLite cannot identify
        // the violating row. Refuse to compare ambiguous violations.
        guard !after.contains(where: { $0[1] == .null }), Set(after).isSubset(of: Set(brokenBefore)) else {
            throw SQLiteFailure(message: "The change would introduce foreign key violations or leave violations whose rows cannot be identified.")
        }
    }
}
