import XCTest

@MainActor
final class CourseNavigationTests: XCTestCase {
    func testSystemsProjectLabRunsAndOpensItsLesson() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-tab", "labs", "-openLab", "indexproject"]
        app.launch()
        let answer = app.buttons["lab-answer"]
        XCTAssertTrue(answer.waitForExistence(timeout: 30))
        for _ in 0..<8 {
            if answer.isHittable { break }
            app.swipeUp()
        }
        answer.tap()
        app.buttons["Use it"].tap()
        app.buttons["lab-trace"].coordinate(withNormalizedOffset: CGVector(dx: 0.08, dy: 0.82)).tap()
        XCTAssertTrue(app.staticTexts["Every check passed"].waitForExistence(timeout: 30))
        let lesson = app.buttons["lab-lesson-project-indexproject"]
        for _ in 0..<10 {
            if lesson.isHittable { break }
            app.swipeDown()
        }
        lesson.tap()
        XCTAssertTrue(app.buttons["lesson-lab-indexproject"].waitForExistence(timeout: 10))
        let screenshot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        screenshot.name = "systems-project-native-linked"
        screenshot.lifetime = .keepAlways
        add(screenshot)
    }

    func testRidgeProjectSolutionPassesThroughTheLessonUI() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-tab", "learn", "-openLesson", "project-ridgeworkflow", "-lessonMode", "code"]
        app.launch()
        XCTAssertTrue(app.buttons["lesson-check"].waitForExistence(timeout: 30))
        for number in 1...3 { app.buttons["Hint \(number) of 3"].tap() }
        app.buttons["Solution"].tap()
        app.buttons["Show the solution"].tap()
        app.buttons["lesson-check"].coordinate(withNormalizedOffset: CGVector(dx: 0.08, dy: 0.18)).tap()
        XCTAssertTrue(app.navigationBars["All checks passed"].waitForExistence(timeout: 30))
        let screenshot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        screenshot.name = "ridge-project-native-passed"
        screenshot.lifetime = .keepAlways
        add(screenshot)
    }

    /// The checks that pass in the lesson pass under pytest in the project it is kept as.
    func testALessonKeptAsAProjectPassesItsChecksInTheTerminal() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-tab", "learn", "-openLesson", "values-and-names", "-lessonMode", "code"]
        app.launch()
        XCTAssertTrue(app.buttons["lesson-check"].waitForExistence(timeout: 30))
        while let hint = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Hint '")).allElementsBoundByIndex.first(where: { $0.isHittable }) {
            hint.tap()
        }
        app.buttons["Solution"].tap()
        app.buttons["Show the solution"].tap()
        app.buttons["lesson-check"].coordinate(withNormalizedOffset: CGVector(dx: 0.08, dy: 0.18)).tap()
        XCTAssertTrue(app.navigationBars["All checks passed"].waitForExistence(timeout: 30))
        let keep = app.buttons["Keep as a project"]
        XCTAssertTrue(keep.waitForExistence(timeout: 5))
        keep.tap()

        let terminal = app.buttons["panel-terminal"]
        XCTAssertTrue(terminal.waitForExistence(timeout: 30))
        terminal.tap()
        let field = app.textFields["terminal-field"]
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.tap()
        field.typeText("pytest -q\n")
        let passed = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS '5 passed' OR value CONTAINS '5 passed'")).firstMatch
        XCTAssertTrue(passed.waitForExistence(timeout: 60), "pytest reports the lesson's five checks as passed")
        let screenshot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        screenshot.name = "lesson-project-pytest"
        screenshot.lifetime = .keepAlways
        add(screenshot)
    }

    func testLabTabCanOpenItsRelatedLessonAndReturnToPractice() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-tab", "labs", "-openLab", "rocauc"]
        app.launch()
        let lesson = app.buttons["lab-lesson-stat-roc-auc"]
        XCTAssertTrue(lesson.waitForExistence(timeout: 30))
        lesson.tap()
        let lab = app.buttons["lesson-lab-rocauc"]
        XCTAssertTrue(lab.waitForExistence(timeout: 10))
        lab.tap()
        XCTAssertTrue(app.buttons["lab-answer"].waitForExistence(timeout: 10))
    }

    func testRelatedLessonAndLabNavigateInBothDirections() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-tab", "learn", "-openLesson", "stat-roc-auc"]
        app.launch()
        let link = app.buttons["lesson-lab-rocauc"]
        XCTAssertTrue(link.waitForExistence(timeout: 30))
        link.coordinate(withNormalizedOffset: CGVector(dx: 0.05, dy: 0.5)).tap()
        XCTAssertTrue(app.buttons["lab-answer"].waitForExistence(timeout: 10))
        let lesson = app.buttons["lab-lesson-stat-roc-auc"]
        XCTAssertTrue(lesson.exists)
        lesson.coordinate(withNormalizedOffset: CGVector(dx: 0.05, dy: 0.5)).tap()
        XCTAssertTrue(app.buttons["lesson-lab-rocauc"].waitForExistence(timeout: 10))
        let screenshot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        screenshot.name = "senior-lesson-lab-linked"
        screenshot.lifetime = .keepAlways
        add(screenshot)
    }

    func testPydanticRootModelWorkedSolutionPassesThroughTheLessonUI() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-tab", "learn", "-openLesson", "pd-root-model", "-lessonMode", "code"]
        app.launch()
        XCTAssertTrue(app.buttons["lesson-check"].waitForExistence(timeout: 20))
        for number in 1...3 { app.buttons["Hint \(number) of 3"].tap() }
        app.buttons["Solution"].tap()
        app.buttons["Show the solution"].tap()
        app.buttons["lesson-check"].coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.2)).tap()
        XCTAssertTrue(app.navigationBars["All checks passed"].waitForExistence(timeout: 30))
        let screenshot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        screenshot.name = "pydantic-root-model-native-check"
        screenshot.lifetime = .keepAlways
        add(screenshot)
    }

    func testPydanticReadingExampleRunsWithoutASolution() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-tab", "learn", "-openLesson", "pd-root-model"]
        app.launch()
        let run = app.buttons["Run example"].firstMatch
        XCTAssertTrue(run.waitForExistence(timeout: 20))
        // Move the whole code card clear of the fixed lesson action bar.
        app.swipeUp()
        for _ in 0..<6 {
            if run.isHittable { break }
            app.swipeUp()
        }
        run.tap()
        XCTAssertTrue(app.navigationBars["Output"].waitForExistence(timeout: 30))
        let output = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "[\"tea\",\"new\"]")).firstMatch
        let ran = output.waitForExistence(timeout: 30)
        let screenshot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        screenshot.name = "pydantic-reading-native-output"
        screenshot.lifetime = .keepAlways
        add(screenshot)
        if !ran { print(app.debugDescription) }
        XCTAssertTrue(ran)
    }
}
