import XCTest
@testable import Pythilo

/// The links between lessons and Labs in labcode/lesson-links.json, the Lab code made from a
/// lesson's code, and the rules that keep Lab code and Lab results honest. No Python runs here;
/// LabsTests.testLessonCodeRunsInItsLabThroughTheLinks runs the code on the device.
@MainActor
final class LessonLabLinkTests: XCTestCase {
    func testEveryLabLessonHasALinkWithItsContract() throws {
        let lessons = Set(CourseLibrary.shared.courses.flatMap { $0.lessons.map(\.id) })
        var pairs = 0
        for lab in LabCatalog.all {
            for lesson in lab.lessons ?? [] {
                pairs += 1
                XCTAssertNotNil(LessonLabLinks.link(lesson: lesson, lab: lab.id), "\(lesson)@\(lab.id)")
            }
        }
        XCTAssertEqual(LessonLabLinks.all.count, pairs)
        XCTAssertEqual(Set(LessonLabLinks.all.map(\.id)).count, pairs, "ids are unique")
        for link in LessonLabLinks.all {
            XCTAssertEqual(link.id, "\(link.lesson)@\(link.lab)")
            XCTAssertTrue(lessons.contains(link.lesson), link.id)
            let lab = try XCTUnwrap(LabCatalog.lab(link.lab), link.id)
            XCTAssertTrue(lab.lessons?.contains(link.lesson) == true, link.id)
            if link.carriesCode {
                XCTAssertTrue(lab.variants.contains { $0.id == link.variant }, link.id)
            }
            if link.contract == .adapter {
                XCTAssertNotNil(link.lessonSide, link.id)
                XCTAssertNotNil(link.labSide, link.id)
                XCTAssertFalse(link.adapter?.isEmpty ?? true, link.id)
            }
        }
        XCTAssertEqual(LessonLabLinks.all.filter { $0.contract == .adapter }.map(\.id), ["topological-order@topological", "bellman-ford@bellmanford"])
        XCTAssertEqual(LessonLabLinks.link(lesson: "dependency-order", lab: "topological")?.contract, .same)
    }

    func testLabCodeHasOneFixedShape() throws {
        // The same text is expected by scripts/verify-lab-links.py and site/tests/lab-links.test.mjs.
        let adapter = try XCTUnwrap(LessonLabLinks.link(id: "bellman-ford@bellmanford"))
        XCTAssertEqual(LessonLabLinks.labCode(for: adapter, lessonTitle: "Title", code: "x = 1\n\n\n"),
                       "# From the lesson \"Title\".\n# Edits here stay in this Lab. Your lesson code does not change.\n\nx = 1\n\n\n"
                       + (adapter.adapter ?? []).joined(separator: "\n") + "\n")
        let same = try XCTUnwrap(LessonLabLinks.link(id: "dependency-order@topological"))
        XCTAssertEqual(LessonLabLinks.labCode(for: same, lessonTitle: "Costs $& more", code: "x = 1\n"),
                       "# From the lesson \"Costs $& more\".\n# Edits here stay in this Lab. Your lesson code does not change.\n\nx = 1\n")
        let code = LessonLabLinks.labCode(for: try XCTUnwrap(LessonLabLinks.link(id: "topological-order@topological")), lessonTitle: "T", code: "def build_order(needs):\n    return []\n")
        XCTAssertTrue(code.contains("def build_order(needs):\n    return []\n"), "the lesson's code is unchanged")
        XCTAssertTrue(code.contains("def task_order(graph):"), "the adapter is in the code the Lab runs")
    }

    func testTheRouteCarriesTheLessonCodeAndPlainIDsStillOpenLabs() throws {
        let link = try XCTUnwrap(LessonLabLinks.link(id: "topological-order@topological"))
        let code = "def build_order(needs):\n    return ['\u{1E}']\n"
        let parsed = LabHandoff.parse(LabHandoff(link: link, code: code).route)
        XCTAssertEqual(parsed.lab, "topological")
        XCTAssertEqual(parsed.handoff?.link, link)
        XCTAssertEqual(parsed.handoff?.code, code)

        XCTAssertEqual(LabHandoff.parse("topological").lab, "topological")
        XCTAssertNil(LabHandoff.parse("topological").handoff)
        XCTAssertNil(LabHandoff.parse("bellmanford\u{1E}topological-order@topological\u{1E}x").handoff, "a link for another Lab is ignored")
        let related = try XCTUnwrap(LessonLabLinks.all.first { $0.contract == .related })
        XCTAssertNil(LabHandoff.parse(LabHandoff(link: related, code: "x").route).handoff, "no code moves on a related link")
    }

    func testLessonCodeNeverSilentlyReplacesChangedLabCode() {
        let starter = "def f():\n    pass\n", incoming = "# lesson\n"
        XCTAssertFalse(LessonLabLinks.learnerChanged(saved: starter, starter: starter, incoming: incoming, received: nil))
        XCTAssertFalse(LessonLabLinks.learnerChanged(saved: incoming, starter: starter, incoming: incoming, received: nil))
        XCTAssertFalse(LessonLabLinks.learnerChanged(saved: "# earlier\n", starter: starter, incoming: incoming, received: "# earlier\n"))
        XCTAssertTrue(LessonLabLinks.learnerChanged(saved: "# mine\n", starter: starter, incoming: incoming, received: "# earlier\n"))
        XCTAssertTrue(LessonLabLinks.learnerChanged(saved: "# mine\n", starter: starter, incoming: incoming, received: nil))
    }

    func testAResultIsMarkedStaleOnceItsCodeChanges() {
        var runs = LabRunSources()
        XCTAssertFalse(runs.isStale(.trace, current: "a"), "no result yet")
        runs.sent(.trace, "a", job: "1")
        runs.arrived(.trace)
        XCTAssertFalse(runs.isStale(.trace, current: "a"))
        XCTAssertTrue(runs.isStale(.trace, current: "a2"))
        XCTAssertFalse(runs.isStale(.scale, current: "a2"), "each kind of result keeps its own code")
        runs.sent(.trace, "b", job: nil)
        runs.arrived(.trace)
        XCTAssertTrue(runs.isStale(.trace, current: "b"), "a job that did not start does not move the result")
        runs.sent(.trace, "b", job: "2")
        runs.arrived(.trace)
        XCTAssertFalse(runs.isStale(.trace, current: "b"))
    }
}
