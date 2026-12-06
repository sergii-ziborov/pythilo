import XCTest
@testable import Pythilo

/// Changing a column that exists: its type, NOT NULL and default, by
/// rebuilding the table with everything that goes with it.
@MainActor
final class SQLiteColumnChangeTests: XCTestCase {
    private var root: URL!

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory.appending(path: "sqlite-column-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        SQLiteDatabase.closeConnections(under: root)
        try? FileManager.default.removeItem(at: root)
    }

    private func makeDatabase(_ script: String) throws -> SQLiteDatabase {
        let url = root.appending(path: "test.sqlite")
        try SQLiteDatabase.create(at: url, script: script)
        return try SQLiteDatabase(url: url)
    }

    private func table(_ database: SQLiteDatabase, _ name: String) throws -> SQLiteTable {
        try XCTUnwrap(try database.tables().first { $0.name == name })
    }

    private func scalar(_ database: SQLiteDatabase, _ sql: String) throws -> SQLiteValue {
        try XCTUnwrap(try database.execute(sql).rows.first?.first)
    }

    private func draft(_ database: SQLiteDatabase, _ table: String, _ column: String) throws -> SQLiteColumnDraft {
        SQLiteColumnDraft(existing: try XCTUnwrap(try database.columns(of: table).first { $0.name == column }))
    }

    func testConflictingAffinityRollsBackBothConflictPolicies() throws {
        let db = try makeDatabase("""
            CREATE TABLE ignored (id TEXT UNIQUE ON CONFLICT IGNORE);
            INSERT INTO ignored VALUES ('1'), ('01');
            CREATE TABLE replaced (id TEXT UNIQUE ON CONFLICT REPLACE);
            INSERT INTO replaced VALUES ('1'), ('01');
            """)
        for name in ["ignored", "replaced"] {
            let selected = try table(db, name)
            let before = try db.execute("SELECT rowid, id FROM \(name) ORDER BY rowid").rows
            let old = try draft(db, name, "id")
            var new = old
            new.type = "INTEGER"
            for keep in [false, true] {
                XCTAssertThrowsError(try db.changeColumn(table: selected, column: "id", from: old, to: new, keep: keep))
                XCTAssertEqual(try db.execute("SELECT rowid, id FROM \(name) ORDER BY rowid").rows, before)
                XCTAssertEqual(try scalar(db, "PRAGMA foreign_keys"), .integer(1))
            }
        }
    }

    func testManyTriggersAndRowIDVariantsSurviveRebuild() throws {
        let db = try makeDatabase("""
            CREATE TABLE inline_key (id INTEGER PRIMARY KEY DESC, amount TEXT);
            INSERT INTO inline_key (rowid, id, amount) VALUES (8, 1, '3'), (22, 2, '4');
            CREATE TABLE table_key (id INTEGER, amount TEXT, PRIMARY KEY (id DESC));
            INSERT INTO table_key VALUES (8, '3'), (22, '4');
            """)
        for number in 0...1000 {
            _ = try db.execute("CREATE TRIGGER t\(number) AFTER UPDATE ON inline_key BEGIN SELECT 1; END")
        }
        for name in ["inline_key", "table_key"] {
            let old = try draft(db, name, "amount")
            var new = old
            new.type = "INTEGER"
            try db.changeColumn(table: table(db, name), column: "amount", from: old, to: new, keep: true)
            XCTAssertEqual(try db.execute("SELECT rowid FROM \(name) ORDER BY rowid").rows, [[.integer(8)], [.integer(22)]])
        }
        XCTAssertEqual(try scalar(db, "SELECT count(*) FROM sqlite_schema WHERE type = 'trigger'"), .integer(1001))
    }

