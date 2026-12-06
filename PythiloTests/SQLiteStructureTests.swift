import XCTest
@testable import Pythilo

/// The tools around the SQL tab: SQL colours, tables designed and changed
/// column by column, sample rows, SQL dumps and imports of SQL and JSON.
@MainActor
final class SQLiteStructureTests: XCTestCase {
    private var root: URL!

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory.appending(path: "sqlite-structure-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        SQLiteDatabase.closeConnections(under: root)
        try? FileManager.default.removeItem(at: root)
    }

    private func makeDatabase(_ script: String? = nil, name: String = "test.sqlite") throws -> SQLiteDatabase {
        let url = root.appending(path: name)
        try SQLiteDatabase.create(at: url, script: script)
        return try SQLiteDatabase(url: url)
    }

    private func table(_ database: SQLiteDatabase, _ name: String) throws -> SQLiteTable {
        try XCTUnwrap(try database.tables().first { $0.name == name })
    }

    private func scalar(_ database: SQLiteDatabase, _ sql: String) throws -> SQLiteValue {
        try XCTUnwrap(try database.execute(sql).rows.first?.first)
    }

    // MARK: Highlighting

    func testSQLIsColouredByKindOfToken() {
        let source = "SELECT name, count(*) FROM \"my table\" -- people\nWHERE price > 9.5 AND note = 'it''s' AND id = ?;\nCREATE TABLE t (id integer PRIMARY KEY);"
        let tokens = SyntaxHighlighter.tokens(in: source, filePath: "query.sql")
        func kind(of text: String) -> SyntaxTokenKind? {
            let range = (source as NSString).range(of: text)
            return tokens.first { $0.range == range }?.kind
        }
        XCTAssertEqual(kind(of: "SELECT"), .keyword)
        XCTAssertEqual(kind(of: "WHERE"), .keyword)
        XCTAssertEqual(kind(of: "PRIMARY"), .keyword)
        XCTAssertEqual(kind(of: "count"), .type, "a function name")
        XCTAssertEqual(kind(of: "\"my table\""), .key, "a quoted name")
        XCTAssertEqual(kind(of: "-- people"), .comment)
        XCTAssertEqual(kind(of: "9.5"), .number)
        XCTAssertEqual(kind(of: "'it''s'"), .string, "a doubled quote stays inside the string")
        XCTAssertEqual(kind(of: "?"), .macro, "a parameter")
        XCTAssertEqual(kind(of: "integer"), .attribute, "a column type, in any case")
        XCTAssertNil(kind(of: "name"), "a plain column name keeps the text colour")
        XCTAssertTrue(SyntaxHighlighter.tokens(in: "x = 1", filePath: "notes.txt").isEmpty)
        XCTAssertEqual(EditorKeyboardSymbols.shortcuts(for: "data/shop.sqlite.query.sql").first(where: { $0 == "SELECT " }), "SELECT ")
        XCTAssertFalse(EditorKeyboardSymbols.shortcuts(for: "main.py").contains("SELECT "))
    }

    // MARK: Designing tables

    func testDesignedTableHasEveryRuleItWasGiven() throws {
        let database = try makeDatabase("CREATE TABLE authors (id INTEGER PRIMARY KEY, name TEXT NOT NULL);")
        var author = SQLiteColumnDraft(name: "author_id", type: "INTEGER")
        author.references = "authors"
        author.onDelete = .setNull
        let columns = [
            SQLiteColumnDraft.key(),
            SQLiteColumnDraft(name: "title", type: "TEXT", notNull: true),
            SQLiteColumnDraft(name: "isbn", type: "TEXT", unique: true),
            SQLiteColumnDraft(name: "pages", type: "INTEGER", notNull: true, defaultKind: .value, defaultText: "0"),
            SQLiteColumnDraft(name: "shelf", type: "TEXT", defaultKind: .value, defaultText: "it's new"),
            SQLiteColumnDraft(name: "added", type: "TEXT", defaultKind: .now),
            author,
            SQLiteColumnDraft(name: "order", type: ""),
        ]
        let sql = SQLiteDDL.createTable("books", columns: columns)
        XCTAssertTrue(sql.contains("id INTEGER PRIMARY KEY,"), sql)
        XCTAssertTrue(sql.contains("pages INTEGER NOT NULL DEFAULT 0"), sql)
        XCTAssertTrue(sql.contains("shelf TEXT DEFAULT 'it''s new'"), sql)
        XCTAssertTrue(sql.contains("author_id INTEGER REFERENCES authors ON DELETE SET NULL"), sql)
        XCTAssertTrue(sql.contains("\"order\""), "a keyword is quoted: \(sql)")
        try database.change(sql)

        let made = try database.columns(of: "books")
        XCTAssertEqual(made.map(\.name), ["id", "title", "isbn", "pages", "shelf", "added", "author_id", "order"])
        XCTAssertEqual(made.first { $0.name == "id" }?.primaryKey, 1)
        XCTAssertEqual(made.first { $0.name == "title" }?.notNull, true)
        XCTAssertEqual(made.first { $0.name == "added" }?.defaultValue, "CURRENT_TIMESTAMP")
        XCTAssertEqual(try database.foreignKeys(of: "books").first?.table, "authors")
        XCTAssertTrue(try database.indexes(of: "books").contains { $0.unique && $0.columns == ["isbn"] })

        _ = try database.execute("INSERT INTO books (title) VALUES ('Dune')")
        XCTAssertEqual(try scalar(database, "SELECT pages FROM books"), .integer(0))
        XCTAssertThrowsError(try database.execute("INSERT INTO books (title, author_id) VALUES ('x', 9)"), "the reference is enforced")
    }

