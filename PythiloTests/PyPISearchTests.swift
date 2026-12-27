import XCTest
@testable import Pythilo

final class PyPISearchTests: XCTestCase {
    @MainActor
    func testAppContainsTheRealIndexAndLooksUpPrefixesOffline() async throws {
        let index = try XCTUnwrap(Bundle.main.url(forResource: "PyPINames", withExtension: "bin"))
        let search = PyPISearch(index: index)
        let django = try await search.suggestions("djan")
        XCTAssertEqual(django.first, "Django")
        XCTAssertTrue(django.contains("django-allauth"))
        let tomli = try await search.suggestions("ToMLi")
        XCTAssertEqual(tomli.first, "tomli")
        XCTAssertTrue(tomli.contains("tomli-w"))
        let tomliW = try await search.suggestions("TOMLI__W")
        XCTAssertEqual(tomliW.first, "tomli-w")
        // Neither of these comes from the small list of ranked names.
        let uncommon = try await search.suggestions("cmarkgf")
        XCTAssertTrue(uncommon.contains("cmarkgfm"), uncommon.description)
        let normalized = try await search.suggestions("lightning.util")
        XCTAssertTrue(normalized.contains("lightning-utilities"), normalized.description)
        let short = try await search.suggestions("zx")
        XCTAssertFalse(short.isEmpty)
        XCTAssertLessThanOrEqual(short.count, 20)
        let empty = try await search.suggestions("zz9NoSuchProject-ThisIsNotOnPyPI")
        XCTAssertTrue(empty.isEmpty)
    }

    @MainActor
    func testRejectsNonNamesBeforeNetworkAccess() async throws {
        XCTAssertEqual(PyPISearch.normalized("A_B..c-3"), "a-b-c-3")
        let service = PyPISearch(index: nil)
        for query in ["", "-i", "pip install xyz", "django==3", "https://pypi.org/x", "x?secret", "pkg;id",
                      "pkg\\path", "pkg\n", ".thing", "python -m pip", "naïve", "my@server", "abc%2fdev",
                      "ghp_abcdefabcdefghijk", "sk-proj-abcdefabcdefghijk", "pypi-AgEIabcdefabcdefghijk"] {
            XCTAssertNil(PyPISearch.normalized(query))
            XCTAssertTrue(PyPISearch.quickSuggestions(query).isEmpty)
            do {
                _ = try await service.project(query)
                XCTFail("Unexpected lookup for \(query)")
            } catch PyPISearchError.invalidName { }
        }
    }

    @MainActor
    func testMalformedIndexCannotRequestLargeAllocations() async throws {
        let url = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        try (Data("PYN1".utf8) + Data(repeating: 0xff, count: 64)).write(to: url)
        do {
            _ = try await PyPISearch(index: url).suggestions("zz")
            XCTFail("Truncated index was accepted")
        } catch PyPISearchError.missingIndex { }
    }

    private func metadata(_ releases: [String: [[String: Any]]]) throws -> Data {
        try JSONSerialization.data(withJSONObject: [
            "info": ["name": "Example", "version": "2.10", "summary": "Demo"],
            "releases": releases
        ])
    }

    private func wheel(_ tag: String = "py3-none-any", _ requires: String = "", yanked: Bool = false) -> [String: Any] {
        ["filename": "example-1.0-\(tag).whl", "packagetype": "bdist_wheel", "yanked": yanked, "requires_python": requires]
    }

    func testReleaseOrderWheelEligibilityAndDefaultChoice() throws {
        let json = try metadata([
            "3.1.dev1": [wheel()], "3.0rc2": [wheel()], "3.0a1": [wheel()],
            "2.11": [wheel(yanked: true)],
            "2.10": [wheel("cp314-cp314-manylinux_2_28_aarch64"), wheel("py3-none-any", ">=3.15")],
            "2.9.post1": [wheel("py2.py3-none-any", "~=3.14.2, !=3.14.9")],
            "2.9": [wheel("py39-none-any", ">=3.9, <4")],
            "2.8": [wheel("cp314-cp314-macosx_11_0_arm64")],
            "2.7": [wheel("py2-none-any")],
            "2.6": [wheel("py315-none-any")],
            "2.5": [wheel("cp314-none-any", "==3.14.*")],
            "2.4": [wheel("py3-none-any", "!=3.14.*")],
            "2.3": [wheel("py3-none-any", "garbage")],
            "2.2": [wheel("py3-none-any", ">=3.14.11")],
            "2.1": [wheel("py3-none-any", "<3", yanked: true), wheel("py314-none-any", ">=3.14.10")],
            "2.0": [["packagetype": "sdist", "filename": "example-2.0.tar.gz"]],
            "1.0": [], "1.0;bad": [wheel()]
        ])
        let project = try PyPISearch.decode(json, expected: "example")
        XCTAssertEqual(project.name, "Example")
        XCTAssertEqual(project.recommended?.version, "2.9.post1")
        XCTAssertEqual(project.releases.prefix(7).map(\.version), ["3.1.dev1", "3.0rc2", "3.0a1", "2.11", "2.10", "2.9.post1", "2.9"])
        XCTAssertTrue(project.releases.prefix(3).allSatisfy(\.isPrerelease))
        let result = Dictionary(uniqueKeysWithValues: project.releases.map { ($0.version, $0.compatibility) })
        XCTAssertEqual(result["2.11"], .yanked)
        for version in ["2.10", "2.4", "2.2"] { XCTAssertEqual(result[version], .requiresPython) }
        for version in ["2.8", "2.7", "2.6", "2.0"] { XCTAssertEqual(result[version], .noPureWheel) }
        for version in ["2.9", "2.5", "2.1"] { XCTAssertEqual(result[version], .compatible) }
        XCTAssertEqual(result["2.3"], .unknown)
        XCTAssertNil(result["1.0"])
        XCTAssertNil(result["1.0;bad"])
        XCTAssertThrowsError(try PyPISearch.decode(json, expected: "wrong-project"))
    }

    func testNoStableCompatibleReleaseDoesNotSilentlyChooseAPrerelease() throws {
        let json = try metadata(["2.10": [wheel(yanked: true)], "3.0b1": [wheel()]])
        let project = try PyPISearch.decode(json, expected: "example")
        XCTAssertNil(project.recommended)
        XCTAssertTrue(project.releases[0].isPrerelease)
        XCTAssertTrue(project.releases[0].isCompatible)
    }
}