    func testRebuildAndRenameTargetMainWithATemporaryNamesake() throws {
        let db = try makeDatabase("CREATE TABLE notes(label TEXT); INSERT INTO notes(rowid, label) VALUES(8, '7');")
        _ = try db.execute("CREATE TEMP TABLE notes (label TEXT); INSERT INTO temp.notes VALUES ('unchanged');")
        let old = try draft(db, "notes", "label")
        var new = old
        new.name = "value"
        new.type = "INTEGER"
        try db.changeColumn(table: table(db, "notes"), column: "label", from: old, to: new, keep: true)
        XCTAssertEqual(try db.execute("SELECT rowid, value FROM main.notes").rows, [[.integer(8), .integer(7)]])
        XCTAssertEqual(try db.execute("SELECT label FROM temp.notes").rows, [[.text("unchanged")]])
    }

    // MARK: Reading CREATE TABLE

    func testColumnsAreFoundWithTheirRulesAsWritten() throws {
        let sql = """
        CREATE TABLE "odd table" (
            "full name" VARCHAR(20) NOT NULL DEFAULT 'a,b', -- a comma in a string
            price NUMERIC(10, 2) CHECK (price > 0 AND price IS NOT NULL),
            ref INT CONSTRAINT fk REFERENCES p(id) ON DELETE SET NULL NOT DEFERRABLE,
            g AS (price * 2) STORED,
            [odd] DEFAULT -1 NOT NULL,
            CONSTRAINT u UNIQUE (ref),
            PRIMARY KEY ("full name")
        )
        """
        let columns = try XCTUnwrap(SQLiteCreateTable.columns(in: sql))
        XCTAssertEqual(columns.map(\.name), ["full name", "price", "ref", "g", "odd"], "table rules are not columns")
        XCTAssertEqual(columns.map(\.type), ["VARCHAR(20)", "NUMERIC(10, 2)", "INT", "", ""])
        XCTAssertEqual(columns[0].constraints.map(\.kind), ["NOT", "DEFAULT"])
        XCTAssertEqual(columns[0].constraints[1].value, "'a,b'")
        XCTAssertEqual(columns[1].constraints.map(\.kind), ["CHECK"], "NOT NULL inside CHECK belongs to it")
        XCTAssertEqual(columns[2].constraints.map(\.kind), ["REFERENCES"], "SET NULL and NOT DEFERRABLE belong to the reference")
        XCTAssertEqual(columns[2].constraints[0].text, "CONSTRAINT fk REFERENCES p(id) ON DELETE SET NULL NOT DEFERRABLE")
        XCTAssertEqual(columns[3].constraints.map(\.kind), ["AS"])
        XCTAssertEqual(columns[4].constraints.map(\.kind), ["DEFAULT", "NOT"])
        XCTAssertEqual(columns[4].constraints[0].value, "-1")

        XCTAssertEqual(SQLiteCreateTable.rewritten(columns[4], type: "INTEGER", notNull: false, defaultClause: .none), "[odd] INTEGER DEFAULT -1")
        XCTAssertEqual(SQLiteCreateTable.rewritten(columns[0], type: columns[0].type, notNull: nil, defaultClause: .some(nil)), "\"full name\" VARCHAR(20) NOT NULL")
        XCTAssertEqual(
            SQLiteCreateTable.rewritten(columns[1], type: columns[1].type, notNull: true, defaultClause: .some("DEFAULT 0")),
            "price NUMERIC(10, 2) NOT NULL CHECK (price > 0 AND price IS NOT NULL) DEFAULT 0",
            "new rules go where they are usually written"
        )
        let changed = SQLiteCreateTable.replacing(columns[4], with: "[odd] TEXT", in: sql)
        XCTAssertTrue(changed.contains("    [odd] TEXT,\n    CONSTRAINT u"), changed)
        XCTAssertTrue(changed.contains("-- a comma in a string"), "the rest of the statement stays as written")
        XCTAssertNil(SQLiteCreateTable.columns(in: "CREATE TABLE copy AS SELECT * FROM t"))
    }

