import SQLite3
import XCTest
@testable import Pythilo

/// The database viewer's engine and the project's file workflow: row identity,
/// paging, typed edits, snapshots, CSV and Python on the same file.
@MainActor
final class SQLiteWorkflowTests: XCTestCase {
    private var root: URL!

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory.appending(path: "sqlite-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        SQLiteDatabase.closeConnections(under: root)
        try? FileManager.default.removeItem(at: root)
    }

    private func makeDatabase(_ script: String, name: String = "test.sqlite") throws -> SQLiteDatabase {
        let url = root.appending(path: name)
        try SQLiteDatabase.create(at: url, script: script)
        return try SQLiteDatabase(url: url)
    }

    private func table(_ database: SQLiteDatabase, _ name: String) throws -> (SQLiteTable, [SQLiteColumn], SQLiteRowIdentity) {
        let table = try XCTUnwrap(try database.tables().first { $0.name == name })
        let columns = try database.columns(of: name)
        return (table, columns, SQLiteRowIdentity.of(table, columns: columns))
    }

    private func integer(_ value: SQLiteValue) -> Int64 {
        if case let .integer(number) = value { return number }
        return -1
    }

    private func rows(_ database: SQLiteDatabase, _ sql: String) throws -> [[SQLiteValue]] {
        try database.execute(sql).rows
    }

    // MARK: Creating and opening

    func testCreatedDatabaseHasAHeaderAndOpeningNeverCreatesOne() throws {
        let url = root.appending(path: "empty.sqlite")
        try SQLiteDatabase.create(at: url)
        XCTAssertTrue(SQLiteDatabase.isSQLiteFile(url))
        XCTAssertEqual(try SQLiteDatabase(url: url).tables(), [])
        XCTAssertThrowsError(try SQLiteDatabase.create(at: url), "an existing file is never replaced")
        let missing = root.appending(path: "mistyped.sqlite")
        XCTAssertThrowsError(try SQLiteDatabase(url: missing))
        XCTAssertFalse(FileManager.default.fileExists(atPath: missing.path), "opening a mistyped path leaves no empty database behind")
    }

    func testForeignKeysAreOnForEveryConnection() throws {
        let database = try makeDatabase(SQLiteSamples.equipment)
        XCTAssertTrue(database.foreignKeysEnforced)
        XCTAssertThrowsError(try database.execute("INSERT INTO checkouts (equipment_id, taken, person) VALUES (99, 'x', 'y')")) { error in
            XCTAssertTrue(error.localizedDescription.contains("FOREIGN KEY"), error.localizedDescription)
        }
        let reader = try SQLiteDatabase(url: database.url, readOnly: true)
        XCTAssertTrue(reader.foreignKeysEnforced)
        XCTAssertThrowsError(try reader.execute("DELETE FROM locations"), "a read-only connection refuses writes")
    }

    // MARK: Row identity

    func testWithoutRowIDTableIsEditedByItsWholeKey() throws {
        let database = try makeDatabase(SQLiteSamples.equipment)
        let (checkouts, columns, identity) = try table(database, "checkouts")
        XCTAssertTrue(checkouts.withoutRowID)
        XCTAssertEqual(identity, .primaryKey(["equipment_id", "taken"]))
        let page = try database.page(SQLitePageRequest(table: checkouts, identity: identity, columns: columns))
        XCTAssertEqual(page.result.rows.count, 4)
        let index = try XCTUnwrap(page.result.rows.firstIndex { $0[2] == .text("Ben") })
        let key = try XCTUnwrap(page.keys[index])
        XCTAssertEqual(key, [.integer(1), .text("2025-02-10 10:00")])
        try database.update(table: "checkouts", identity: identity, key: key, values: [("returned", .text("2025-02-11 09:00"))])
        XCTAssertEqual(try rows(database, "SELECT person, returned FROM checkouts WHERE equipment_id = 1 ORDER BY taken"),
                       [[.text("Ana"), .text("2025-02-03 17:40")], [.text("Ben"), .text("2025-02-11 09:00")]],
                       "only the row with both key values changed")
        XCTAssertEqual(try rows(database, "SELECT count(*) FROM checkouts"), [[.integer(4)]], "an edit never inserts")
        try database.delete(table: "checkouts", identity: identity, key: key)
        XCTAssertEqual(try rows(database, "SELECT count(*) FROM checkouts WHERE equipment_id = 1"), [[.integer(1)]])
        XCTAssertThrowsError(try database.delete(table: "checkouts", identity: identity, key: key)) { error in
            XCTAssertTrue(error.localizedDescription.contains("no longer there"), error.localizedDescription)
        }
    }

