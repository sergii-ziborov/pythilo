import XCTest

@MainActor
final class ScriptAutomationUITests: XCTestCase {
    /// Exercises the actual Packages sheet and the terminal in the same project.
    func testInstallFromPyPIImportInTerminalAndRemove() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        let project = "pip-ui-" + String(UUID().uuidString.prefix(8))
        app.launchArguments = ["-seedProjects", project, "-openProject", project]
        app.launch()
        XCTAssertTrue(app.buttons["run-button"].waitForExistence(timeout: 30))
        func packages() {
            app.buttons["Project actions"].firstMatch.tap()
            XCTAssertTrue(app.buttons["Packages"].firstMatch.waitForExistence(timeout: 6))
            app.buttons["Packages"].firstMatch.tap()
            XCTAssertTrue(app.textFields["package-name"].waitForExistence(timeout: 8))
        }
        packages()
        let name = app.textFields["package-name"]
        name.tap()
        name.typeText("tomli-w>=1.2,<1.2.1")
        app.buttons["package-install"].tap()
        let remove = app.buttons["Remove tomli_w"]
        XCTAssertTrue(remove.waitForExistence(timeout: 90))
        XCTAssertTrue(app.staticTexts["1.2.0"].firstMatch.exists)
        app.buttons["Close"].firstMatch.tap()
        app.buttons["panel-terminal"].tap()
        let field = app.textFields["terminal-field"]
        XCTAssertTrue(field.waitForExistence(timeout: 8))
        field.tap()
        field.typeText("python -c \"import tomli_w; print(tomli_w.dumps(dict(verified=42)))\"\n")
        expectation(for: NSPredicate(format: "value CONTAINS %@", "verified = 42"), evaluatedWith: app.textViews["output-text"])
        waitForExpectations(timeout: 30)
        let hide = app.buttons["terminal-keyboard-hide"]
        if hide.exists && hide.isHittable { hide.tap() }
        XCTAssertTrue(app.buttons["panel-code"].waitForExistence(timeout: 8))
        app.buttons["panel-code"].tap()
        packages()
        XCTAssertTrue(remove.waitForExistence(timeout: 5))
        remove.tap()
        XCTAssertTrue(remove.waitForNonExistence(timeout: 20))
        XCTAssertFalse(app.buttons["View pip output in Terminal"].exists)
    }

    func testLinkNeedsApprovalAndPassesArgumentsToLocalScript() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-openTemplate", "automation"]
        app.launch()
        XCTAssertTrue(app.buttons["run-button"].waitForExistence(timeout: 30))
        app.buttons["Project actions"].firstMatch.tap()
        XCTAssertTrue(app.buttons["script-automation"].waitForExistence(timeout: 5))
        app.buttons["script-automation"].tap()
        XCTAssertTrue(app.buttons["automation-copy"].waitForExistence(timeout: 6))
        app.buttons["Done"].firstMatch.tap()
        let url = try XCTUnwrap(URL(string: "pythilo://run?project=shot-automation&script=main.py&arg=Hello%20%20%20World"))
        app.open(url)
        let approve = app.buttons["confirm-script-run"]
        XCTAssertTrue(approve.waitForExistence(timeout: 10))
        XCTAssertFalse(app.alerts["Clean text"].exists)
        app.buttons["Review in editor"].tap()
        XCTAssertTrue(approve.waitForNonExistence(timeout: 4))
        XCTAssertTrue(app.textViews["Source code editor"].exists)
        app.open(url)
        XCTAssertTrue(approve.waitForExistence(timeout: 10))
        approve.tap()
        let prompt = app.alerts["Clean text"]
        XCTAssertTrue(prompt.waitForExistence(timeout: 12))
        XCTAssertTrue(prompt.staticTexts["Hello World"].exists)
        prompt.buttons["Cancel"].tap()
        XCTAssertTrue(app.buttons["run-button"].waitForExistence(timeout: 6))
    }
}