    func testTwoKeyColumnsMakeOneCompositeKey() throws {
        let sql = SQLiteDDL.createTable("enrolments", columns: [
            SQLiteColumnDraft(name: "student", type: "INTEGER", primaryKey: true),
            SQLiteColumnDraft(name: "course", type: "TEXT", primaryKey: true, autoIncrement: true),
        ])
        XCTAssertTrue(sql.contains("PRIMARY KEY (student, course)"), sql)
        XCTAssertFalse(sql.contains("AUTOINCREMENT"), sql)
        let database = try makeDatabase()
        try database.change(sql)
        XCTAssertEqual(try database.columns(of: "enrolments").map(\.primaryKey), [1, 2])
    }

    func testAddingRenamingAndDroppingColumns() throws {
        let database = try makeDatabase("CREATE TABLE people (id INTEGER PRIMARY KEY, name TEXT); INSERT INTO people (name) VALUES ('Ana'), ('Ben');")
        let existing = try database.columns(of: "people")
        var required = SQLiteColumnDraft(name: "age", type: "INTEGER", notNull: true)
        XCTAssertNotNil(SQLiteDDL.addColumnProblem(required, existing: existing), "NOT NULL needs a default for the rows already there")
        required.defaultKind = .value
        required.defaultText = "30"
        XCTAssertNil(SQLiteDDL.addColumnProblem(required, existing: existing))
        XCTAssertNotNil(SQLiteDDL.addColumnProblem(SQLiteColumnDraft(name: "NAME"), existing: existing), "names are compared without case")
        try database.change(SQLiteDDL.addColumn("people", required))
        XCTAssertEqual(try scalar(database, "SELECT sum(age) FROM people"), .integer(60))

        let email = SQLiteColumnDraft(name: "email", type: "TEXT", unique: true)
        let sql = SQLiteDDL.addColumn("people", email)
        XCTAssertTrue(sql.contains("CREATE UNIQUE INDEX people_email_unique ON people (email)"), sql)
        try database.change(sql)
        _ = try database.execute("UPDATE people SET email = 'a@example.com' WHERE id = 1")
        XCTAssertThrowsError(try database.execute("UPDATE people SET email = 'a@example.com' WHERE id = 2"), "UNIQUE comes from the index")

        try database.change(SQLiteDDL.renameColumn("people", "name", to: "full name"))
        XCTAssertTrue(try database.columns(of: "people").contains { $0.name == "full name" })
        try database.change(SQLiteDDL.dropColumn("people", "age"))
        XCTAssertFalse(try database.columns(of: "people").contains { $0.name == "age" })
        XCTAssertThrowsError(try database.change(SQLiteDDL.dropColumn("people", "email")), "an indexed column cannot be dropped")
        XCTAssertTrue(try database.columns(of: "people").contains { $0.name == "email" }, "a refused change leaves the table as it was")
    }

