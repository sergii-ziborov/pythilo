import AppIntents
import XCTest
@testable import Pythilo

@MainActor
final class ScriptAutomationTests: XCTestCase {
    private let session = RunSession.shared
    private var project: Project!
    private var root: URL { ProjectStore.shared.root }

    override func setUp() async throws {
        let name = "Test + #' 🐍 \(UUID().uuidString)"
        project = try ProjectStore.shared.create(name: name, template: .blank)
        try await waitUntilIdle()
    }

    override func tearDown() async throws {
        if session.isBusy { session.stop() }
        try await waitUntilIdle()
        if let project { try ProjectStore.shared.delete(project) }
    }

    private func waitUntilIdle() async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(30))
        while session.phase != .idle {
            guard ContinuousClock.now < deadline else { throw ScriptBridgeError("The interpreter did not return to idle.") }
            try await Task.sleep(for: .milliseconds(20))
        }
    }

    private func write(_ source: String, path: String = "main.py") throws {
        let file = project.url.appending(path: path)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try source.write(to: file, atomically: true, encoding: .utf8)
    }

    private var link: ScriptLink { ScriptLink(project: project.name, script: "main.py") }

    func testLinkRoundTripAndExistingShareRoutes() throws {
        let path = "my folder/привет.py"
        try write("print('ok')", path: path)
        for run in [true, false] {
            let link = ScriptLink(project: project.name, script: path, arguments: ["one two", "a&b=+?#", "", "שלום"], run: run)
            XCTAssertEqual(try ScriptLink.parse(link.url), link)
            XCTAssertEqual(try link.resolve(in: root).id, project.id)
        }
        for other in ["pythilo://playground#code=abc", "pythilo://join?room=a", "https://run?project=test"] {
            XCTAssertNil(try ScriptLink.parse(XCTUnwrap(URL(string: other))))
        }
        for invalid in ["pythilo://run", "pythilo://open?project=a&project=b", "pythilo://run?exec=print(1)",
                        "pythilo://run?project=a&code=x", "pythilo://run?project=a&script=b.py&script=c.py"] {
            XCTAssertThrowsError(try ScriptLink.parse(XCTUnwrap(URL(string: invalid))))
        }
    }

    func testRejectsTraversalSymlinksHiddenFilesAndDirectories() throws {
        let fm = FileManager.default
        try fm.createSymbolicLink(at: project.url.appending(path: "alias.py"), withDestinationURL: project.url.appending(path: "main.py"))
        try fm.createSymbolicLink(at: project.url.appending(path: "other"), withDestinationURL: project.url)
        try fm.createDirectory(at: project.url.appending(path: "folder.py"), withIntermediateDirectories: false)
        try write("", path: ".pythilo/hide.py")
        for path in ["../main.py", "alias.py", "/main.py", "folder.py", "other/main.py", ".pythilo/hide.py",
                     "./main.py", "main.py/../main.py", "missing.py", "main.py\u{0}.py"] {
            XCTAssertThrowsError(try ScriptLink(project: project.name, script: path).resolve(in: root), path)
        }
        XCTAssertThrowsError(try ScriptLink(project: "../\(project.name)", script: "main.py").resolve(in: root))
    }

    func testShortcutFollowsRenameButDoesNotRunAnotherProjectByName() async throws {
        let before = try ShortcutProject(project)
        let store = ProjectStore.shared
        let next = "Renamed-\(UUID().uuidString)"
        try store.rename(project, to: next)
        project = try XCTUnwrap(store.projects.first { $0.name == next })
        let replacement = try store.create(name: before.name, template: .blank)
        defer { try? store.delete(replacement) }
        let matches = try await ShortcutProject.defaultQuery.entities(for: [before.id])
        XCTAssertEqual(matches.map(\.name), [next])
        XCTAssertNotEqual(try replacement.automationID(), before.id)
    }

    func testTextActionRunsSavedScriptPassesArgumentsAndPreservesEditorOutput() async throws {
        let label = session.runLabel
        let previous = session.output
        let outcome = session.lastOutcome
        try write(#"""
        import sys, shortcuts, console, clipboard
        assert shortcuts.is_running_shortcut() and console.is_in_background()
        assert sys.argv[1:] == ['one two', '', '你好', '$(echo nope)']
        for operation in (clipboard.get, lambda: shortcuts.open_url('https://example.org')):
            try: operation()
            except RuntimeError: pass
            else: raise AssertionError('interactive access during a shortcut')
        print('trace', file=sys.stderr)
        print(' + '.join(sys.argv[1:]))
        """#)
        let action = RunPythiloScript()
        action.project = try ShortcutProject(project)
        action.script = "main.py"
        action.arguments = ["one two", "", "你好", "$(echo nope)"]
        let result = try await action.perform()
        XCTAssertEqual(result.value, "one two +  + 你好 + $(echo nope)\n")
        XCTAssertEqual(session.output, previous)
        XCTAssertEqual(session.runLabel, label)
        XCTAssertEqual(session.lastOutcome, outcome)
        XCTAssertNil(session.scriptBridge)
    }

    func testFileActionUsesSeparateTemporaryCopiesAndReturnsBinaryResults() async throws {
        try write(#"""
        import sys, shortcuts
        from pathlib import Path
        one, two = map(Path, sys.argv[1:])
        assert one.name == two.name == 'same.txt'
        assert one.is_absolute() and one.read_bytes() == b'first' and two.read_bytes() == b'second'
        Path('path.txt').write_text(str(one))
        shortcuts.set_output_files([{'path': two}, {'filename': 'data.bin', 'data': b'\x00\xff'}])
        """#)
        let action = RunPythiloScriptForFiles()
        action.project = try ShortcutProject(project)
        action.script = "main.py"
        action.files = ["first", "second"].map { IntentFile(data: Data($0.utf8), filename: "same.txt", type: .plainText) }
        let result = try await action.perform()
        let files = try XCTUnwrap(result.value)
        XCTAssertEqual(files.map(\.filename), ["same.txt", "data.bin"])
        XCTAssertEqual(files.map(\.data), [Data("second".utf8), Data([0, 255])])
        let temporary = try String(contentsOf: project.url.appending(path: "path.txt"), encoding: .utf8)
        XCTAssertFalse(FileManager.default.fileExists(atPath: temporary))
    }

    func testOversizedShortcutInputsDoNotStartPython() async throws {
        try write("from pathlib import Path; Path('started').touch()")
        let action = RunPythiloScript()
        action.project = try ShortcutProject(project)
        action.script = "main.py"
        let small = IntentFile(data: Data([1]), filename: "one.bin")
        let file = project.url.appending(path: "large.bin")
        try Data(count: ShortcutRun.fileLimit).write(to: file)
        for items in [Array(repeating: small, count: 33), [small, IntentFile(fileURL: file)]] {
            action.files = items
            do {
                _ = try await action.perform()
                XCTFail("Expected an input limit")
            } catch {
                XCTAssertTrue(error.localizedDescription.contains("8 MiB"), error.localizedDescription)
            }
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: project.url.appending(path: "started").path))
    }

    func testExcessOutputIsNeverReturnedAsEmptySuccess() async throws {
        try write("print('x' * 1_100_000)")
        do {
            _ = try await ShortcutRun(wantsFiles: false).execute(link, root: root)
            XCTFail("Expected an output limit")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("400 KB"), error.localizedDescription)
        }
    }

    func testResultIsolationErrorsAndNoBlockingInput() async throws {
        try write("import shortcuts; print('ignored'); shortcuts.set_output_text('explicit')")
        guard case let .text(value) = try await ShortcutRun(wantsFiles: false).execute(link, root: root) else { return XCTFail() }
        XCTAssertEqual(value, "explicit")
        try write("import sys; assert sys.stdin.readline() == ''; print('second')")
        guard case let .text(next) = try await ShortcutRun(wantsFiles: false).execute(link, root: root) else { return XCTFail() }
        XCTAssertEqual(next, "second\n")
        try write("raise ValueError('expected error')")
        do {
            _ = try await ShortcutRun(wantsFiles: false).execute(link, root: root)
            XCTFail("A failed script returned a successful result")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("expected error"), error.localizedDescription)
        }
        try write("import time; time.sleep(60)")
        do {
            _ = try await ShortcutRun(wantsFiles: false).execute(link, root: root, timeout: .milliseconds(250))
            XCTFail("Expected a timeout")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("time limit"))
        }
        try await waitUntilIdle()
        XCTAssertNil(session.scriptBridge)
    }

    func testPipStillWorksBeforeDownloadingOptionalRuntimePacks() async throws {
        try #"["runtime-not-installed-for-this-test"]"#.write(
            to: project.url.appending(path: "pythilo-packages.json"), atomically: true, encoding: .utf8)
        for line in ["pip --version", "python3 -m pip --version", "pip3 --version"] {
            let job: [String: Any] = ["kind": "shell", "line": line, "root": project.url.path]
            let id = try XCTUnwrap(session.submit(job, label: line))
            try await waitUntilIdle()
            XCTAssertEqual(session.lastOutcome?.id, id)
            XCTAssertEqual(session.lastOutcome?.code, 0)
        }
        for line in ["pip --version && python main.py", "python3 -m pipx", "pip3; python main.py"] {
            XCTAssertFalse(RunSession.isPackageCommand(["kind": "shell", "line": line]))
        }
    }

    func testPackageFormTreatsRequirementsAsDataAndNeverRedirects() async throws {
        let job: [String: Any] = [
            "kind": "pip", "root": project.url.path, "args": ["install"],
            "requirements": "--no-index pip>=26,<27"
        ]
        let id = try XCTUnwrap(session.submit(job, label: "Package form"))
        try await waitUntilIdle()
        XCTAssertEqual(session.lastOutcome?.id, id)
        XCTAssertEqual(session.lastOutcome?.code, 0, session.output.map(\.text).joined())
        XCTAssertFalse(FileManager.default.fileExists(atPath: project.url.appending(path: "=26,").path))
        var invalid = job
        invalid["requirements"] = "--no-index pip ; touch redirected"
        _ = try XCTUnwrap(session.submit(invalid, label: "Invalid input"))
        try await waitUntilIdle()
        XCTAssertNotEqual(session.lastOutcome?.code, 0)
        XCTAssertFalse(FileManager.default.fileExists(atPath: project.url.appending(path: "redirected").path))
    }

    #if targetEnvironment(simulator)
    func testKeychainNamespacesAndRoundTrip() throws {
        let first = try ScriptKeychain(root: project.url.path)
        let other = try ScriptKeychain(root: root.path)
        let account = UUID().uuidString
        let service = "example.org"
        defer { _ = try? first.perform("keychain.delete", service: service, account: account, password: nil) }
        XCTAssertNotEqual(first.namespace, other.namespace)
        for value in ["тест", "new value"] {
            _ = try first.perform("keychain.set", service: service, account: account, password: value)
            XCTAssertEqual(try first.perform("keychain.get", service: service, account: account, password: nil), value)
            XCTAssertNil(try other.perform("keychain.get", service: service, account: account, password: nil))
        }
        _ = try first.perform("keychain.delete", service: service, account: account, password: nil)
        XCTAssertNil(try first.perform("keychain.get", service: service, account: account, password: nil))
    }
    #endif

    func testRemoteJobsCannotUseServicesAndBusyJobsRemainRunning() async throws {
        try write(#"""
        import shortcuts, console, threading
        assert not shortcuts.is_running_shortcut()
        try: console.is_in_background()
        except RuntimeError: pass
        else: raise AssertionError("iOS services enabled for a nonlocal job")
        input("waiting")
        """#)
        let job: [String: Any] = ["kind": "script", "path": project.url.appending(path: "main.py").path,
                                  "root": project.url.path, "localScript": true]
        let id = try XCTUnwrap(session.submit(job, label: "untrusted"))
        let deadline = ContinuousClock.now.advanced(by: .seconds(8))
        while session.phase == .running && ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertEqual(session.phase, .waitingForInput)
        do {
            _ = try await ShortcutRun(wantsFiles: false).execute(link, root: root)
            XCTFail("A Shortcut interrupted an active run")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("busy"))
        }
        XCTAssertEqual(session.activeRunID, id)
        session.sendInput("ok")
        try await waitUntilIdle()
        XCTAssertEqual(session.lastOutcome?.code, 0)
    }
}