    func testDefaultsAreReadBackAsTheEditorShowsThem() {
        XCTAssertEqual(SQLiteColumnDraft.defaultKind(of: nil).0, .none)
        XCTAssertEqual(SQLiteColumnDraft.defaultKind(of: "NULL").0, .null)
        XCTAssertEqual(SQLiteColumnDraft.defaultKind(of: "CURRENT_TIMESTAMP").0, .now)
        XCTAssertEqual(SQLiteColumnDraft.defaultKind(of: "current_date").0, .today)
        XCTAssertTrue(SQLiteColumnDraft.defaultKind(of: "'it''s'") == (.value, "it's"))
        XCTAssertTrue(SQLiteColumnDraft.defaultKind(of: "-1.5") == (.value, "-1.5"))
        XCTAssertTrue(SQLiteColumnDraft.defaultKind(of: "(strftime('%s', 'now'))") == (.expression, "(strftime('%s', 'now'))"))
        XCTAssertEqual(SQLiteDDL.parenthesized("strftime('%s', 'now')"), "(strftime('%s', 'now'))")
        XCTAssertEqual(SQLiteDDL.parenthesized("(1 + 2)"), "(1 + 2)")
        XCTAssertEqual(SQLiteDDL.parenthesized("(1) + (2)"), "((1) + (2))")
    }

    // MARK: Changing columns

    func testANewTypeConvertsValuesAndKeepsEverythingAroundTheTable() throws {
        let database = try makeDatabase("""
        CREATE TABLE authors (id INTEGER PRIMARY KEY, name TEXT);
        CREATE TABLE books (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            title TEXT NOT NULL, -- the name on the cover
            price TEXT CHECK (price <> ''),
            author_id INTEGER REFERENCES authors(id) ON DELETE CASCADE
        );
        CREATE TABLE reviews (id INTEGER PRIMARY KEY, book_id INTEGER REFERENCES books(id) ON DELETE CASCADE, stars INTEGER);
        CREATE INDEX books_price ON books (price);
        CREATE TRIGGER books_touch AFTER UPDATE ON books BEGIN UPDATE reviews SET stars = stars WHERE book_id = NEW.id; END;
        CREATE VIEW cheap AS SELECT title FROM books WHERE price < 10;
        INSERT INTO authors VALUES (1, 'Ana');
        INSERT INTO books (id, title, price, author_id) VALUES (1, 'A', '9.5', 1), (2, 'B', '12', 1), (3, 'C', 'free', 1), (7, 'D', NULL, 1);
        DELETE FROM books WHERE id = 7;
        INSERT INTO reviews VALUES (1, 1, 5), (2, 2, 4);
        """)
        let books = try table(database, "books")
        let legacy = try scalar(database, "PRAGMA legacy_alter_table")
        let old = try draft(database, "books", "price")
        var new = old
        new.type = "REAL"

        let tried = try database.changeColumn(table: books, column: "price", from: old, to: new, keep: false)
        XCTAssertEqual(tried.rows, 3)
        XCTAssertEqual(tried.converted, 2, "'9.5' and '12' become numbers")
        XCTAssertEqual(tried.notNumbers, 1, "'free' stays text")
        XCTAssertEqual(tried.examples.first, "'9.5' → 9.5")
        XCTAssertTrue(tried.summary.hasPrefix("2 values are converted, such as '9.5' → 9.5. 1 is not a number"), tried.summary)
        XCTAssertTrue(tried.script.contains("ALTER TABLE main.books RENAME TO \"books_old\";"), tried.script)
        XCTAssertTrue(tried.script.contains("PRAGMA foreign_keys = OFF;"), tried.script)
        XCTAssertEqual(try database.columns(of: "books").first { $0.name == "price" }?.type, "TEXT", "a try is rolled back")

        let kept = try database.changeColumn(table: books, column: "price", from: old, to: new, keep: true, preview: tried)
        XCTAssertEqual(kept.script, tried.script)
        XCTAssertEqual(kept.summary, tried.summary, "the preview describes what was saved")
        XCTAssertEqual(try database.columns(of: "books").first { $0.name == "price" }?.type, "REAL")
        XCTAssertEqual(try scalar(database, "SELECT typeof(price) FROM books WHERE id = 2"), .text("real"))
        XCTAssertEqual(try scalar(database, "SELECT count(*) FROM reviews"), .integer(2), "rows that point to the table are not cascaded away")
        XCTAssertEqual(try scalar(database, "SELECT count(*) FROM cheap"), .integer(1), "a view that reads the table still works")
        XCTAssertEqual(try database.indexes(of: "books").map(\.name), ["books_price"])
        XCTAssertEqual(try scalar(database, "SELECT count(*) FROM sqlite_schema WHERE type = 'trigger' AND tbl_name = 'books'"), .integer(1))
        XCTAssertEqual(try database.foreignKeys(of: "reviews").first?.table, "books")
        XCTAssertEqual(try database.foreignKeys(of: "books").first?.onDelete, "CASCADE")
        XCTAssertFalse(try database.tables().contains { $0.name == "books_old" })
        let created = try table(database, "books").sql
        XCTAssertTrue(created.hasPrefix("CREATE TABLE books ("), created)
        XCTAssertTrue(created.contains("-- the name on the cover"), created)
        XCTAssertTrue(created.contains("price REAL CHECK (price <> '')"), created)
        XCTAssertEqual(try scalar(database, "PRAGMA foreign_keys"), .integer(1), "foreign keys are back on")
        XCTAssertEqual(try scalar(database, "PRAGMA legacy_alter_table"), legacy, "the setting is as it was")
        _ = try database.execute("INSERT INTO books (title, price, author_id) VALUES ('E', 3, 1)")
        XCTAssertEqual(try scalar(database, "SELECT max(id) FROM books"), .integer(8), "AUTOINCREMENT still never reuses 7")
        XCTAssertEqual(try scalar(database, "PRAGMA integrity_check"), .text("ok"))
    }

