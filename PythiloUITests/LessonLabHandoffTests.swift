import XCTest

/// "Try my code in the Lab" from a lesson whose Lab asks for a different function: the
/// differences and the adapter come first, the code runs in the Lab, and the lesson is one tap back.
@MainActor
final class LessonLabHandoffTests: XCTestCase {
    func testLessonCodeReachesTheLabThroughAVisibleAdapterAndComesBack() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-tab", "learn", "-openLesson", "topological-order", "-lessonMode", "code"]
        app.launch()
        XCTAssertTrue(app.buttons["lesson-check"].waitForExistence(timeout: 30))
        for number in 1...3 { app.buttons["Hint \(number) of 3"].tap() }
        app.buttons["Solution"].tap()
        app.buttons["Show the solution"].tap()
        app.segmentedControls["lesson-mode"].buttons["Lesson"].tap()

        let tryIt = app.buttons["lesson-lab-try-topological"]
        XCTAssertTrue(tryIt.waitForExistence(timeout: 10))
        tryIt.tap()

        // Before anything runs: how the two differ, the adapter, and a choice.
        let contract = app.otherElements["lab-contract"]
        XCTAssertTrue(app.navigationBars["Lesson and Lab differ"].waitForExistence(timeout: 30))
        XCTAssertTrue(app.staticTexts["task_order(graph)"].exists || contract.staticTexts["task_order(graph)"].exists)
        let place = app.buttons["lab-handoff-place"]
        for _ in 0..<6 where !place.isHittable { app.swipeUp() }
        capture(app, "lesson-lab-differences")
        place.tap()

        let card = app.otherElements["lab-handoff"]
        XCTAssertTrue(card.waitForExistence(timeout: 10) || app.buttons["lab-handoff-back"].waitForExistence(timeout: 5))
        let trace = app.buttons["lab-trace"]
        for _ in 0..<6 where !trace.isHittable { app.swipeUp() }
        trace.coordinate(withNormalizedOffset: CGVector(dx: 0.08, dy: 0.82)).tap()
        XCTAssertTrue(app.staticTexts["Every check passed"].waitForExistence(timeout: 60))
        capture(app, "lesson-lab-adapted-trace")

        let back = app.buttons["lab-handoff-back"]
        for _ in 0..<8 where !back.isHittable { app.swipeDown() }
        back.tap()
        // The lesson is as it was left: in Code, with its own code and Check.
        XCTAssertTrue(app.buttons["lesson-check"].waitForExistence(timeout: 10))
        app.segmentedControls["lesson-mode"].buttons["Lesson"].tap()
        XCTAssertTrue(app.buttons["lesson-lab-try-topological"].waitForExistence(timeout: 10))
    }

    private func capture(_ app: XCUIApplication, _ name: String) {
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = name
        screenshot.lifetime = .keepAlways
        add(screenshot)
    }
}