    func testAColumnNamedRowidDoesNotHideTheRealRowid() throws {
        let database = try makeDatabase("CREATE TABLE odd (rowid TEXT, value TEXT); INSERT INTO odd VALUES ('a', 'one'), ('a', 'two')")
        let (odd, columns, identity) = try table(database, "odd")
        XCTAssertEqual(identity, .rowid(alias: "oid"))
        let page = try database.page(SQLitePageRequest(table: odd, identity: identity, columns: columns))
        XCTAssertEqual(page.result.columns, ["rowid", "value"])
        try database.update(table: "odd", identity: identity, key: try XCTUnwrap(page.keys[1]), values: [("value", .text("TWO"))])
        XCTAssertEqual(try rows(database, "SELECT value FROM odd ORDER BY oid"), [[.text("one")], [.text("TWO")]])
    }

    func testViewsAndKeylessTablesAreReadOnly() throws {
        let database = try makeDatabase("""
        CREATE TABLE t (a INTEGER, b TEXT);
        CREATE VIEW v AS SELECT a FROM t;
        CREATE TABLE k (rowid INTEGER, oid INTEGER, _rowid_ INTEGER, name TEXT);
        """)
        XCTAssertFalse(try table(database, "v").2.isEditable)
        XCTAssertFalse(try table(database, "k").2.isEditable, "every rowid name is a column and there is no primary key")
        XCTAssertThrowsError(try database.update(table: "k", identity: try table(database, "k").2, key: [], values: [("name", .text("x"))]))
    }

    // MARK: Paging

    func testEveryRowOfALargeTableIsReachableInAStableOrderWithAFilter() throws {
        let database = try makeDatabase("""
        CREATE TABLE items (id INTEGER PRIMARY KEY, label TEXT, score INTEGER);
        WITH RECURSIVE n(i) AS (SELECT 1 UNION ALL SELECT i + 1 FROM n WHERE i < 2500)
        INSERT INTO items SELECT i, 'item ' || i, i % 7 FROM n;
        """)
        let (items, columns, identity) = try table(database, "items")
        var request = SQLitePageRequest(table: items, identity: identity, columns: columns)
        XCTAssertEqual(try database.count(request), 2500)
        var seen: [Int64] = []
        while true {
            let page = try database.page(request)
            seen += page.result.rows.map { integer($0[0]) }
            if page.result.rows.count < request.limit { break }
            request.offset += request.limit
        }
        XCTAssertEqual(seen, Array(1...2500), "past the first 1000 rows, nothing is skipped or repeated")

        request = SQLitePageRequest(table: items, identity: identity, columns: columns, filter: "item 12", sortColumn: "score", ascending: false)
        XCTAssertEqual(try database.count(request), 111, "item 12, 120–129 and 1200–1299")
        let first = try database.page(request).result.rows
        XCTAssertEqual(first.count, 100)
        let scores = first.map { integer($0[2]) }
        XCTAssertEqual(scores, scores.sorted(by: >), "sorted by the chosen column")
        request.offset = 100
        let rest = try database.page(request).result.rows
        XCTAssertEqual(rest.count, 11)
        XCTAssertTrue(Set(first.map { $0[0] }).isDisjoint(with: rest.map { $0[0] }), "ties keep their order between pages")

        let literal = SQLitePageRequest(table: items, identity: identity, columns: columns, filter: "100%")
        XCTAssertEqual(try database.count(literal), 0, "% in the filter is a character, not a wildcard")
    }