    func testARequiredColumnTakesTheDefaultInItsEmptyRows() throws {
        let database = try makeDatabase("CREATE TABLE tasks (id INTEGER PRIMARY KEY, title TEXT, done INTEGER); INSERT INTO tasks (title, done) VALUES ('a', 1), ('b', NULL), ('c', NULL);")
        let tasks = try table(database, "tasks")
        let old = try draft(database, "tasks", "done")
        var new = old
        new.notNull = true
        XCTAssertThrowsError(try database.changeColumn(table: tasks, column: "done", from: old, to: new, keep: false)) { error in
            XCTAssertTrue(error.localizedDescription.hasPrefix("2 rows have no value in done"), error.localizedDescription)
        }
        new.defaultKind = .value
        new.defaultText = "0"
        let change = try database.changeColumn(table: tasks, column: "done", from: old, to: new, keep: true)
        XCTAssertEqual(change.filled, 2)
        XCTAssertEqual(change.summary, "2 empty values get the default.")
        XCTAssertEqual(try scalar(database, "SELECT count(*) FROM tasks WHERE done IS NULL"), .integer(0))
        let requiredSQL = try table(database, "tasks").sql
        XCTAssertTrue(requiredSQL.contains("done INTEGER NOT NULL DEFAULT 0"), requiredSQL)

        let required = try draft(database, "tasks", "done")
        XCTAssertTrue(required.notNull)
        XCTAssertTrue(required.defaultKind == .value && required.defaultText == "0")
        var optional = required
        optional.notNull = false
        optional.defaultKind = .none
        try database.changeColumn(table: table(database, "tasks"), column: "done", from: required, to: optional, keep: true)
        let optionalSQL = try table(database, "tasks").sql
        XCTAssertTrue(optionalSQL.contains("done INTEGER)"), optionalSQL)
        _ = try database.execute("INSERT INTO tasks (title) VALUES ('d')")
        XCTAssertEqual(try scalar(database, "SELECT done FROM tasks WHERE title = 'd'"), .null)
    }

