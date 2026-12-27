import XCTest
@testable import Pythilo

/// Run the exact main.py a person gets from Create project, with the same
/// arguments and output mode as the interactive Labs preview.
@MainActor
final class AutomationShortcutTests: XCTestCase {
    private let examples = AutomationExample.textProjects + AutomationExample.dataProjects

    override func setUp() async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(30))
        while RunSession.shared.phase != .idle {
            guard ContinuousClock.now < deadline else { throw ScriptBridgeError("Python is busy.") }
            try await Task.sleep(for: .milliseconds(20))
        }
    }

    private func output(_ id: String, input: String? = nil, file: String? = nil) async throws -> String {
        let example = try XCTUnwrap(examples.first { $0.id == id })
        guard case let .custom(sample, _, filename) = example.preview else {
            throw ScriptBridgeError("No preview for \(id).")
        }
        XCTAssertEqual(filename, file, id)
        XCTAssertEqual(example.template.files["main.py"], example.source + "\n")
        let result = try await example.runPreview(input: input ?? sample)
        switch result {
        case .text(let value):
            XCTAssertNil(file, id)
            return value
        case .file(let data, let name, _):
            XCTAssertEqual(name, file, id)
            return try XCTUnwrap(String(data: data, encoding: .utf8))
        }
    }

    func testTextAndLinkExamples() async throws {
        let url = try await output("ios-clean-link")
        XCTAssertEqual(url, "https://example.org/search?q=red%20shoes&size=8#results")
        let links = try await output("ios-extract-links")
        XCTAssertEqual(links, "https://example.org/start\nhttps://example.org/map")
        let time = try await output("ios-reading-time")
        XCTAssertEqual(time, "14 words\nReading · 0m 04s\nSpeaking · 0m 06s")
        let note = try await output("ios-markdown-note", file: "note.md")
        XCTAssertEqual(note, "# Friday planning\n\n- Launch on Monday\n- [ ] Send the agenda\n- [ ] Confirm the room\n")
    }

    func testDataExamples() async throws {
        let table = try await output("ios-json-csv", file: "records.csv")
        XCTAssertEqual(table, "item,count,unit\r\nTea,2,\r\nRice,1,kg\r\n")
        let report = try await output("ios-spending")
        XCTAssertEqual(report, "Lunch · 20.00\nTrain · 4.20\nCoffee · 3.60\n\nTotal · 27.80")
        let shares = try await output("ios-split-bill")
        XCTAssertEqual(shares, "2 people pay 29.17\n1 person pays 29.16\nTotal · 87.50")
        let calendar = try await output("ios-calendar", file: "event.ics")
        XCTAssertTrue(calendar.hasPrefix("BEGIN:VCALENDAR\r\nVERSION:2.0\r\n"))
        XCTAssertTrue(calendar.contains("T153000\r\nDTEND:"))
        XCTAssertTrue(calendar.hasSuffix("T161500\r\nSUMMARY:Design review\r\nEND:VEVENT\r\nEND:VCALENDAR\r\n"))
    }

    func testUserInputPreservesLinksAndEscapesFileContents() async throws {
        let signed = "https://example.org/file?q=x%2By&utm_medium=test&X-Amz-Signature=abc"
        let untouched = try await output("ios-clean-link", input: signed)
        XCTAssertEqual(untouched, signed)
        let query = try await output("ios-clean-link", input: "https://example.org/?x=&UTM_Source=test&x=A+B#здесь")
        XCTAssertEqual(query, "https://example.org/?x=&x=A+B#здесь")
        let records = #"[{"name":"Tea, green","text":"=1+2","price":-5}]"#
        let table = try await output("ios-json-csv", input: records, file: "records.csv")
        XCTAssertEqual(table, "name,text,price\r\n\"Tea, green\",'=1+2,-5\r\n")
        let event = try await output("ios-calendar", input: "2028-02-29 23:45\n30\nВстреча, чай; 東京", file: "event.ics")
        XCTAssertTrue(event.contains("DTSTART:20280229T234500\r\nDTEND:20280301T001500\r\nSUMMARY:Встреча\\, чай\\; 東京\r\n"))
    }

    func testInvalidInputDoesNotReportSuccessfulOutput() async throws {
        for (id, sample, filename) in [
            ("ios-split-bill", "10 / 0", nil as String?),
            ("ios-spending", "Lunch,NaN", nil),
            ("ios-json-csv", "[1,2]", "records.csv"),
            ("ios-calendar", "2027-02-29 12:00\n30\nMeeting", "event.ics"),
        ] {
            do {
                _ = try await output(id, input: sample, file: filename)
                XCTFail("Invalid input accepted by \(id)")
            } catch {
                XCTAssertTrue(error.localizedDescription.contains("ValueError"), "\(id) \(error)")
            }
        }
    }
}
