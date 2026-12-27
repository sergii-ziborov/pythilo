import XCTest
@testable import Pythilo

@MainActor final class ProjectDependencyTests: XCTestCase {
    func testWorkspaceRefreshesRequirementsEvenWhenRunIsBlocked() throws {
        let root = ProjectStore.shared.root.appending(path: "pack-check-" + UUID().uuidString)
        let fm = FileManager.default
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let project = Project(url: root)
        let script = root.appending(path: "main.py")
        try "".write(to: script, atomically: true, encoding: .utf8)
        let model = WorkspaceModel(project: project)
        XCTAssertEqual(model.requiredPacks, [])
        // Keep the run blocked even on a simulator with every pack installed.
        try Data(#"["test-unavailable"]"#.utf8).write(to: root.appending(path: "pythilo-packages.json"))
        try "import django".write(to: script, atomically: true, encoding: .utf8)
        let job: [String: Any] = ["kind": "script", "root": root.path, "path": script.path]
        XCTAssertNil(model.session.submit(job, label: "main.py"))
        XCTAssertEqual(model.requiredPacks, ["runtime-web", "test-unavailable"])
        let django = root.appending(path: ".pythilo/site-packages/django")
        try fm.createDirectory(at: django, withIntermediateDirectories: true)
        try Data().write(to: django.appending(path: "__init__.py"))
        XCTAssertNil(model.session.submit(job, label: "main.py"))
        XCTAssertEqual(model.requiredPacks, ["test-unavailable"])
    }

    func testLocalDjangoSatisfiesItsImportWithoutDisablingOtherPackChecks() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let django = root.appending(path: ".pythilo/site-packages/django")
        let fm = FileManager.default
        try fm.createDirectory(at: django, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let project = Project(url: root)
        let script = root.appending(path: "main.py")
        try "import django".write(to: script, atomically: true, encoding: .utf8)
        XCTAssertEqual(ProjectDependencies.refresh(project), ["runtime-web"])
        try "".write(to: django.appending(path: "__init__.py"), atomically: true, encoding: .utf8)
        XCTAssertEqual(ProjectDependencies.refresh(project), [])
        XCTAssertEqual(project.requiredPacks, ["runtime-web"])
        try "import django, flask".write(to: script, atomically: true, encoding: .utf8)
        XCTAssertEqual(ProjectDependencies.refresh(project), ["runtime-web"])
        try "import django".write(to: script, atomically: true, encoding: .utf8)
        try fm.removeItem(at: django)
        XCTAssertEqual(ProjectDependencies.refresh(project), ["runtime-web"])
    }

    func testExistingProjectsGainDependenciesWithoutChangingTheirCode() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = "import os, torch as t\nfrom pydantic import BaseModel\n"
        try source.write(to: root.appending(path: "main.py"), atomically: true, encoding: .utf8)
        let project = Project(url: root)
        XCTAssertEqual(ProjectDependencies.refresh(project), ["runtime-torch", "runtime-web"])
        XCTAssertEqual(project.requiredPacks, ["runtime-torch", "runtime-web"])
        XCTAssertEqual(try String(contentsOf: root.appending(path: "main.py"), encoding: .utf8), source)
        try "import numpy as np\n".write(to: root.appending(path: "later.py"), atomically: true, encoding: .utf8)
        XCTAssertEqual(ProjectDependencies.refresh(project), ["runtime-numpy", "runtime-torch", "runtime-web"])
    }

    func testLocalModulesAndDependencyFoldersAreNotExternalPackages() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: root.appending(path: "node_modules"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        for (file, code) in ["main.py": "import torch\n# import numpy\n", "torch.py": "value = 1\n", "node_modules/library.py": "import sympy\n"] {
            try code.write(to: root.appending(path: file), atomically: true, encoding: .utf8)
        }
        XCTAssertEqual(ProjectDependencies.refresh(Project(url: root)), [])
        XCTAssertEqual(ProjectTemplate.coreML.requiredPacks, ["runtime-numpy"])
    }
}