    func testAPreviewLimitStopsReadingButNeverStopsAWrite() throws {
        let database = try makeDatabase("""
        CREATE TABLE n (i INTEGER);
        WITH RECURSIVE s(i) AS (SELECT 1 UNION ALL SELECT i + 1 FROM s WHERE i < 3000) INSERT INTO n SELECT i FROM s;
        """)
        let read = database.runScript("SELECT i FROM n", limit: 500)
        XCTAssertEqual(read.result.rows.count, 500)
        XCTAssertTrue(read.result.truncated)
        XCTAssertNil(read.result.returned, "reading stopped; the total is not claimed")
        let write = database.runScript("UPDATE n SET i = i * 2 RETURNING i", limit: 500)
        XCTAssertNil(write.failure)
        XCTAssertEqual(write.result.rows.count, 500)
        XCTAssertEqual(write.result.returned, 3000)
        XCTAssertEqual(write.result.changes, 3000, "every row was updated, not only the 500 shown")
        XCTAssertEqual(try rows(database, "SELECT max(i) FROM n"), [[.integer(6000)]])
    }

    func testScriptsReportTheFailingStatementAndAnOpenTransaction() throws {
        let database = try makeDatabase("CREATE TABLE t (a INTEGER NOT NULL)")
        let outcome = database.runScript("INSERT INTO t VALUES (1); INSERT INTO t VALUES (NULL); INSERT INTO t VALUES (3)")
        XCTAssertEqual(outcome.failedStatement, 2)
        XCTAssertTrue(outcome.failure?.contains("NOT NULL") == true, outcome.failure ?? "")
        XCTAssertEqual(try rows(database, "SELECT a FROM t"), [[.integer(1)]])
        let open = database.runScript("BEGIN; INSERT INTO t VALUES (2)")
        XCTAssertTrue(open.inTransaction)
        XCTAssertTrue(database.inTransaction)
        _ = try database.execute("ROLLBACK")
        XCTAssertFalse(database.inTransaction)
        XCTAssertEqual(try rows(database, "SELECT count(*) FROM t"), [[.integer(1)]])
    }

    func testStopInterruptsALongQueryOffTheMainThread() async throws {
        let database = try makeDatabase("CREATE TABLE t (a)")
        let started = ContinuousClock.now
        let running = Task { @MainActor in
            try await database.perform { db in
                db.runScript("WITH RECURSIVE c(x) AS (SELECT 1 UNION ALL SELECT x + 1 FROM c) SELECT count(*) FROM c")
            }
        }
        try await Task.sleep(for: .milliseconds(300))
        database.interrupt()
        let outcome = try await running.value
        XCTAssertTrue(outcome.stopped, outcome.failure ?? "no failure")
        XCTAssertLessThan(ContinuousClock.now - started, .seconds(10))
        XCTAssertNil(database.runScript("SELECT 1").failure, "the connection works after Stop")
    }

    // MARK: Values

    func testEditingOneColumnKeepsEveryOtherValueExactly() throws {
        let database = try makeDatabase("CREATE TABLE v (id INTEGER PRIMARY KEY, n INTEGER, big INTEGER, t TEXT, empty TEXT, gone TEXT, b BLOB, num NUMERIC)")
        _ = try database.execute("INSERT INTO v VALUES (1, 5, 9223372036854775807, ?, '', NULL, x'00FF10', '007')", bindings: [.text("a\u{0}b")])
        let (v, columns, identity) = try table(database, "v")
        let page = try database.page(SQLitePageRequest(table: v, identity: identity, columns: columns))
        XCTAssertEqual(page.result.rows[0][3], .text("a\u{0}b"), "text after a NUL is kept")
        var values: [String: SQLiteValue] = [:]
        for (name, value) in zip(page.result.columns, page.result.rows[0]) { values[name] = value }
        var edit = RowEdit.update(columns: columns, values: values, key: page.keys[0])
        edit.fields["n"]?.text = "6"
        let written = try edit.values(columns: columns)
        XCTAssertEqual(written.map(\.0), ["n"], "only the edited column is written")
        try database.update(table: "v", identity: identity, key: try XCTUnwrap(page.keys[0]), values: written)
        XCTAssertEqual(try rows(database, "SELECT n, big, t = ?, empty, gone IS NULL, hex(b), typeof(num), num FROM v".replacingOccurrences(of: "?", with: "'a' || char(0) || 'b'")),
                       [[.integer(6), .integer(9223372036854775807), .integer(1), .text(""), .integer(1), .text("00FF10"), .text("integer"), .integer(7)]])

        edit = RowEdit.update(columns: columns, values: values, key: page.keys[0])
        edit.fields["n"]?.text = "six"
        XCTAssertThrowsError(try edit.values(columns: columns), "a word is not stored in a field marked Integer")
        edit.fields["n"]?.kind = .text
        XCTAssertEqual(try edit.values(columns: columns).first?.1, .text("six"))
        edit.fields["empty"]?.kind = .null
        XCTAssertEqual(try edit.values(columns: columns).last?.1, .null, "NULL and empty text are different")
    }

