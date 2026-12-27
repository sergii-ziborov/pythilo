import XCTest

@MainActor
final class PackageSearchUITests: XCTestCase {
    private func launch() -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        let project = "packages-" + String(UUID().uuidString.prefix(8))
        app.launchArguments = ["-seedProjects", project, "-openProject", project]
        app.launch()
        XCTAssertTrue(app.buttons["run-button"].waitForExistence(timeout: 30))
        app.buttons["Project actions"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Packages"].firstMatch.waitForExistence(timeout: 8))
        app.buttons["Packages"].firstMatch.tap()
        XCTAssertTrue(app.textFields["package-name"].waitForExistence(timeout: 8))
        return app
    }

    private func capture(_ name: String, _ app: XCUIApplication) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    func testDjangoFromPrefixInstallsLocallyAndPipUsesWritableCache() throws {
        let app = launch()
        let field = app.textFields["package-name"]
        field.tap()
        field.typeText("djan")
        let django = app.buttons["package-result-django"]
        XCTAssertTrue(django.waitForExistence(timeout: 8))
        XCTAssertTrue(django.isHittable)
        XCTAssertFalse(app.buttons["package-install"].exists)
        capture("PyPI suggestions", app)
        django.tap()
        let install = app.buttons["package-install-version"]
        XCTAssertTrue(install.waitForExistence(timeout: 35))
        XCTAssertTrue(install.isEnabled)
        XCTAssertTrue(app.staticTexts["Django"].firstMatch.exists)
        let selectedVersion = String(install.label.dropFirst("Install ".count))
        XCTAssertFalse(selectedVersion.isEmpty)
        capture("Django releases", app)
        install.tap()
        let remove = app.buttons["Remove django"]
        XCTAssertTrue(remove.waitForExistence(timeout: 120))
        XCTAssertTrue(app.staticTexts[selectedVersion].firstMatch.exists)
        capture("Installed Django", app)
        app.buttons["Close"].firstMatch.tap()
        app.buttons["panel-terminal"].tap()
        let terminal = app.textFields["terminal-field"]
        XCTAssertTrue(terminal.waitForExistence(timeout: 8))
        terminal.tap()
        terminal.typeText("python -c \"import django; print(django.__file__)\"\n")
        let output = app.textViews["output-text"]
        expectation(for: NSPredicate(format: "value CONTAINS %@", ".pythilo/site-packages/django/__init__.py"), evaluatedWith: output)
        waitForExpectations(timeout: 30)
        terminal.typeText("pip install pip\n")
        expectation(for: NSPredicate(format: "value CONTAINS %@", "Requirement already satisfied: pip"), evaluatedWith: output)
        waitForExpectations(timeout: 30)
        let text = try XCTUnwrap(output.value as? String)
        XCTAssertFalse(text.contains("cache has been disabled"), text)
        XCTAssertFalse(text.contains("sudo"), text)
        capture("Project import and pip cache", app)
    }

    func testPickSpecificVersionFromSearch() {
        let app = launch()
        let field = app.textFields["package-name"]
        field.tap()
        field.typeText("tomli_w")
        let match = app.buttons["package-result-tomli-w"]
        XCTAssertTrue(match.waitForExistence(timeout: 10))
        match.tap()
        let version = app.buttons["package-version-1.1.0"]
        XCTAssertTrue(version.waitForExistence(timeout: 35))
        version.tap()
        let install = app.buttons["package-install-version"]
        XCTAssertEqual(install.label, "Install 1.1.0")
        install.tap()
        let remove = app.buttons["Remove tomli_w"]
        XCTAssertTrue(remove.waitForExistence(timeout: 90))
        XCTAssertTrue(app.staticTexts["1.1.0"].firstMatch.exists)
        remove.tap()
        XCTAssertTrue(remove.waitForNonExistence(timeout: 25))
    }
}
