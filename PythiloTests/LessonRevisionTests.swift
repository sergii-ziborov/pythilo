import XCTest
@testable import Pythilo

/// Learners' lesson code and passes across lesson revisions: drafts written for an earlier
/// revision are moved aside, never lost, and passes of an earlier version still count.
final class LessonRevisionTests: XCTestCase {
    private var root: URL!
    private var store: LessonDraftStore!
    private var suite: String!
    private var defaults: UserDefaults!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appending(path: "lesson-drafts-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        store = LessonDraftStore(root: root)
        suite = "lesson-revisions-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
        defaults.removePersistentDomain(forName: suite)
    }

    private func lesson(_ id: String = "loops", revision: Int? = nil, starter: String = "# Write your loop here.\n") throws -> Lesson {
        var object: [String: Any] = [
            "id": id, "title": "Loops", "body": "# Loops", "task": "Print 1 to 3.", "starter": starter,
            "solution": "for n in range(1, 4):\n    print(n)\n", "checks": [["name": "prints", "code": "assert True"]], "hints": [], "explanation": "",
        ]
        if let revision { object["revision"] = revision }
        return try JSONDecoder().decode(Lesson.self, from: JSONSerialization.data(withJSONObject: object))
    }

    /// A draft as an install from before revisions left it: solution.py and nothing else.
    private func writeOldDraft(_ code: String, lessonID: String = "loops") throws {
        let folder = root.appending(path: lessonID)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try code.write(to: folder.appending(path: "solution.py"), atomically: true, encoding: .utf8)
    }