    func testInsertLeavesDefaultsToSQLiteAndBlobsCanBeReplacedFromAFile() throws {
        let database = try makeDatabase("CREATE TABLE f (id INTEGER PRIMARY KEY, name TEXT DEFAULT 'unnamed', made TEXT, data BLOB, size INTEGER GENERATED ALWAYS AS (length(data)) VIRTUAL)")
        let (f, columns, identity) = try table(database, "f")
        XCTAssertTrue(columns.first { $0.name == "size" }?.isGenerated == true)
        var edit = RowEdit.insert(columns: columns)
        XCTAssertNil(edit.fields["size"], "a generated column is not offered for input")
        edit.fields["made"]?.kind = .text
        edit.fields["made"]?.text = "today"
        try database.insert(table: "f", values: try edit.values(columns: columns))
        XCTAssertEqual(try rows(database, "SELECT id, name, made, data IS NULL FROM f"), [[.integer(1), .text("unnamed"), .text("today"), .integer(1)]])

        let page = try database.page(SQLitePageRequest(table: f, identity: identity, columns: columns))
        var values: [String: SQLiteValue] = [:]
        for (name, value) in zip(page.result.columns, page.result.rows[0]) { values[name] = value }
        edit = RowEdit.update(columns: columns, values: values, key: page.keys[0])
        let bytes = Data([0x89, 0x50, 0x4E, 0x47, 1, 2, 3])
        edit.fields["data"]?.replacement = bytes
        edit.fields["data"]?.kind = .blob
        try database.update(table: "f", identity: identity, key: try XCTUnwrap(page.keys[0]), values: try edit.values(columns: columns))
        XCTAssertEqual(try database.blob(table: "f", column: "data", identity: identity, key: try XCTUnwrap(page.keys[0])), bytes)
        XCTAssertEqual(try rows(database, "SELECT size FROM f"), [[.integer(7)]])
        XCTAssertEqual(BlobKind.fileExtension(bytes), "png")
    }

    // MARK: Snapshots, exports and CSV

    func testSnapshotOfAWALDatabaseHoldsCommittedDataInOneFile() throws {
        let database = try makeDatabase("CREATE TABLE t (a)")
        _ = try database.execute("PRAGMA journal_mode = WAL")
        _ = try database.execute("INSERT INTO t VALUES (1), (2), (3)")
        XCTAssertTrue(FileManager.default.fileExists(atPath: database.url.path + "-wal"), "the rows are still in the WAL")
        let copy = root.appending(path: "copy.sqlite")
        try SQLiteDatabase.snapshot(from: database.url, to: copy)
        XCTAssertFalse(SQLiteDatabase.usesWAL(copy))
        XCTAssertFalse(FileManager.default.fileExists(atPath: copy.path + "-wal"))
        let reopened = try SQLiteDatabase(url: copy, readOnly: true)
        XCTAssertEqual(try reopened.execute("SELECT count(*) FROM t").rows, [[.integer(3)]])
        XCTAssertEqual(try reopened.integrityCheck(), ["ok"])
    }