    func testTablesAreRenamedCopiedEmptiedAndDropped() throws {
        let database = try makeDatabase(SQLiteSamples.equipment)
        try database.duplicateTable("equipment", as: "equipment copy", withRows: true)
        XCTAssertEqual(try scalar(database, "SELECT count(*) FROM \"equipment copy\""), .integer(7))
        XCTAssertEqual(try database.columns(of: "equipment copy").map(\.name), try database.columns(of: "equipment").map(\.name))
        XCTAssertEqual(try database.foreignKeys(of: "equipment copy").first?.table, "locations", "the copy keeps its rules")
        try database.duplicateTable("checkouts", as: "loans", withRows: false)
        XCTAssertEqual(try scalar(database, "SELECT count(*) FROM loans"), .integer(0))
        XCTAssertTrue(try table(database, "loans").withoutRowID)

        try database.change(SQLiteDDL.renameTable("loans", to: "borrowed"))
        XCTAssertNoThrow(try table(database, "borrowed"))
        XCTAssertEqual(try database.change(SQLiteDDL.empty("equipment copy")), 7)
        try database.change(SQLiteDDL.drop(try table(database, "equipment copy")))
        XCTAssertNil(try database.tables().first { $0.name == "equipment copy" })

        try database.change(SQLiteDDL.createIndex("equipment", columns: ["name", "price"], unique: false, named: SQLiteDDL.indexName("equipment", ["name", "price"], unique: false)))
        XCTAssertTrue(try database.indexes(of: "equipment").contains { $0.name == "equipment_name_price" && $0.columns == ["name", "price"] })
        try database.change(SQLiteDDL.dropIndex("equipment_name_price"))
        XCTAssertFalse(try database.indexes(of: "equipment").contains { $0.name == "equipment_name_price" })
    }

    func testAFailingStatementUndoesTheOnesBeforeIt() throws {
        let database = try makeDatabase("CREATE TABLE t (x);")
        XCTAssertThrowsError(try database.change("INSERT INTO t VALUES (1); CREATE TABLE t (y);"))
        XCTAssertEqual(try scalar(database, "SELECT count(*) FROM t"), .integer(0))
    }

    func testARowIsCopiedWithANewKey() throws {
        let database = try makeDatabase(SQLiteSamples.equipment)
        let equipment = try table(database, "equipment")
        let columns = try database.columns(of: "equipment")
        let identity = SQLiteRowIdentity.of(equipment, columns: columns)
        _ = try database.execute("UPDATE equipment SET serial = NULL WHERE id = 2")
        try database.duplicateRow(table: equipment, columns: columns, identity: identity, key: [.integer(2)])
        XCTAssertEqual(try database.execute("SELECT id, name FROM equipment WHERE name = 'Soldering station' ORDER BY id").rows.map { $0[0] }, [.integer(2), .integer(8)])

        let checkouts = try table(database, "checkouts")
        let keyColumns = try database.columns(of: "checkouts")
        XCTAssertThrowsError(
            try database.duplicateRow(table: checkouts, columns: keyColumns, identity: SQLiteRowIdentity.of(checkouts, columns: keyColumns), key: [.integer(1), .text("2025-02-10 10:00")]),
            "a copy that repeats the primary key is refused"
        )
    }

    // MARK: Sample rows

    func testSampleRowsFitTheColumnsAndPointToRealRows() throws {
        let database = try makeDatabase(SQLiteSamples.equipment + """
        ;
        CREATE TABLE customers (
            id INTEGER PRIMARY KEY,
            name TEXT NOT NULL,
            email TEXT UNIQUE,
            joined TEXT,
            vip INTEGER NOT NULL DEFAULT 0,
            balance REAL
        );
        """)
        let customers = try table(database, "customers")
        let plan = try database.sampleRows(table: customers, count: 50, seed: 7)
        XCTAssertEqual(plan.columns, ["name", "email", "joined", "balance"], "the rowid alias and a column with a default are left out")
        XCTAssertEqual(try database.sampleRows(table: customers, count: 5, seed: 7).rows, Array(plan.rows.prefix(5)), "the preview is what gets added")
        let added = try database.insertRows(table: "customers", columns: plan.columns, rows: plan.rows, skippingConflicts: true)
        XCTAssertEqual(added.inserted, 50)
        XCTAssertEqual(try scalar(database, "SELECT count(DISTINCT email) FROM customers"), .integer(50), "a unique column gets unique values")
        XCTAssertEqual(try scalar(database, "SELECT count(*) FROM customers WHERE email LIKE '%@example.com' AND joined GLOB '20[0-9][0-9]-[0-9][0-9]-[0-9][0-9]*'"), .integer(50))
        XCTAssertEqual(try scalar(database, "SELECT typeof(balance) FROM customers LIMIT 1"), .text("real"))
        XCTAssertEqual(try scalar(database, "SELECT sum(vip) FROM customers"), .integer(0))

        let equipment = try table(database, "equipment")
        let more = try database.sampleRows(table: equipment, count: 30, seed: 11)
        _ = try database.insertRows(table: "equipment", columns: more.columns, rows: more.rows, skippingConflicts: true)
        XCTAssertEqual(try scalar(database, "SELECT count(*) FROM equipment WHERE location_id NOT IN (SELECT id FROM locations)"), .integer(0), "references point to rows that exist")
        XCTAssertEqual(try scalar(database, "SELECT count(*) FROM equipment WHERE price < 0"), .integer(0), "a CHECK is kept")

        let checkouts = try table(database, "checkouts")
        let loans = try database.sampleRows(table: checkouts, count: 10, seed: 3)
        XCTAssertEqual(loans.columns, ["equipment_id", "taken", "person", "returned"], "a WITHOUT ROWID key is filled in")
        _ = try database.execute("CREATE TABLE orphans (id INTEGER PRIMARY KEY, parent INTEGER NOT NULL REFERENCES nowhere(id))")
        _ = try database.execute("CREATE TABLE nowhere (id INTEGER PRIMARY KEY)")
        XCTAssertThrowsError(try database.sampleRows(table: try table(database, "orphans"), count: 3, seed: 1)) { error in
            XCTAssertTrue(error.localizedDescription.contains("nowhere"), error.localizedDescription)
        }
    }

