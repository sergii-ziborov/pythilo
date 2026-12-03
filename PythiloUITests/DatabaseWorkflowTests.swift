import XCTest

/// A SQLite database made in the project, browsed page by page, edited by its
/// key and queried, through the real screens.
@MainActor
final class DatabaseWorkflowTests: XCTestCase {
    func testNewSampleDatabaseOpensEditsAndRunsSQL() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-openTemplate", "blank", "-freshTemplate", "YES"]
        app.launch()

        // New file → Database → Sample.
        let files = app.buttons["files-button"]
        XCTAssertTrue(files.waitForExistence(timeout: 30))
        files.tap()
        let newFile = app.buttons["New file"]
        XCTAssertTrue(newFile.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["add-files"].exists, "Add files sits beside New file")
        newFile.tap()
        let kind = app.segmentedControls["new-item-kind"]
        XCTAssertTrue(kind.waitForExistence(timeout: 5))
        kind.buttons["Database"].tap()
        let path = app.textFields["new-item-path"]
        path.tap()
        path.typeText("data/inventory")
        app.buttons["new-database-sample"].tap()
        attach(app, "database-new-sheet")
        app.buttons["new-item-create"].tap()
        // The drawer stays open beside the new file; a tap outside closes it.
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.96, dy: 0.5)).tap()

        // It opens as a database, with its own tabs, not as text.
        let picker = app.buttons["database-table-picker"]
        XCTAssertTrue(picker.waitForExistence(timeout: 10))
        XCTAssertTrue(picker.label.contains("checkouts"), picker.label)
        XCTAssertTrue(app.staticTexts["database-page"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["database-page"].label.contains("1–4 of 4"), app.staticTexts["database-page"].label)
        attach(app, "database-data-checkouts")

        // A WITHOUT ROWID row opens for editing by its two-column key.
        containing("Ben", in: app).tap()
        let save = app.buttons["database-save-row"]
        XCTAssertTrue(save.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["field-kind-returned"].label.contains("NULL"), app.buttons["field-kind-returned"].label)
        attach(app, "database-row-editor")
        let returned = app.textFields["NULL"].firstMatch
        returned.tap()
        returned.typeText("2025-02-11 09:00")
        save.tap()
        XCTAssertTrue(containing("2025-02-11 09:00", in: app).waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["database-page"].label.contains("of 4"), "an edit is never an insert")

        // Schema says how rows are found.
        app.segmentedControls["database-mode"].buttons["Schema"].tap()
        XCTAssertTrue(app.staticTexts["WITHOUT ROWID"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Rows are edited by their primary key (equipment_id, taken)."].exists)
        attach(app, "database-schema")

        // SQL runs off the main thread and says what it did.
        app.segmentedControls["database-mode"].buttons["SQL"].tap()
        let editor = app.textViews["database-sql"]
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        editor.tap()
        editor.typeText("SELECT name, price FROM equipment WHERE price > 400 ORDER BY price DESC;")
        attach(app, "database-sql-keyboard")
        app.buttons["database-run"].tap()
        let status = app.staticTexts["database-run-status"]
        XCTAssertTrue(status.waitForExistence(timeout: 10))
        XCTAssertTrue(status.label.hasPrefix("4 rows"), status.label)
        XCTAssertTrue(containing("Oscilloscope", in: app).exists)
        attach(app, "database-sql-result")

        // A transaction stays visible until it is committed or rolled back.
        editor.tap()
        editor.typeText("\nBEGIN; DELETE FROM checkouts;")
        app.buttons["database-run"].tap()
        let rollback = app.buttons["database-rollback"]
        XCTAssertTrue(rollback.waitForExistence(timeout: 10))
        attach(app, "database-transaction-open")
        rollback.tap()
        XCTAssertTrue(rollback.waitForNonExistence(timeout: 10))
        app.segmentedControls["database-mode"].buttons["Data"].tap()
        XCTAssertTrue(app.staticTexts["database-page"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["database-page"].label.contains("of 4"), app.staticTexts["database-page"].label)
    }

    /// A table designed column by column, filled with sample rows, changed in
    /// Schema and queried from a template, without typing SQL.
    func testDesignATableFillItAndChangeItsColumns() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-openTemplate", "blank", "-freshTemplate", "YES"]
        app.launch()

        let files = app.buttons["files-button"]
        XCTAssertTrue(files.waitForExistence(timeout: 30))
        files.tap()
        let newFile = app.buttons["New file"]
        XCTAssertTrue(newFile.waitForExistence(timeout: 5))
        newFile.tap()
        let kind = app.segmentedControls["new-item-kind"]
        XCTAssertTrue(kind.waitForExistence(timeout: 5))
        kind.buttons["Database"].tap()
        let path = app.textFields["new-item-path"]
        path.tap()
        path.typeText("library")
        app.buttons["new-item-create"].tap()
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.96, dy: 0.5)).tap()

        // An empty database offers to design a table.
        let create = app.buttons["database-create-table"]
        XCTAssertTrue(create.waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["database-import"].exists)
        attach(app, "database-empty")
        create.tap()

        let name = app.textFields["table-name"]
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        name.tap()
        name.typeText("books")
        app.buttons["designer-common"].tap()
        app.buttons["price, real"].tap()
        app.buttons["designer-common"].tap()
        app.buttons["created_at, set when added"].tap()
        XCTAssertTrue(app.staticTexts["price"].waitForExistence(timeout: 5))
        attach(app, "table-designer")
        app.buttons["table-create"].tap()

        // The new table opens empty, and sample rows fill it.
        let picker = app.buttons["database-table-picker"]
        XCTAssertTrue(picker.waitForExistence(timeout: 10))
        XCTAssertTrue(picker.label.contains("books"), picker.label)
        app.buttons["database-add"].tap()
        app.buttons["database-sample-rows"].tap()
        let add = app.buttons["sample-add"]
        XCTAssertTrue(add.waitForExistence(timeout: 5))
        app.segmentedControls["sample-count"].buttons["50"].tap()
        XCTAssertTrue(add.wait(for: \.isEnabled, toEqual: true, timeout: 10))
        attach(app, "sample-rows")
        add.tap()
        let page = app.staticTexts["database-page"]
        XCTAssertTrue(page.waitForExistence(timeout: 10))
        XCTAssertTrue(page.wait(for: \.label, toEqual: "1–50 of 50", timeout: 10), page.label)
        attach(app, "sample-rows-added")

        // Schema adds a column and renames one, through menus.
        app.segmentedControls["database-mode"].buttons["Schema"].tap()
        let addColumn = app.buttons["schema-add-column"]
        XCTAssertTrue(addColumn.waitForExistence(timeout: 5))
        addColumn.tap()
        let columnName = app.textFields["column-name"]
        XCTAssertTrue(columnName.waitForExistence(timeout: 5))
        columnName.tap()
        columnName.typeText("rating")
        attach(app, "add-column")
        app.buttons["column-add"].tap()
        XCTAssertTrue(app.buttons["schema-column-rating"].waitForExistence(timeout: 10))
        app.buttons["schema-column-name"].tap()
        app.buttons["Rename…"].tap()
        let rename = app.alerts.textFields.firstMatch
        XCTAssertTrue(rename.waitForExistence(timeout: 5))
        rename.clearAndType("title")
        app.alerts.buttons["Rename"].tap()
        XCTAssertTrue(app.buttons["schema-column-title"].waitForExistence(timeout: 10))
        attach(app, "schema-tools")

        // A column's type changes from its menu, once the sheet has said what
        // happens to the values in it.
        let price = app.buttons["schema-column-price"]
        XCTAssertTrue(price.label.contains("REAL"), price.label)
        price.tap()
        app.buttons["Change type or rules…"].tap()
        let type = app.buttons["column-type"]
        XCTAssertTrue(type.waitForExistence(timeout: 5))
        type.tap()
        let text = app.buttons["TEXT"].firstMatch
        XCTAssertTrue(text.waitForExistence(timeout: 5))
        text.tap()
        let summary = app.staticTexts["column-change-summary"]
        XCTAssertTrue(summary.waitForExistence(timeout: 10))
        XCTAssertTrue(summary.label.contains("converted"), summary.label)
        attach(app, "edit-column")
        app.buttons["column-save"].tap()
        XCTAssertTrue(price.waitForLabel(containing: "TEXT", timeout: 10), price.label)
        attach(app, "column-type-changed")

        // A statement from the menu, coloured, runs as written.
        app.segmentedControls["database-mode"].buttons["SQL"].tap()
        let templates = app.buttons["database-templates"]
        XCTAssertTrue(templates.waitForExistence(timeout: 5))
        templates.tap()
        app.buttons["Count by group"].tap()
        XCTAssertTrue(app.buttons["Insert books"].exists, "table names sit a tap away")
        app.buttons["database-run"].tap()
        let status = app.staticTexts["database-run-status"]
        XCTAssertTrue(status.waitForExistence(timeout: 10))
        XCTAssertTrue(status.label.contains("rows") || status.label.contains("row ·"), status.label)
        XCTAssertFalse(status.label.contains("failed"), status.label)
        attach(app, "sql-template-run")

        // The whole database exports as SQL.
        app.buttons["database-actions"].tap()
        app.buttons["Export"].tap()
        app.buttons["SQL script"].tap()
        XCTAssertTrue(app.otherElements["ActivityListView"].waitForExistence(timeout: 10) || app.navigationBars["library.sql"].waitForExistence(timeout: 2) || app.buttons["Save to Files"].waitForExistence(timeout: 3))
        attach(app, "export-sql")
    }

    /// Add files opens the Files picker from the drawer and from a folder's menu.
    func testAddFilesOpensTheFilesPickerFromTheDrawerAndAFolder() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-openTemplate", "blank", "-freshTemplate", "YES"]
        app.launch()
        let files = app.buttons["files-button"]
        XCTAssertTrue(files.waitForExistence(timeout: 30))
        files.tap()
        let add = app.buttons["add-files"]
        XCTAssertTrue(add.waitForExistence(timeout: 5))
        add.tap()
        XCTAssertTrue(pickerAppeared(app), "Add files shows the Files picker")
        attach(app, "add-files-picker")
        app.buttons["Cancel"].firstMatch.tap()

        XCTAssertTrue(app.buttons["New folder"].waitForExistence(timeout: 5))
        app.buttons["New folder"].tap()
        let path = app.textFields["new-item-path"]
        XCTAssertTrue(path.waitForExistence(timeout: 5))
        path.typeText("data")
        app.buttons["new-item-create"].tap()
        let folder = app.buttons["tree-data"].firstMatch.exists ? app.buttons["tree-data"].firstMatch : app.descendants(matching: .any)["tree-data"].firstMatch
        XCTAssertTrue(folder.waitForExistence(timeout: 5))
        folder.press(forDuration: 1.2)
        let here = app.buttons["Add files here…"]
        XCTAssertTrue(here.waitForExistence(timeout: 5))
        here.tap()
        XCTAssertTrue(pickerAppeared(app), "Add files here… shows the Files picker")
        app.buttons["Cancel"].firstMatch.tap()
    }

    private func pickerAppeared(_ app: XCUIApplication) -> Bool {
        let deadline = Date().addingTimeInterval(10)
        while Date() < deadline {
            if app.buttons["Cancel"].exists && (app.buttons["Browse"].exists || app.buttons["Recents"].exists || app.navigationBars.count > 0) { return true }
            Thread.sleep(forTimeInterval: 0.3)
        }
        return false
    }

    /// A grid row reads as one element, its cells joined in its label.
    private func containing(_ text: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
    }

    private func attach(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }
}

private extension XCUIElement {
    func waitForLabel(containing text: String, timeout: TimeInterval) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if exists, label.contains(text) { return true }
            Thread.sleep(forTimeInterval: 0.3)
        }
        return false
    }

    func clearAndType(_ text: String) {
        tap()
        if let current = value as? String, !current.isEmpty {
            typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: current.count))
        }
        typeText(text)
    }
}
