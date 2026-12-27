import XCTest

@MainActor
final class AutomationLibraryUITests: XCTestCase {
    private func capture(_ app: XCUIApplication, _ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func gallery() -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-tab", "labs"]
        app.launch()
        let entry = app.buttons["labs-ios-automation"]
        XCTAssertTrue(entry.waitForExistence(timeout: 30))
        tapVisiblePadding(entry, in: app)
        XCTAssertTrue(app.buttons["automation-browse"].waitForExistence(timeout: 8))
        return app
    }

    func testExploreSearchFavoriteAndRunCSV() {
        let app = gallery()
        capture(app, "automation-gallery")
        app.buttons["automation-browse"].tap()
        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 8))
        capture(app, "automation-directory")
        search.tap()
        search.typeText("json")
        let star = app.buttons["favorite-ios-json-csv"].firstMatch
        XCTAssertTrue(star.waitForExistence(timeout: 8))
        if !star.isSelected { star.tap() }
        app.buttons["browse-ios-json-csv"].firstMatch.tap()
        let preview = app.buttons["automation-preview"]
        XCTAssertTrue(preview.waitForExistence(timeout: 8))
        tapVisiblePadding(preview, in: app)
        let result = app.staticTexts["automation-result"]
        XCTAssertTrue(result.waitForExistence(timeout: 25))
        XCTAssertTrue(result.label.contains("Rice,1,kg"))
        XCTAssertTrue(app.buttons["automation-export"].exists)
        capture(app, "automation-csv")
        app.buttons["automation-browse"].tap()
        let favorites = app.segmentedControls["automation-filter"].buttons
            .matching(NSPredicate(format: "label BEGINSWITH %@", "Favorites")).firstMatch
        XCTAssertTrue(favorites.waitForExistence(timeout: 8))
        favorites.tap()
        let saved = app.buttons["browse-ios-json-csv"].firstMatch
        XCTAssertTrue(saved.waitForExistence(timeout: 5))
        star.tap()
        XCTAssertTrue(saved.waitForNonExistence(timeout: 5))
    }

    func testPhotoCategoryAndQRPreview() {
        let app = gallery()
        app.buttons["automation-category-Photos & QR"].tap()
        let picker = app.buttons["automation-example-ios-photo"]
        XCTAssertTrue(picker.waitForExistence(timeout: 5))
        picker.tap()
        let preview = app.buttons["automation-preview"]
        XCTAssertTrue(preview.waitForExistence(timeout: 8))
        XCTAssertEqual(preview.label, "Choose photo")
        capture(app, "automation-photos")
        app.buttons["automation-example-ios-qr-create"].tap()
        tapVisiblePadding(preview, in: app)
        let image = app.images["automation-image"]
        XCTAssertTrue(image.waitForExistence(timeout: 25))
        XCTAssertEqual(image.label, "code.png")
        let export = app.buttons["automation-export"]
        XCTAssertTrue(export.waitForExistence(timeout: 5))
        XCTAssertTrue(export.isHittable)
        capture(app, "automation-qr")
        export.tap()
        let save = app.buttons["Save"].firstMatch
        XCTAssertTrue(save.waitForExistence(timeout: 25))
        // Files can expose the save action without an editable filename
        // (iOS 27). Check both the actual preview name and the picker.
        let filename = app.textFields["DOCPicker.filenameTextField"].firstMatch
        if filename.waitForExistence(timeout: 5) {
            XCTAssertTrue((filename.value as? String)?.hasPrefix("code") == true)
        } else {
            XCTAssertTrue(app.buttons["DOCPicker.actionButton"].firstMatch.isHittable)
        }
        capture(app, "automation-export")
        // Files on iOS 26 can present just a grabber instead of a Cancel button.
        if app.buttons["Cancel"].firstMatch.exists && app.buttons["Cancel"].firstMatch.isHittable {
            app.buttons["Cancel"].firstMatch.tap()
        } else {
            app.navigationBars["FullDocumentManagerViewControllerNavigationBar"].firstMatch.swipeDown()
        }
        XCTAssertTrue(save.waitForNonExistence(timeout: 8))
        XCTAssertTrue(export.waitForExistence(timeout: 8))
        XCTAssertFalse(app.alerts.firstMatch.exists)
    }

    func testCreateDeviceExampleReviewBeforeUsingSensor() {
        let app = gallery()
        app.buttons["automation-browse"].tap()
        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 8))
        search.tap()
        search.typeText("tilt")
        let level = app.buttons["browse-ios-level"]
        XCTAssertTrue(level.waitForExistence(timeout: 8))
        level.tap()
        let create = app.buttons["automation-create"]
        XCTAssertTrue(create.waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["Pocket level"].firstMatch.exists)
        capture(app, "automation-device")
        create.tap()
        let run = app.buttons["run-button"]
        XCTAssertTrue(run.waitForExistence(timeout: 12))
        XCTAssertFalse(app.alerts.firstMatch.exists)
        run.tap()
        let dialog = app.alerts["Pocket level"]
        XCTAssertTrue(dialog.waitForExistence(timeout: 15))
        dialog.buttons["Cancel"].tap()
        XCTAssertTrue(run.waitForExistence(timeout: 8))
    }
}
