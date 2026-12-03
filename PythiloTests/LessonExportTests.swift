import XCTest
@testable import Pythilo

/// What a lesson kept as a project is made of. The runtime gate runs it.
final class LessonExportTests: XCTestCase {
    private func lesson(checks: [LessonCheck]) -> Lesson {
        Lesson(id: "sample", title: "A \"sample\" lesson", level: nil, minutes: nil, body: "", task: "Write f.", starter: "", solution: "",
               checks: checks, hints: [], explanation: "", revision: nil)
    }

    func testTheProjectCarriesTheCheckerAndOneTestPerCheck() throws {
        let checks = [
            LessonCheck(name: "returns 1", code: "assert f() == 1, f()"),
            LessonCheck(name: "returns 1", code: "assert f() != 2"),
            LessonCheck(name: "prints it's done", code: "assert \"it's done\" in _stdout\nassert '''x''' != \"\"\"y\"\"\""),
            LessonCheck(name: "", code: "x = 1\\\n    + 1\nassert x == 2"),
        ]
        let files = LessonExport.files(lesson: lesson(checks: checks), code: "def f():\n    return 1\n", checker: "def run_check(): pass\n")
        XCTAssertEqual(Set(files.keys), ["solution.py", "test_solution.py", "conftest.py", "lesson_checks.py", "README.md", ".gitignore"])
        XCTAssertEqual(files["solution.py"], "def f():\n    return 1\n", "the learner's code is kept as it is")
        XCTAssertTrue(files["lesson_checks.py"]?.hasSuffix("def run_check(): pass\n") == true)
        let tests = try XCTUnwrap(files["test_solution.py"])
        XCTAssertTrue(tests.contains("def test_1_returns_1(solution):\n    run_check(r'''\nassert f() == 1, f()\n''', solution, 'returns 1')"), tests)
        XCTAssertTrue(tests.contains("def test_2_returns_1(solution):"), "names stay unique and in order")
        XCTAssertTrue(tests.contains("def test_3_prints_it_s_done(solution):\n    run_check('assert \"it\\'s done\" in _stdout\\nassert \\'\\'\\'x\\'\\'\\' != \"\"\"y\"\"\"', solution, 'prints it\\'s done')"), tests)
        XCTAssertTrue(tests.contains("def test_4(solution):\n    run_check(r'''\nx = 1\\\n    + 1\nassert x == 2\n''', solution, '')"), tests)
        XCTAssertFalse(tests.contains("from solution import"), "checks run in the solution's own namespace")
        XCTAssertTrue(files["conftest.py"]?.contains("scope=\"session\"") == true, "solution.py runs once per test run")
    }

    func testCheckerComesWithTheApp() throws {
        let checker = try XCTUnwrap(LessonExport.bundledChecker)
        XCTAssertTrue(checker.contains("def run_solution(path, module):"))
        XCTAssertTrue(checker.contains("def run_check(code, namespace, name=None):"))
    }
}
