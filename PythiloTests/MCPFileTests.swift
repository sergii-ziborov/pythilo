import XCTest
@testable import Pythilo

@MainActor
final class MCPFileTests: XCTestCase {
    private var folder: URL!
    private var root: URL!

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appending(path: "pythilo-mcp-\(UUID().uuidString)")
        root = folder.appending(path: "shared")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: folder)
    }

    func testTextWritePreservesBinaryAndRejectsStaleRevision() throws {
        let bytes = Data([0xFF, 0xFE, 0x00, 0x10])
        for name in ["data.db", "image.png", "weights.pt", "invalid.py"] {
            let url = root.appending(path: name)
            try bytes.write(to: url)
            XCTAssertThrowsError(try MCPTools.writeText("print(1)", at: name, in: root, expectedRevision: nil))
            XCTAssertEqual(try Data(contentsOf: url), bytes)
        }

        let path = "nested/main.py"
        let revision = try MCPTools.writeText("print(1)\n", at: path, in: root, expectedRevision: nil)
        XCTAssertEqual(try MCPTools.readText(at: path, in: root).revision, revision)
        XCTAssertThrowsError(try MCPTools.writeText("print(2)\n", at: path, in: root, expectedRevision: "stale"))
        XCTAssertEqual(try MCPTools.readText(at: path, in: root).text, "print(1)\n")
        XCTAssertNotEqual(try MCPTools.writeText("print(2)\n", at: path, in: root, expectedRevision: revision), revision)
    }

    func testLinkedFilesAndParentsAreOutsideTheFileTools() throws {
        let outside = folder.appending(path: "outside")
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        let target = outside.appending(path: "sample.py")
        try Data("original".utf8).write(to: target)
        try FileManager.default.createSymbolicLink(at: root.appending(path: "dir"), withDestinationURL: outside)
        try FileManager.default.createSymbolicLink(at: root.appending(path: "linked.py"), withDestinationURL: target)
        try FileManager.default.createSymbolicLink(at: root.appending(path: "dangling.py"), withDestinationURL: outside.appending(path: "missing.py"))

        for path in ["dir/sample.py", "linked.py", "dangling.py"] {
            XCTAssertThrowsError(try MCPTools.readText(at: path, in: root))
            XCTAssertThrowsError(try MCPTools.safePath(path, root: root))
            XCTAssertThrowsError(try MCPTools.writeText("changed", at: path, in: root, expectedRevision: nil))
        }
        XCTAssertThrowsError(try MCPTools.safePath("dir/new.py", root: root, allowMissing: true))
        XCTAssertThrowsError(try MCPTools.writeText("new", at: "dir/new.py", in: root, expectedRevision: nil))
        XCTAssertEqual(MCPTools.listFiles(in: root), [])
        XCTAssertEqual(try Data(contentsOf: target), Data("original".utf8))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: outside.path), ["sample.py"])
    }
}
