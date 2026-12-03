import Foundation

/// A lesson kept as a project: the learner's solution, each of the lesson's
/// checks as a pytest test, and the lesson checker itself. pytest then gives
/// the verdict Check gives: solution.py runs once per test run with what it
/// prints kept in `_stdout`, and every check runs, in order, in the namespace
/// it made, with the same explanations when an assert fails.
enum LessonExport {
    /// The checker the lessons use, as the app carries it.
    static var bundledChecker: String? {
        try? String(contentsOf: Bundle.main.bundleURL.appending(path: "app/pythilo_runtime/lessons.py"), encoding: .utf8)
    }

    static func files(lesson: Lesson, code: String, checker: String) -> [String: String] {
        [
            "solution.py": code,
            "test_solution.py": tests(lesson),
            "conftest.py": conftest,
            "lesson_checks.py": "# Pythilo's lesson checker, copied here so pytest checks this project as Check does.\n" + checker,
            "README.md": readme(lesson),
            ".gitignore": ".pythilo/\n__pycache__/\n.pytest_cache/\n",
        ]
    }

    static func tests(_ lesson: Lesson) -> String {
        var used: Set<String> = []
        let tests = lesson.checks.enumerated().map { index, check in
            var name = "test_\(index + 1)"
            let words = slug(check.name)
            if !words.isEmpty { name += "_" + words }
            while used.contains(name) { name += "_" }
            used.insert(name)
            return "def \(name)(solution):\n    run_check(\(pythonString(check.code)), solution, \(pythonString(check.name, singleLine: true)))\n"
        }
        let title = lesson.title.replacingOccurrences(of: "\"", with: "'").replacingOccurrences(of: "\\", with: "")
        return """
        \"\"\"Checks for the lesson "\(title)", one test per check, in the lesson's order.

        Run `pytest` in the Terminal. Each check runs as Check runs it in the
        lesson: in the namespace solution.py made, with what it printed in
        _stdout (see conftest.py).
        \"\"\"
        from lesson_checks import run_check


        \(tests.joined(separator: "\n\n"))
        """
    }

    static let conftest = """
    \"\"\"Runs solution.py once per test run, the way Check does in the lesson.

    What it prints is kept in _stdout, and each test runs its check in the
    namespace solution.py made. If solution.py raises, every test reports that
    error with its traceback in solution.py.
    \"\"\"
    import pathlib
    import sys
    import types

    import pytest

    import lesson_checks

    SOLUTION = pathlib.Path(__file__).with_name("solution.py")


    @pytest.fixture(scope="session")
    def solution():
        module = types.ModuleType("solution")
        sys.modules["solution"] = module
        printed, error = lesson_checks.run_solution(str(SOLUTION), module)
        print(printed, end="")
        if error is not None:
            raise error
        return module.__dict__

    """

    static func readme(_ lesson: Lesson) -> String {
        """
        # \(lesson.title)

        \(lesson.task)

        - `solution.py` is your code. Run it on its own, or set breakpoints in it.
        - `test_solution.py` holds the lesson's checks, one test each. Run `pytest` in the Terminal.
        - `conftest.py` and `lesson_checks.py` run them as Check does in the lesson: `solution.py` runs once per test run, what it prints is kept in `_stdout`, and each check runs in its namespace, in order. `lesson_checks.py` is the lesson checker itself.

        """
    }

    /// Words of a check's name, fit for a test function's name.
    static func slug(_ text: String) -> String {
        let lowered = text.lowercased().map { $0.isASCII && ($0.isLetter || $0.isNumber) ? $0 : "_" }
        let joined = String(lowered).split(separator: "_").joined(separator: "_")
        return String(joined.prefix(40)).trimmingCharacters(in: CharacterSet(charactersIn: "_"))
    }

    /// Python source for a string holding `text` exactly. Check code is kept
    /// readable in a raw triple-quoted string when it can be.
    static func pythonString(_ text: String, singleLine: Bool = false) -> String {
        if !singleLine {
            for quote in ["'''", "\"\"\""] where !text.contains(quote) && !text.contains("\r") {
                return "r\(quote)\n\(text)\n\(quote)"
            }
        }
        var escaped = ""
        for character in text.unicodeScalars {
            switch character {
            case "\\": escaped += "\\\\"
            case "'": escaped += "\\'"
            case "\n": escaped += "\\n"
            case "\r": escaped += "\\r"
            case "\t": escaped += "\\t"
            default:
                if character.value < 0x20 || character.value == 0x7F {
                    escaped += String(format: "\\x%02x", character.value)
                } else {
                    escaped.unicodeScalars.append(character)
                }
            }
        }
        return "'\(escaped)'"
    }
}
