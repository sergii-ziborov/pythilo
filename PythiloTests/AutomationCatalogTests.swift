import XCTest
import UIKit
@testable import Pythilo

@MainActor final class AutomationCatalogTests: XCTestCase {
    func testAllExamplesAreAvailableOnceAndCreateIndependentProjects() throws {
        let examples = AutomationExample.all
        XCTAssertEqual(examples.count, 26)
        XCTAssertEqual(examples.filter { $0.preview != nil }.count, 15)
        XCTAssertEqual(Set(examples.map(\.id)).count, examples.count)
        XCTAssertEqual(Set(examples.map(\.title)).count, examples.count)
        XCTAssertEqual(AutomationCategory.picks.projects.count, 6)
        XCTAssertTrue(AutomationCategory.picks.projects.allSatisfy { examples.contains($0) })
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = ProjectStore(root: root)
        for example in examples {
            XCTAssertNotNil(UIImage(systemName: example.icon), example.icon)
            XCTAssertEqual(AutomationExample.matching(example.title), example)
            XCTAssertTrue(example.matches(example.title))
            XCTAssertTrue(ScriptLink.validName(example.id))
            XCTAssertFalse(example.steps.isEmpty)
            let project = try store.create(name: example.id, template: example.template)
            XCTAssertEqual(try String(contentsOf: project.url.appending(path: "main.py"), encoding: .utf8),
                           example.source + "\n", example.id)
            let readme = try String(contentsOf: project.url.appending(path: "README.md"), encoding: .utf8)
            XCTAssertTrue(readme.contains(example.title))
            XCTAssertTrue(ProjectDependencies.refresh(project).isEmpty, example.id)
        }
        let other = try store.create(name: "automation", template: ProjectTemplate.automation)
        XCTAssertEqual(other.name, "automation-2")
        XCTAssertEqual(store.projects.count, examples.count + 1)
    }

    func testSearchUsesAPIsFormatsAndTerms() {
        XCTAssertEqual(AutomationExample.matching("")?.id, "automation")
        XCTAssertEqual(AutomationExample.matching("Photo to text")?.id, "ios-ocr")
        XCTAssertEqual(AutomationExample.matching("OCR")?.id, "ios-ocr")
        XCTAssertEqual(AutomationExample.matching("GPS")?.id, "ios-pin")
        XCTAssertEqual(AutomationExample.matching("JSON csv")?.id, "ios-json-csv")
        XCTAssertEqual(AutomationExample.matching("ICS")?.id, "ios-calendar")
        XCTAssertTrue(AutomationExample.all.filter { $0.matches("QR") }.count >= 2)
        XCTAssertNil(AutomationExample.matching("no such project X999"))
    }

    func testPreviewsOnlyAcceptTheDeclaredInput() async throws {
        for (example, file) in [(AutomationExample.photo, nil as ShortcutRun.File?),
                                (.timer, nil), (.cleanText, .init(data: Data(), filename: "a.png", type: .png))] {
            do {
                _ = try await example.runPreview(input: "sample", photo: file)
                XCTFail("Accepted unexpected input for \(example.title)")
            } catch is ScriptBridgeError {}
        }
    }
}