    private func files(_ lessonID: String = "loops") throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: root.appending(path: lessonID).path).sorted()
    }

    private let oldCode = "for n in [1, 2, 3]:\n    print(n)\n"

    func testEmptyDraftAndStaleWriterKeepBothVersions() throws {
        let earlier = try lesson()
        let current = try lesson(revision: 2)
        XCTAssertTrue(store.save("", for: current))
        XCTAssertEqual(store.open(current).code, "")
        XCTAssertNil(store.open(earlier).code)
        XCTAssertFalse(store.save(oldCode, for: earlier))
        XCTAssertEqual(store.open(current).code, "")
        XCTAssertEqual(store.recordedRevision("loops"), 2)
        XCTAssertEqual(store.keptDrafts("loops").map(\.code), [oldCode])
    }

    // MARK: Drafts

    func testLessonWithoutRevisionIsRevisionOne() throws {
        XCTAssertEqual(try lesson().currentRevision, 1)
        XCTAssertEqual(try lesson(revision: 2).currentRevision, 2)
    }

    func testOldDraftWithoutRecordOpensAsRevisionOne() throws {
        try writeOldDraft(oldCode)
        let current = try lesson()
        XCTAssertEqual(store.recordedRevision("loops"), 1)
        let opened = store.open(current)
        XCTAssertEqual(opened.code, oldCode)
        XCTAssertEqual(opened.migration, .none)
        XCTAssertTrue(store.keptDrafts("loops").isEmpty)
        // Saving records the revision beside it and changes nothing else.
        XCTAssertTrue(store.save(oldCode + "# more\n", for: current))
        XCTAssertEqual(try files(), ["solution.py", "solution.revision"])
        XCTAssertEqual(store.recordedRevision("loops"), 1)
    }

    func testNewerRevisionKeepsOldDraftAndStartsFromTheNewStarter() throws {
        try writeOldDraft(oldCode)
        let changed = try lesson(revision: 2)
        let opened = store.open(changed)
        XCTAssertNil(opened.code, "The new task starts from its starter, not the old code")
        guard case .moved(let kept) = opened.migration else { return XCTFail("Expected the old draft to be moved aside, got \(opened.migration)") }
        XCTAssertEqual(kept.revision, 1)
        XCTAssertEqual(kept.code, oldCode)
        XCTAssertEqual(kept.url.lastPathComponent, "solution.r1.py")
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.draftURL("loops").path))
        XCTAssertEqual(store.recordedRevision("loops"), 2)
        XCTAssertEqual(store.keptDrafts("loops").map(\.code), [oldCode])
    }

    func testReopeningAfterTheMoveDoesNotRepeatItOrLoseEitherVersion() throws {
        try writeOldDraft(oldCode)
        let changed = try lesson(revision: 2)
        _ = store.open(changed)
        // Opened again before any typing: nothing moves twice.
        XCTAssertEqual(store.open(changed).migration, .none)
        // The editor saves the new starter, then the learner's new code.
        XCTAssertTrue(store.save(changed.starter, for: changed))
        let newCode = "for n in range(1, 4):\n    print(n)\n"
        XCTAssertTrue(store.save(newCode, for: changed))
        for _ in 0..<3 {
            let opened = store.open(changed)
            XCTAssertEqual(opened.code, newCode)
            XCTAssertEqual(opened.migration, .none)
        }
        XCTAssertEqual(store.keptDrafts("loops").map(\.code), [oldCode])
        XCTAssertEqual(try files(), ["solution.py", "solution.r1.py", "solution.revision"])
    }

    func testSavingBeforeOpeningStillMovesTheOldDraftFirst() throws {
        try writeOldDraft(oldCode)
        let changed = try lesson(revision: 2)
        XCTAssertTrue(store.save("print('new')\n", for: changed))
        XCTAssertEqual(store.keptDrafts("loops").map(\.code), [oldCode])
        XCTAssertEqual(try String(contentsOf: store.draftURL("loops"), encoding: .utf8), "print('new')\n")
        XCTAssertEqual(store.recordedRevision("loops"), 2)
    }

    func testDraftThatIsTheNewStarterIsNotKept() throws {
        let changed = try lesson(revision: 2)
        try writeOldDraft(changed.starter)
        let opened = store.open(changed)
        XCTAssertEqual(opened.code, changed.starter)
        XCTAssertEqual(opened.migration, .none)
        XCTAssertTrue(store.keptDrafts("loops").isEmpty)
        XCTAssertEqual(store.recordedRevision("loops"), 2)
    }

    func testMoveInterruptedAfterCopyingFinishesWithoutDuplicates() throws {
        try writeOldDraft(oldCode)
        try oldCode.write(to: root.appending(path: "loops/solution.r1.py"), atomically: true, encoding: .utf8)
        let opened = store.open(try lesson(revision: 2))
        guard case .moved(let kept) = opened.migration else { return XCTFail("Expected a move, got \(opened.migration)") }
        XCTAssertEqual(kept.url.lastPathComponent, "solution.r1.py")
        XCTAssertEqual(try files(), ["solution.r1.py", "solution.revision"])
    }

    func testDifferentCodeForTheSameRevisionIsKeptBesideNotOver() throws {
        try writeOldDraft(oldCode)
        try "print('kept before')\n".write(to: root.appending(path: "loops/solution.r1.py"), atomically: true, encoding: .utf8)
        let opened = store.open(try lesson(revision: 2))
        guard case .moved(let kept) = opened.migration else { return XCTFail("Expected a move, got \(opened.migration)") }
        XCTAssertEqual(kept.url.lastPathComponent, "solution.r1.2.py")
        XCTAssertEqual(store.keptDrafts("loops").map(\.code), ["print('kept before')\n", oldCode])
    }

    func testLaterRevisionsKeepEachEarlierDraft() throws {
        try writeOldDraft(oldCode)
        let second = try lesson(revision: 2)
        _ = store.open(second)
        XCTAssertTrue(store.save("print('second')\n", for: second))
        let third = try lesson(revision: 3, starter: "# Third\n")
        guard case .moved(let kept) = store.open(third).migration else { return XCTFail("Expected a move") }
        XCTAssertEqual(kept.revision, 2)
        XCTAssertEqual(store.keptDrafts("loops").map(\.revision), [1, 2])
        XCTAssertEqual(store.keptDrafts("loops").map(\.code), [oldCode, "print('second')\n"])
    }

    func testKeepingCodeReplacedInTheEditor() throws {
        let first = try store.keep("print('a')\n", lessonID: "loops", revision: 2)
        let same = try store.keep("print('a')\n", lessonID: "loops", revision: 2)
        let other = try store.keep("print('b')\n", lessonID: "loops", revision: 2)
        XCTAssertEqual(first.url, same.url)
        XCTAssertEqual(other.url.lastPathComponent, "solution.r2.2.py")
        XCTAssertEqual(store.keptDrafts("loops").map(\.code), ["print('a')\n", "print('b')\n"])
    }

    func testKeptNames() {
        XCTAssertEqual(LessonDraftStore.keptName("solution.r1.py")?.revision, 1)
        XCTAssertEqual(LessonDraftStore.keptName("solution.r2.3.py")?.copy, 3)
        XCTAssertNil(LessonDraftStore.keptName("solution.py"))
        XCTAssertNil(LessonDraftStore.keptName("solution.revision"))
        XCTAssertNil(LessonDraftStore.keptName("example.py"))
        XCTAssertNil(LessonDraftStore.keptName("solution.rx.py"))
    }

    // MARK: Completions

    func testPassBeforeRevisionsCountsAsPassedAtRevisionOne() throws {
        defaults.set(["loops", "lists"], forKey: LessonCompletions.lessonsKey)
        let completions = LessonCompletions(defaults: defaults)
        XCTAssertEqual(completions.passedRevision("loops"), 1)
        XCTAssertNil(completions.passedRevision("dicts"))
        XCTAssertFalse(completions.passedEarlierVersion(try lesson()))
        XCTAssertTrue(completions.passedEarlierVersion(try lesson(revision: 2)))
        // Still counted as passed.
        XCTAssertEqual(completions.lessons, ["loops", "lists"])
    }

    func testPassingTheNewVersionUpdatesTheRecordAndKeepsTheRest() throws {
        defaults.set(["loops", "lists"], forKey: LessonCompletions.lessonsKey)
        let completions = LessonCompletions(defaults: defaults)
        let changed = try lesson(revision: 2)
        completions.record(changed)
        XCTAssertEqual(completions.passedRevision("loops"), 2)
        XCTAssertFalse(completions.passedEarlierVersion(changed))
        XCTAssertEqual(completions.lessons, ["loops", "lists"])
        XCTAssertEqual(completions.passedRevision("lists"), 1)
        // Passing an older copy of the lesson never lowers the record.
        completions.record(try lesson())
        XCTAssertEqual(completions.passedRevision("loops"), 2)
    }

    func testFirstPassIsRecordedWithItsRevision() throws {
        let completions = LessonCompletions(defaults: defaults)
        completions.record(try lesson("dicts", revision: 3))
        XCTAssertEqual(completions.lessons, ["dicts"])
        XCTAssertEqual(completions.passedRevision("dicts"), 3)
        XCTAssertEqual(defaults.stringArray(forKey: LessonCompletions.lessonsKey), ["dicts"])
    }
}