    func testNamesSuggestWhatKindOfValue() {
        XCTAssertEqual(SampleData.kind(column: "email", table: "users"), .email)
        XCTAssertEqual(SampleData.kind(column: "name", table: "customers"), .personName)
        XCTAssertEqual(SampleData.kind(column: "name", table: "products"), .itemName)
        XCTAssertEqual(SampleData.kind(column: "name", table: "books"), .title)
        XCTAssertEqual(SampleData.kind(column: "country", table: "x"), .country, "not a count")
        XCTAssertEqual(SampleData.kind(column: "serial_number", table: "x"), .code)
        XCTAssertEqual(SampleData.kind(column: "is_paid", table: "x"), .flag)
        XCTAssertEqual(SampleData.kind(column: "created_at", table: "x"), .dateTime)
        XCTAssertEqual(SampleData.kind(column: "due_date", table: "x"), .date)
        XCTAssertEqual(SampleData.kind(column: "price", table: "x"), .money)
    }

    // MARK: Dumps and imports

    func testADumpRebuildsTheSameDatabase() throws {
        let source = try makeDatabase(SQLiteSamples.equipment + """
        ;
        CREATE TABLE odd (id INTEGER PRIMARY KEY AUTOINCREMENT, t TEXT, r REAL, b BLOB, g INTEGER GENERATED ALWAYS AS (id * 2));
        INSERT INTO odd (t, r, b) VALUES ('it''s
        two lines', 0.1, x'00FF10'), (NULL, -1e300, x''), ('nul' || char(0) || 'inside', 1.0/3, NULL);
        CREATE VIEW priced AS SELECT name, price FROM equipment WHERE price IS NOT NULL;
        CREATE TRIGGER stamp AFTER INSERT ON locations BEGIN UPDATE locations SET name = name WHERE id = new.id; END;
        """)
        let dump = root.appending(path: "dump.sql")
        let written = try source.dumpSQL(to: dump)
        XCTAssertEqual(written, 3 + 7 + 4 + 3)
        let script = try String(contentsOf: dump, encoding: .utf8)
        XCTAssertTrue(script.hasPrefix("PRAGMA foreign_keys = OFF;\nBEGIN TRANSACTION;"))
        XCTAssertTrue(script.contains("X'00FF10'"), "a blob is written as hex")
        XCTAssertTrue(script.contains("CAST(X'"), "text holding a NUL is written as hex")

        let copy = try makeDatabase(name: "copy.sqlite")
        let result = try copy.importSQL(script)
        XCTAssertGreaterThan(result.statements, 17)
        XCTAssertTrue(copy.foreignKeysEnforced)
        XCTAssertEqual(try scalar(copy, "PRAGMA foreign_keys"), .integer(1), "the dump's PRAGMA does not stay on this connection")
        for name in ["locations", "equipment", "checkouts", "odd"] {
            let query = "SELECT * FROM \(SQLiteDatabase.quote(name)) ORDER BY 1, 2"
            XCTAssertEqual(try copy.execute(query).rows, try source.execute(query).rows, name)
        }
        XCTAssertEqual(try scalar(copy, "SELECT hex(b) FROM odd WHERE id = 1"), .text("00FF10"))
        XCTAssertEqual(try scalar(copy, "SELECT length(t) FROM odd WHERE id = 3"), try scalar(source, "SELECT length(t) FROM odd WHERE id = 3"))
        XCTAssertEqual(try scalar(copy, "SELECT r FROM odd WHERE id = 3"), try scalar(source, "SELECT r FROM odd WHERE id = 3"), "a real reads back exactly")
        XCTAssertEqual(try scalar(copy, "SELECT seq FROM sqlite_sequence WHERE name = 'odd'"), .integer(3))
        XCTAssertEqual(Set(try copy.tables().map(\.name)), Set(try source.tables().map(\.name)))
        XCTAssertEqual(try copy.indexes(of: "equipment").map(\.name), try source.indexes(of: "equipment").map(\.name))
        XCTAssertEqual(try scalar(copy, "SELECT count(*) FROM sqlite_schema WHERE type = 'trigger'"), .integer(1))
        XCTAssertEqual(try copy.integrityCheck(), ["ok"])

        let one = root.appending(path: "one.sql")
        XCTAssertEqual(try source.dumpSQL(tables: ["locations"], to: one), 3)
        let only = try String(contentsOf: one, encoding: .utf8)
        XCTAssertFalse(only.contains("equipment"), "one table's dump holds only that table")
        XCTAssertTrue(only.contains("CREATE TRIGGER stamp"), "with its triggers")
    }

