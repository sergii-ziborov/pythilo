import XCTest
@testable import Pythilo

/// Build tiny, valid wheels with the embedded standard library. Only the
/// explicit PyPI integration test needs a network. No course packs are needed.
@MainActor
final class PackageManagerTests: XCTestCase {
    private var session: RunSession { RunSession.shared }
    private var root: URL!

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory.appending(path: "pip-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try await wait { self.session.pythonVersion != nil && self.session.phase == .idle }
        try Self.fixtures.write(to: root.appending(path: "fixtures.py"), atomically: true, encoding: .utf8)
        try await shell("python fixtures.py")
    }

    override func tearDown() async throws {
        if let root { try? FileManager.default.removeItem(at: root) }
    }

    private func wait(_ ready: @MainActor () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(120)
        while !ready() {
            guard Date() < deadline else {
                session.stop()
                XCTFail("Timed out waiting for Python. \(session.output.map(\.text).joined())")
                throw CancellationError()
            }
            try await Task.sleep(for: .milliseconds(20))
        }
    }

    @discardableResult
    private func shell(_ line: String, succeeds: Bool = true, needsPyPI: Bool = false) async throws -> String {
        session.clearOutput()
        let id = try XCTUnwrap(session.submit([
            "kind": "shell", "root": root.path, "cwd": root.path, "line": line
        ], label: "pip test"))
        try await wait { self.session.phase == .idle && self.session.lastOutcome?.id == id }
        let output = session.output.map(\.text).joined()
        if needsPyPI, session.lastOutcome?.status == "failed",
           ["Temporary failure in name resolution", "Network is unreachable", "nodename nor servname provided"]
            .contains(where: { output.contains($0) }) {
            throw XCTSkip("PyPI is unreachable. \(output)")
        }
        XCTAssertEqual(session.lastOutcome?.status, succeeds ? "finished" : "failed", "\(line)\n\(output)")
        XCTAssertFalse(output.contains("Traceback (most recent call last)"), output)
        return output
    }