    func testCSVImportsInOneTransactionAndExportsBack() throws {
        let database = try makeDatabase("CREATE TABLE people (id INTEGER PRIMARY KEY, name TEXT NOT NULL UNIQUE, age INTEGER)")
        let text = "id;name;age\r\n1;\"Lee; Ann\";34\r\n2;\"Say \"\"hi\"\"\";\r\n3;\"two\nlines\";007\r\n"
        XCTAssertEqual(CSV.guessDelimiter(text), ";")
        let rows = CSV.parse(text, delimiter: ";")
        XCTAssertEqual(rows.count, 4)
        XCTAssertEqual(rows[1], ["1", "Lee; Ann", "34"])
        XCTAssertEqual(rows[2], ["2", "Say \"hi\"", ""])
        XCTAssertEqual(rows[3][1], "two\nlines")
        XCTAssertEqual(CSV.inferType(["1", "2", ""]), "INTEGER")
        XCTAssertEqual(CSV.inferType(["007", "12"]), "TEXT", "a leading zero is a code")
        XCTAssertEqual(CSV.inferType(["1.5", "2"]), "REAL")

        let bad = SQLiteDatabase.CSVImport(table: "people", create: nil, targets: ["id", "name", "age"],
                                           rows: Array(rows.dropFirst()) + [["4", "Lee; Ann", "50"]], emptyIsNull: true, conflict: "ABORT", firstLine: 2)
        XCTAssertThrowsError(try database.importCSV(bad)) { error in
            XCTAssertTrue(error.localizedDescription.contains("Line 5"), error.localizedDescription)
        }
        XCTAssertEqual(try self.rows(database, "SELECT count(*) FROM people"), [[.integer(0)]], "a failed import keeps nothing")

        var good = bad
        good.conflict = "IGNORE"
        let result = try database.importCSV(good)
        XCTAssertEqual(result.inserted, 3)
        XCTAssertEqual(result.skipped, 1)
        XCTAssertEqual(try self.rows(database, "SELECT age, typeof(age) FROM people ORDER BY id"),
                       [[.integer(34), .text("integer")], [.null, .text("null")], [.integer(7), .text("integer")]])

        let created = SQLiteDatabase.CSVImport(table: "codes", create: [("code", "TEXT"), ("n", "INTEGER")], targets: ["code", "n"],
                                               rows: [["007", "1"], ["010", "2"]], emptyIsNull: true, conflict: "ABORT", firstLine: 2)
        _ = try database.importCSV(created)
        XCTAssertEqual(try self.rows(database, "SELECT code, n FROM codes"), [[.text("007"), .integer(1)], [.text("010"), .integer(2)]])

        let out = root.appending(path: "people.csv")
        XCTAssertEqual(try database.export("SELECT name, age FROM people ORDER BY id", format: .csv, to: out), 3)
        let exported = try String(contentsOf: out, encoding: .utf8)
        XCTAssertEqual(CSV.parse(exported, delimiter: ","), [["name", "age"], ["Lee; Ann", "34"], ["Say \"hi\"", ""], ["two\nlines", "7"]])
        let json = root.appending(path: "people.json")
        _ = try database.export("SELECT id, name, age FROM people ORDER BY id LIMIT 1", format: .json, to: json)
        let decoded = try JSONSerialization.jsonObject(with: Data(contentsOf: json)) as? [[String: Any]]
        XCTAssertEqual(decoded?.first?["name"] as? String, "Lee; Ann")
        XCTAssertEqual(decoded?.first?["age"] as? Int, 34)
        XCTAssertThrowsError(try database.export("DELETE FROM people", format: .csv, to: out), "only a query that reads can be exported")
    }

    // MARK: The project workflow