    func testDumpPreservesRowIDsAndOrdinaryTablesNearFTSShadowNames() throws {
        let source = try makeDatabase("""
            CREATE TABLE sqliteX (value BLOB);
            INSERT INTO sqliteX (rowid, value) VALUES (8, X'00FF'), (22, X'CA');
            CREATE VIRTUAL TABLE docs USING fts5(body);
            INSERT INTO docs (rowid, body) VALUES (22, 'find this document');
            CREATE TABLE docs_archive (value TEXT);
            INSERT INTO docs_archive VALUES ('ordinary table');
            """)
        _ = try source.execute("PRAGMA journal_mode = WAL")
        _ = try source.execute("UPDATE sqliteX SET value = X'CA' WHERE rowid = 22")
        XCTAssertEqual(Set(try source.tables().map(\.name)), Set(["sqliteX", "docs", "docs_archive"]))
        let sql = root.appending(path: "export.sql")
        XCTAssertEqual(try source.dumpSQL(to: sql), 4)
        let copy = try makeDatabase(name: "copy.sqlite")
        _ = try copy.importSQL(String(contentsOf: sql, encoding: .utf8))
        XCTAssertEqual(try copy.execute("SELECT rowid, hex(value) FROM sqliteX ORDER BY rowid").rows,
                       [[.integer(8), .text("00FF")], [.integer(22), .text("CA")]])
        XCTAssertEqual(try scalar(copy, "SELECT rowid FROM docs WHERE docs MATCH 'document'"), .integer(22))
        XCTAssertEqual(try scalar(copy, "SELECT value FROM docs_archive"), .text("ordinary table"))
        _ = try source.execute("CREATE VIRTUAL TABLE contentless USING fts5(body, content='')")
        let previous = try Data(contentsOf: sql)
        XCTAssertThrowsError(try source.dumpSQL(to: sql))
        XCTAssertEqual(try Data(contentsOf: sql), previous)
    }

    func testInsertRowsAbortsInsteadOfReplacingAnExistingRow() throws {
        let db = try makeDatabase("""
            CREATE TABLE data (key TEXT UNIQUE ON CONFLICT REPLACE, value TEXT);
            INSERT INTO data VALUES ('key', 'original');
            """)
        let rows: [[SQLiteValue]] = [[.text("fresh"), .text("added")], [.text("key"), .text("replacement")]]
        XCTAssertThrowsError(try db.insertRows(table: "data", columns: ["key", "value"], rows: rows, skippingConflicts: false))
        XCTAssertEqual(try db.execute("SELECT * FROM data").rows, [[.text("key"), .text("original")]])
        let skipped = try db.insertRows(table: "data", columns: ["key", "value"], rows: rows, skippingConflicts: true)
        XCTAssertEqual(skipped.inserted, 1)
        XCTAssertEqual(skipped.skipped, 1)
        XCTAssertEqual(try scalar(db, "SELECT value FROM data WHERE key = 'key'"), .text("original"))
    }