    func testARenameAndANewTypeTogetherKeepEachRowsRowid() throws {
        let database = try makeDatabase("CREATE TABLE notes (body TEXT, n TEXT); INSERT INTO notes VALUES ('x', '1'), ('y', '2'), ('z', '3'); DELETE FROM notes WHERE rowid = 1; CREATE INDEX notes_n ON notes (n);")
        let notes = try table(database, "notes")
        let old = try draft(database, "notes", "n")
        var new = old
        new.name = "num"
        new.type = "INTEGER"
        let change = try database.changeColumn(table: notes, column: "n", from: old, to: new, keep: true)
        XCTAssertTrue(change.script.contains("ALTER TABLE main.\"notes\" RENAME COLUMN \"n\" TO \"num\";"), change.script)
        XCTAssertEqual(try database.columns(of: "notes").map(\.name), ["body", "num"])
        XCTAssertEqual(try database.execute("SELECT rowid, num, typeof(num) FROM notes ORDER BY rowid").rows, [
            [.integer(2), .integer(2), .text("integer")],
            [.integer(3), .integer(3), .text("integer")],
        ])
        XCTAssertEqual(try database.indexes(of: "notes").first?.columns, ["num"], "the index follows the new name")
    }

    func testAStrictTableRefusesValuesThatDoNotFitAndKeepsEverything() throws {
        let database = try makeDatabase("CREATE TABLE codes (code TEXT PRIMARY KEY, qty TEXT) STRICT, WITHOUT ROWID; INSERT INTO codes VALUES ('a', '5'), ('b', 'x');")
        let codes = try table(database, "codes")
        XCTAssertTrue(codes.strict && codes.withoutRowID)
        let old = try draft(database, "codes", "qty")
        var new = old
        new.type = "INTEGER"
        XCTAssertThrowsError(try database.changeColumn(table: codes, column: "qty", from: old, to: new, keep: true))
        XCTAssertEqual(try database.columns(of: "codes").first { $0.name == "qty" }?.type, "TEXT")
        XCTAssertEqual(try scalar(database, "SELECT count(*) FROM codes"), .integer(2))
        XCTAssertEqual(try scalar(database, "PRAGMA foreign_keys"), .integer(1))

        _ = try database.execute("UPDATE codes SET qty = '7' WHERE code = 'b'")
        try database.changeColumn(table: codes, column: "qty", from: old, to: new, keep: true)
        XCTAssertEqual(try scalar(database, "SELECT sum(qty) FROM codes"), .integer(12))
        XCTAssertEqual(try scalar(database, "SELECT typeof(qty) FROM codes WHERE code = 'a'"), .text("integer"))
        let strictSQL = try table(database, "codes").sql
        XCTAssertTrue(strictSQL.hasSuffix("STRICT, WITHOUT ROWID"), strictSQL)
    }

    func testAnOpenTransactionAllowsARenameButNotARebuild() throws {
        let database = try makeDatabase("CREATE TABLE t (a TEXT); INSERT INTO t VALUES ('1');")
        let t = try table(database, "t")
        let old = try draft(database, "t", "a")
        _ = try database.execute("BEGIN")
        var typed = old
        typed.type = "INTEGER"
        XCTAssertThrowsError(try database.changeColumn(table: t, column: "a", from: old, to: typed, keep: true)) { error in
            XCTAssertTrue(error.localizedDescription.contains("transaction is open"), error.localizedDescription)
        }
        var renamed = old
        renamed.name = "b"
        let change = try database.changeColumn(table: t, column: "a", from: old, to: renamed, keep: true)
        XCTAssertFalse(change.rebuilt)
        XCTAssertEqual(change.script, "ALTER TABLE main.\"t\" RENAME COLUMN \"a\" TO \"b\";")
        _ = try database.execute("ROLLBACK")
        XCTAssertEqual(try database.columns(of: "t").map(\.name), ["a"], "the rename was part of the open transaction")
    }
}