    func testInstallAndImportWithDependenciesFromPyPI() async throws {
        try await shell("pip install --retries 1 --timeout 10 markdown-it-py==4.0.0", needsPyPI: true)
        let output = try await shell("python -c 'from markdown_it import MarkdownIt; import mdurl; print(MarkdownIt().renderInline(\"**hello**\"))'")
        XCTAssertTrue(output.contains("<strong>hello</strong>"), output)
        let freeze = try await shell("python -m pip freeze")
        XCTAssertTrue(freeze.contains("mdurl=="), freeze)
        try await shell("pip check")
        try await shell("pip uninstall -y markdown-it-py mdurl")
        let after = try await shell("pip list --format=json")
        XCTAssertFalse(after.contains("mdurl"), after)
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appending(path: ".pythilo/site-packages/bin/markdown-it").path))
    }

    func testRequirementsDependencyReuseUpgradeAndRemoval() async throws {
        let first = try await shell("python3 -m pip install --no-index -f . -r requirements.txt && python -c 'from piptest import main, keep; print(main.answer, keep.value)'")
        XCTAssertTrue(first.contains("42 kept"), first)
        // The wheel is no longer available. The resolver must see both the
        // installed dependency and the app's own pip without reinstalling either.
        try await shell("rm piptest_keep-1.0-py3-none-any.whl && pip3 install --no-index piptest-main")
        try await shell("pip install --no-index -U piptest_main-2.0-py3-none-any.whl")
        let freeze = try await shell("pip freeze")
        XCTAssertTrue(freeze.contains("piptest-main==2.0"), freeze)
        XCTAssertFalse(freeze.contains("piptest-main==1.0"), freeze)
        let shown = try await shell("pip show -f piptest.main")
        XCTAssertTrue(shown.contains("Version: 2.0"), shown)
        XCTAssertTrue(shown.contains("piptest/main.py"), shown)
        try await shell("pip check")
        try await shell("pip uninstall -y -r remove.txt && python -c 'from piptest import keep; assert keep.value == \"kept\"'")
        let site = root.appending(path: ".pythilo/site-packages")
        XCTAssertFalse(FileManager.default.fileExists(atPath: site.appending(path: "piptest/main.py").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: site.appending(path: "piptest/obsolete.py").path))
        let data = try Data(contentsOf: root.appending(path: ".pythilo/environment.json"))
        let manifest = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(manifest["packages"] as? [String: String], ["piptest-keep": "1.0"])
    }

    func testFailedInstallsDryRunAndInvalidOptionsPreserveProject() async throws {
        try await shell("pip install --no-index -f . -r requirements.txt")
        let manifest = root.appending(path: ".pythilo/environment.json")
        let previous = try Data(contentsOf: manifest)
        try await shell("pip install --no-index --dry-run piptest_main-2.0-py3-none-any.whl")
        for options in ["--target=elsewhere", "-telsewhere", "--prefix=elsewhere", "--root=elsewhere",
                        "--no-binary=:all:", "piptest-absent"] {
            try await shell("pip install --no-index \(options) piptest_main-2.0-py3-none-any.whl", succeeds: false)
        }
        try await shell("pip install --no-index -r source.txt", succeeds: false)
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appending(path: "elsewhere").path))
        XCTAssertEqual(try Data(contentsOf: manifest), previous)
        try await shell("python -c 'from piptest import main, obsolete; assert main.answer == 42'")
        try await shell("pip uninstall -y pip", succeeds: false)
        try await shell("pip --version")
    }

    func testProjectDestinationOverridesShellVariablesAndReportsMissingDependencies() async throws {
        try await shell("PYTHILO_PROJECT=elsewhere pip install --no-index --no-deps piptest_main-1.0-py3-none-any.whl")
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appending(path: "elsewhere").path))
        let check = try await shell("pip check", succeeds: false)
        XCTAssertTrue(check.contains("piptest-keep"), check)
        try await shell("pip -q install --no-index piptest_keep-1.0-py3-none-any.whl && pip check")
        try await shell("pip download --no-index -f . --no-deps piptest-main==1.0 -d wheels")
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.appending(path: "wheels/piptest_main-1.0-py3-none-any.whl").path))
    }

    func testFailedManifestWriteRestoresOldVersionAndFiles() async throws {
        try await shell("pip install --no-index -f . -r requirements.txt")
        // Fail only the final publication step, after files have been moved.
        let manifest = root.appending(path: ".pythilo/environment.json")
        try FileManager.default.moveItem(at: manifest, to: root.appending(path: "original.json"))
        try FileManager.default.createDirectory(at: manifest, withIntermediateDirectories: false)
        let output = try await shell("pip install --no-index piptest_main-2.0-py3-none-any.whl", succeeds: false)
        XCTAssertTrue(output.contains("rolled back"), output)
        XCTAssertFalse(output.contains("Successfully installed"), output)
        try await shell("python -c 'from piptest import main, obsolete; assert main.answer == 42'")
        let freeze = try await shell("pip freeze")
        XCTAssertTrue(freeze.contains("piptest-main==1.0"), freeze)
        XCTAssertFalse(freeze.contains("piptest-main==2.0"), freeze)
    }

    func testIndexPrefersPureWheelAndDirectNativeWheelsAreRejected() async throws {
        // The newer wheel matches the actual platform tag, but iOS cannot
        // load native code downloaded into the project.
        try await shell("pip install --no-cache-dir -r index.txt")
        try await shell("pip install --no-index -r native.txt", succeeds: false)
        try await shell("pip install --no-index piptest_mislabeled-1.0-py3-none-any.whl", succeeds: false)
        let freeze = try await shell("pip freeze")
        XCTAssertTrue(freeze.contains("piptest-choice==1.0"), freeze)
        XCTAssertFalse(freeze.contains("piptest-choice==2.0"), freeze)
        XCTAssertFalse(freeze.contains("piptest-mislabeled"), freeze)
    }

    func testUninstallCannotFollowRecordOutsideSiteOrRemoveSharedFiles() async throws {
        try await shell("pip install --no-index -f . -r requirements.txt")
        try await shell("python tamper.py")
        try await shell("pip uninstall -y piptest_main")
        for file in ["safe.txt", ".pythilo/site-packages/piptest/keep.py"] {
            XCTAssertTrue(FileManager.default.fileExists(atPath: root.appending(path: file).path), file)
        }
        try await shell("python -c 'from piptest import keep; assert keep.value == \"kept\"'")
    }

    private static let fixtures = #"""
    from pathlib import Path
    from pip._vendor.packaging.tags import sys_tags
    from zipfile import ZipFile

    def wheel(name, version, files, requires=(), tag='py3-none-any'):
        stem = name.replace('-', '_') + '-' + version
        info = stem + '.dist-info/'
        files[info + 'METADATA'] = (
            f'Metadata-Version: 2.1\nName: {name}\nVersion: {version}\n'
            + ''.join('Requires-Dist: ' + dep + '\n' for dep in requires)
        )
        files[info + 'WHEEL'] = f'Wheel-Version: 1.0\nRoot-Is-Purelib: true\nTag: {tag}\n'
        files[info + 'RECORD'] = ''.join(p + ',,\n' for p in [*files, info + 'RECORD'])
        wheel_path = Path(f'{stem}-{tag}.whl')
        with ZipFile(wheel_path, 'w') as archive:
            for path, text in files.items():
                archive.writestr(path, text)
        return wheel_path.resolve().as_uri()

    wheel('piptest-keep', '1.0', {'piptest/keep.py': 'value = "kept"\n'})
    deps = ('piptest-keep>=1', 'pip>=26')
    wheel('piptest-main', '1.0', {'piptest/main.py': 'answer = 42\n', 'piptest/obsolete.py': ''}, deps)
    wheel('piptest-main', '2.0', {'piptest/main.py': 'answer = 43\n'}, deps)
    pure = wheel('piptest-choice', '1.0', {'piptest/choice.py': 'value = 1'})
    native = wheel('piptest-choice', '2.0', {'piptest/choice.py': 'value = 2'}, tag=str(next(sys_tags())))
    wheel('piptest-mislabeled', '1.0', {'piptest/native.so': 'test fixture'})
    index = Path('simple').resolve()
    page = index / 'piptest-choice'
    page.mkdir(parents=True)
    (page / 'index.html').write_text(f'<a href="{pure}">pure</a><a href="{native}">native</a>')
    Path('index.txt').write_text(f'--index-url {index.as_uri()}\npiptest-choice\n')
    Path('native.txt').write_text(f'piptest-choice @ {native}\n')
    Path('requirements.txt').write_text('piptest-main==1.0\n')
    Path('remove.txt').write_text('piptest.main==2.0  # project only\n')
    Path('source.txt').write_text('./source\n')
    Path('source').mkdir()
    Path('source/setup.py').write_text('raise RuntimeError("unexpected build")')
    Path('tamper.py').write_text('''from pathlib import Path
    site = Path(".pythilo/site-packages")
    Path("safe.txt").write_text("preserve")
    (site / "linked").symlink_to(Path.cwd(), target_is_directory=True)
    with (site / "piptest_main-1.0.dist-info/RECORD").open("a") as f:
        f.write("../../safe.txt,,\\nlinked/safe.txt,,\\npiptest/keep.py,,\\n")
    ''')
    """#
}