    func testAFailedImportKeepsNothing() throws {
        let database = try makeDatabase("CREATE TABLE t (x UNIQUE);")
        XCTAssertThrowsError(try database.importSQL("INSERT INTO t VALUES (1);\nINSERT INTO t VALUES (2);\nINSERT INTO t VALUES (1);")) { error in
            XCTAssertTrue(error.localizedDescription.hasPrefix("Statement 3:"), error.localizedDescription)
            XCTAssertTrue(error.localizedDescription.contains("Nothing was imported"), error.localizedDescription)
        }
        XCTAssertEqual(try scalar(database, "SELECT count(*) FROM t"), .integer(0))
        XCTAssertThrowsError(try database.importSQL("PRAGMA foreign_keys = OFF;\nBEGIN TRANSACTION;\nINSERT INTO t VALUES (5);\nINSERT INTO nope VALUES (1);\nCOMMIT;"))
        XCTAssertEqual(try scalar(database, "SELECT count(*) FROM t"), .integer(0), "a dump's own transaction is rolled back")
        XCTAssertFalse(database.inTransaction)
        XCTAssertEqual(try scalar(database, "PRAGMA foreign_keys"), .integer(1))

        let trigger = "CREATE TABLE log (x);\nCREATE TRIGGER copy AFTER INSERT ON t\nBEGIN\n    INSERT INTO log VALUES (new.x);\nEND;\nINSERT INTO t VALUES (7);\nINSERT INTO missing VALUES (1);"
        XCTAssertThrowsError(try database.importSQL(trigger))
        XCTAssertNil(try database.tables().first { $0.name == "log" }, "a trigger's BEGIN is not a transaction of the script's own")
    }

    func testJSONArraysBecomeRows() throws {
        let parsed = try JSONRows.parse(#"[{"id": 1, "name": "Ana", "score": 9.5, "ok": true, "tags": ["a", "b"], "note": null}, {"name": "Ben", "id": 2, "extra": "x"}]"#)
        XCTAssertEqual(parsed.columns, ["id", "name", "score", "ok", "tags", "note", "extra"], "keys in the order they first appear")
        XCTAssertEqual(parsed.rows[0], ["1", "Ana", "9.5", "1", #"["a","b"]"#, nil, nil])
        XCTAssertEqual(parsed.rows[1], ["2", "Ben", nil, nil, nil, nil, "x"])
        XCTAssertEqual(try JSONRows.parse(#"{"items": [{"a": 1}]}"#).rows, [["1"]], "an object that wraps one array")
        XCTAssertThrowsError(try JSONRows.parse("[1, 2"))
        XCTAssertEqual(DataImportSheet.guessFormat("[{\"a\": 1}]", fileExtension: nil), .json)
        XCTAssertEqual(DataImportSheet.guessFormat("-- dump\nCREATE TABLE t (x);", fileExtension: nil), .sql)
        XCTAssertEqual(DataImportSheet.guessFormat("a\tb\n1\t2", fileExtension: nil), .csv)

        let database = try makeDatabase()
        let columns = parsed.columns
        let plan = SQLiteDatabase.CSVImport(table: "people", create: columns.map { ($0, "TEXT") }, targets: columns.map { Optional($0) }, rows: parsed.rows,
                                            emptyIsNull: false, conflict: "ABORT", firstLine: 1)
        _ = try database.importCSV(plan)
        XCTAssertEqual(try scalar(database, "SELECT count(*) FROM people WHERE note IS NULL"), .integer(2), "JSON null is NULL even when empty text is kept")
    }

    func testTemplatesAreWrittenForTheTableInView() throws {
        let database = try makeDatabase(SQLiteSamples.equipment)
        let columns = try database.columns(of: "equipment")
        let templates = SQLiteDDL.templates(table: "equipment", columns: columns, foreignKeys: try database.foreignKeys(of: "equipment"), withoutRowID: false)
        let insert = try XCTUnwrap(templates.first { $0.title == "Insert a row" }).sql
        XCTAssertFalse(insert.contains("(id,"), "the rowid alias is left to SQLite: \(insert)")
        let join = try XCTUnwrap(templates.first { $0.title == "Join a table" }).sql
        XCTAssertTrue(join.contains("JOIN locations ON locations.id = equipment.location_id"), join)
        for template in templates where !template.sql.contains("other") && !template.sql.hasPrefix("BEGIN") {
            let outcome = database.runScript("SAVEPOINT t; \(template.sql) ROLLBACK TO t; RELEASE t;")
            XCTAssertNil(outcome.failure, "\(template.title): \(template.sql)")
        }
    }
}