    func testProjectCreatesImportsMovesAndDuplicatesDatabasesAsDatabases() async throws {
        try "print('hi')\n".write(to: root.appending(path: "main.py"), atomically: true, encoding: .utf8)
        let model = WorkspaceModel(project: Project(url: root))
        let created = try model.createDatabase(path: "data/inventory", in: nil, script: SQLiteSamples.equipment)
        XCTAssertEqual(created, "data/inventory.sqlite")
        XCTAssertTrue(model.isDatabase(created))
        XCTAssertFalse(model.isText(created), "a database never becomes a text buffer")
        XCTAssertThrowsError(try model.createDatabase(path: "inventory.sqlite", in: "data"))

        // Add files: a CSV and a database, from outside the project, into a folder with a clash.
        let outside = FileManager.default.temporaryDirectory.appending(path: "outside-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: outside) }
        try "a,b\n1,2\n".write(to: outside.appending(path: "inventory.sqlite"), atomically: true, encoding: .utf8)
        let external = outside.appending(path: "other db.sqlite")
        try SQLiteDatabase.create(at: external, script: "CREATE TABLE x (y)")
        XCTAssertEqual(model.importConflicts([outside.appending(path: "inventory.sqlite"), external], into: "data"), ["data/inventory.sqlite"])
        let added = try await model.importFiles([outside.appending(path: "inventory.sqlite"), external], into: "data", conflict: .keepBoth)
        XCTAssertEqual(added.paths, ["data/inventory 2.sqlite", "data/other db.sqlite"])
        XCTAssertTrue(SQLiteDatabase.isSQLiteFile(model.fileURL(created)), "the original was kept")
        XCTAssertTrue(model.isDatabase("data/other db.sqlite"), "a name with a space imports byte for byte")

        // Duplicate a WAL database: the copy has the committed rows.
        let open = try SQLiteDatabase(url: model.fileURL(created))
        _ = try open.execute("PRAGMA journal_mode = WAL")
        _ = try open.execute("INSERT INTO locations (name) VALUES ('Workshop')")
        try await model.duplicate(created)
        let copy = try SQLiteDatabase(url: model.fileURL("data/inventory copy.sqlite"), readOnly: true)
        XCTAssertEqual(try copy.execute("SELECT count(*) FROM locations").rows, [[.integer(4)]])

        // Move: the connection is closed first and the journal moves with the file.
        try model.move(created, to: "archive/inventory.sqlite")
        XCTAssertTrue(open.isClosed)
        XCTAssertFalse(FileManager.default.fileExists(atPath: model.fileURL(created).path + "-wal"))
        let moved = try SQLiteDatabase(url: model.fileURL("archive/inventory.sqlite"), readOnly: true)
        XCTAssertEqual(try moved.execute("SELECT count(*) FROM locations").rows, [[.integer(4)]])

        try model.delete("archive/inventory.sqlite")
        XCTAssertFalse(FileManager.default.fileExists(atPath: model.fileURL("archive/inventory.sqlite").path))
    }

    func testAFileThatBecomesADatabaseLeavesTheTextEditor() throws {
        let model = WorkspaceModel(project: Project(url: root))
        try model.create(path: "notes.db", in: nil, isDirectory: false)
        XCTAssertTrue(model.isText("notes.db"))
        try FileManager.default.removeItem(at: model.fileURL("notes.db"))
        try SQLiteDatabase.create(at: model.fileURL("notes.db"), script: "CREATE TABLE n (t)")
        model.setText("typed", for: "notes.db")
        model.save("notes.db")
        XCTAssertTrue(SQLiteDatabase.isSQLiteFile(model.fileURL("notes.db")), "text is never saved over a database")
        model.reloadChangedBuffers()
        XCTAssertTrue(model.isDatabase("notes.db"))
    }

    /// The SQLite course, read from the source tree, so it is checked on the
    /// device's Python and SQLite before its download is published.
    func testSQLiteCourseSolutionsPassStartersFailAndExamplesRunOnTheDevice() async throws {
        let source = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "Pythilo/Resources/Courses/40-sqlite.json")
        let course = try JSONDecoder().decode(Course.self, from: Data(contentsOf: source))
        XCTAssertEqual(course.id, "sqlite")
        XCTAssertEqual(course.lessons.count, 24)
        let session = RunSession.shared
        try await waitForPython(session)
        var failures: [String] = []
        for lesson in course.lessons {
            for (kind, code) in [("solution", lesson.solution), ("starter", lesson.starter)] {
                let folder = root.appending(path: "\(lesson.id)-\(kind)")
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                let path = folder.appending(path: "solution.py")
                try code.write(to: path, atomically: true, encoding: .utf8)
                var report: LessonReport?
                session.onCustom = { name, data in
                    if name == "lesson_result" { report = try? JSONDecoder().decode(LessonReport.self, from: data) }
                }
                session.submit(["kind": "lesson_check", "path": path.path, "root": folder.path, "cwd": folder.path,
                                "checks": lesson.checks.map { ["name": $0.name, "code": $0.code] }], label: lesson.id)
                try await wait(60) { report != nil && session.phase == .idle }
                let failed = report?.error != nil || report?.results.contains { !$0.ok } == true
                if kind == "solution" {
                    if let error = report?.error { failures.append("\(lesson.id): \(error)") }
                    for result in report?.results ?? [] where !result.ok { failures.append("\(lesson.id) / \(result.name): \(result.message)") }
                    if report?.results.count != lesson.checks.count { failures.append("\(lesson.id): missing check results") }
                } else if !failed {
                    failures.append("\(lesson.id): the starter passed every check")
                }
            }
            let pattern = try NSRegularExpression(pattern: "```python\\n([\\s\\S]*?)```")
            let body = lesson.body as NSString
            for (index, match) in pattern.matches(in: lesson.body, range: NSRange(location: 0, length: body.length)).enumerated() {
                let path = root.appending(path: "\(lesson.id)-example-\(index).py")
                try body.substring(with: match.range(at: 1)).write(to: path, atomically: true, encoding: .utf8)
                session.clearOutput()
                let id = session.submit(["kind": "script", "path": path.path, "root": root.path, "cwd": root.path], label: "Reading example")
                try await wait(30) { session.lastOutcome?.id == id && session.phase == .idle }
                if session.lastOutcome?.code != 0 { failures.append("\(lesson.id) example \(index): \(session.output.map(\.text).joined())") }
            }
        }
        XCTAssertEqual(failures, [], failures.joined(separator: "\n"))
    }

