import XCTest

@MainActor
final class AutomationDiscoveryUITests: XCTestCase {
    private func capture(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    func testNewProjectShowsAutomationPreviewsTextAndOpensNamedScript() {
        continueAfterFailure = false
        let app = XCUIApplication()
        let name = "ios-example-" + UUID().uuidString.prefix(8)
        app.launchArguments = ["-tab", "projects"]
        app.launch()
        let new = app.buttons["project-new"]
        XCTAssertTrue(new.waitForExistence(timeout: 30))
        new.tap()
        let entry = app.buttons["template-automation"]
        XCTAssertTrue(entry.waitForExistence(timeout: 8))
        XCTAssertTrue(entry.isHittable)
        XCTAssertTrue(entry.label.contains("iOS automation"))
        capture(app, "automation-new-project")
        let field = app.textFields["project-name"]
        field.tap()
        field.typeText(String(name))
        entry.tap()
        let preview = app.buttons["automation-preview"]
        XCTAssertTrue(preview.waitForExistence(timeout: 8))
        tapVisiblePadding(preview, in: app)
        let result = app.staticTexts["automation-result"]
        XCTAssertTrue(result.waitForExistence(timeout: 25))
        XCTAssertEqual(result.label, "Hello from Pythilo")
        capture(app, "automation-text-preview")
        app.buttons["automation-create"].tap()
        let run = app.buttons["run-button"]
        XCTAssertTrue(run.waitForExistence(timeout: 15))
        XCTAssertFalse(app.alerts.firstMatch.exists)
        app.buttons["Back to projects"].firstMatch.tap()
        XCTAssertTrue(app.buttons["project-" + name].waitForExistence(timeout: 8))
    }

    func testLabsRunsFilePreviewAndCreatesInteractiveProject() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-tab", "labs"]
        app.launch()
        let entry = app.buttons["labs-ios-automation"]
        XCTAssertTrue(entry.waitForExistence(timeout: 30))
        XCTAssertTrue(entry.label.contains("iOS automation"))
        XCTAssertTrue(app.staticTexts["140 interactive labs"].exists)
        capture(app, "automation-labs-entry")
        tapVisiblePadding(entry, in: app)
        let checklist = app.buttons["automation-example-ios-checklist"]
        XCTAssertTrue(checklist.waitForExistence(timeout: 8))
        checklist.tap()
        let preview = app.buttons["automation-preview"]
        tapVisiblePadding(preview, in: app)
        let result = app.staticTexts["automation-result"]
        XCTAssertTrue(result.waitForExistence(timeout: 25))
        XCTAssertEqual(result.label, "- [ ] Apples\n- [ ] Rice\n- [ ] Tea")
        capture(app, "automation-checklist-preview")
        let speech = app.buttons["automation-example-ios-speech"]
        tapVisiblePadding(speech, in: app)
        XCTAssertFalse(preview.exists)
        app.buttons["automation-create"].tap()
        let run = app.buttons["run-button"]
        XCTAssertTrue(run.waitForExistence(timeout: 15))
        XCTAssertFalse(app.alerts["Read aloud"].exists)
        run.tap()
        let dialog = app.alerts["Read aloud"]
        XCTAssertTrue(dialog.waitForExistence(timeout: 15))
        dialog.buttons["Cancel"].tap()
        XCTAssertTrue(run.waitForExistence(timeout: 8))
    }
}