    private func waitForPython(_ session: RunSession) async throws {
        try await wait(90) { session.pythonVersion != nil && session.phase == .idle }
    }

    private func wait(_ seconds: TimeInterval, _ condition: @escaping @MainActor () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(seconds)
        while !condition() {
            guard Date() < deadline else {
                XCTFail("Timed out")
                throw CancellationError()
            }
            try await Task.sleep(for: .milliseconds(20))
        }
    }

    func testPythonAndTheViewerShareOneFile() async throws {
        let session = RunSession.shared
        let deadline = Date().addingTimeInterval(90)
        while session.pythonVersion == nil || session.phase != .idle {
            guard Date() < deadline else { return XCTFail("Python did not start") }
            try await Task.sleep(for: .milliseconds(50))
        }
        let model = WorkspaceModel(project: Project(url: root))
        let path = try model.createDatabase(path: "shared.sqlite", in: nil, script: SQLiteSamples.equipment)
        let viewer = try SQLiteDatabase(url: model.fileURL(path))
        _ = try viewer.execute("UPDATE equipment SET notes = 'from the viewer' WHERE id = 6")
        let script = """
        import sqlite3
        from contextlib import closing
        with closing(sqlite3.connect("shared.sqlite", autocommit=True)) as db:
            db.execute("PRAGMA foreign_keys = ON")
            print(db.execute("SELECT notes FROM equipment WHERE id = 6").fetchone()[0])
            db.execute("INSERT INTO locations (name) VALUES ('From Python')")
            try:
                db.execute("INSERT INTO checkouts VALUES (99, 'x', 'y', NULL)")
            except sqlite3.IntegrityError as error:
                print("refused:", error)
        """
        try script.write(to: root.appending(path: "main.py"), atomically: true, encoding: .utf8)
        session.clearOutput()
        let id = session.submit(["kind": "script", "path": root.appending(path: "main.py").path, "root": root.path, "cwd": root.path], label: "sqlite")
        while !(session.phase == .idle && session.lastOutcome?.id == id) {
            guard Date() < deadline.addingTimeInterval(60) else { return XCTFail("The script did not finish") }
            try await Task.sleep(for: .milliseconds(50))
        }
        let output = session.output.map(\.text).joined()
        XCTAssertEqual(session.lastOutcome?.code, 0, output)
        XCTAssertTrue(output.contains("from the viewer"), output)
        XCTAssertTrue(output.contains("refused: FOREIGN KEY constraint failed"), output)
        XCTAssertEqual(try viewer.execute("SELECT name FROM locations WHERE name = 'From Python'").rows, [[.text("From Python")]])
    }
}
