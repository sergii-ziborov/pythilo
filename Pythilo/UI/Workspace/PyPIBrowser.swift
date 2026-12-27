import SwiftUI

/// Only package names can be looked up. Requirements, URLs and command options
/// stay in the install form and are never included in a metadata request.
enum PackageQuery {
    static func name(_ input: String, allowIncomplete: Bool = false) -> String? {
        let name = input.trimmingCharacters(in: .whitespacesAndNewlines)
        return PyPISearch.normalized(name, prefix: allowIncomplete) == nil ? nil : name
    }

    static func key(_ name: String) -> String {
        PyPISearch.normalized(name) ?? name.lowercased()
    }
}

struct PackageSearchResults: View {
    let query: String
    let versions: [String: String]
    let open: (String) -> Void
    @State private var results: [String]?
    @State private var problem: String?
    @State private var preview: PyPIProject?

    private var matches: [String] {
        results ?? PyPISearch.quickSuggestions(query)
    }

    var body: some View {
        let names = matches
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("PYPI RESULTS").sectionLabel()
                Spacer()
                if results == nil { ProgressView().controlSize(.small) }
            }
            if let problem {
                Text(problem).font(.footnote).foregroundStyle(AppTheme.secondary)
            }
            if names.isEmpty && results != nil {
                Text("No names in the local index match “\(query)”. Check the spelling or look up the exact name on PyPI.")
                    .font(.subheadline).foregroundStyle(AppTheme.secondary)
            }
            if !names.isEmpty {
                VStack(spacing: 0) {
                    ForEach(names, id: \.self) { name in
                        if name != names.first { Divider().padding(.leading, 14) }
                        row(name, project: names.first == name ? preview : nil)
                    }
                }.panelCard()
            }
            if PackageQuery.name(query) != nil && !names.contains(where: { PackageQuery.key($0) == PackageQuery.key(query) }) {
                Button { open(query) } label: {
                    Label("Look up “\(query)” on PyPI", systemImage: "magnifyingglass")
                        .font(.subheadline.weight(.medium))
                }
                .buttonStyle(.app)
                .accessibilityIdentifier("package-exact-lookup")
            }
        }
        .task(id: query) {
            do {
                try await Task.sleep(for: .milliseconds(160))
                let found = try await PyPISearch.shared.suggestions(query)
                try Task.checkCancellation()
                results = found
            } catch {
                if Task.isCancelled { return }
                results = PyPISearch.quickSuggestions(query)
                problem = "The full name index is unavailable. You can still look up an exact name."
            }
        }
        .task(id: names.first) {
            preview = nil
            // A partial query isn't sent to PyPI. Request a preview only for
            // an actual indexed name, once typing has settled.
            guard let first = names.first else { return }
            do {
                try await Task.sleep(for: .milliseconds(420))
                let project = try await PyPISearch.shared.project(first)
                try Task.checkCancellation()
                preview = project
            } catch {
                // The suggestion stays usable offline. Tapping it offers Retry.
            }
        }
    }

    private func row(_ name: String, project: PyPIProject?) -> some View {
        let key = PackageQuery.key(name)
        return Button { open(name) } label: {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(project?.name ?? name)
                            .font(.body.weight(.semibold)).foregroundStyle(AppTheme.primary)
                            .lineLimit(2).truncationMode(.middle)
                        if let project {
                            Text(project.recommended?.version ?? project.version)
                                .font(.footnote.monospacedDigit()).foregroundStyle(AppTheme.muted).lineLimit(1)
                        }
                    }
                    if let project, !project.summary.isEmpty {
                        Text(project.summary).lineLimit(2).font(.footnote).foregroundStyle(AppTheme.secondary)
                    }
                    if let version = versions[key] {
                        Text(version).font(.caption.weight(.medium)).foregroundStyle(AppTheme.mint)
                    }
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold))
                    .foregroundStyle(AppTheme.muted)
            }
            .padding(.horizontal, 14).padding(.vertical, 11)
            .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
        }
        .buttonStyle(.app)
        .accessibilityIdentifier("package-result-\(key)")
        .accessibilityHint("Choose a version to install in this project.")
    }
}

struct PyPIPackageView: View {
    let name: String
    let projectName: String
    let localVersion: String?
    let includedVersion: String?
    let busy: Bool
    let install: (String, String?) -> Void
    @State private var project: PyPIProject?
    @State private var failure: String?
    @State private var missing = false
    @State private var retry = 0
    @State private var selected: String?
    @State private var showAll = false

    private var isPip: Bool { PackageQuery.key(name) == "pip" }

    var body: some View {
        Group {
            if let project {
                details(project)
            } else if let failure {
                ContentUnavailableView {
                    Label(missing ? "Package not found" : "Cannot load versions",
                          systemImage: missing ? "shippingbox" : "wifi.exclamationmark")
                } description: {
                    Text(failure)
                } actions: {
                    Button("Try again") { retry += 1 }
                    if !missing && !isPip {
                        Button("Install \(name) with pip") { install(name, nil) }.disabled(busy)
                    }
                }
            } else {
                ProgressView("Checking releases on PyPI…")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(AppTheme.background.ignoresSafeArea())
        .navigationTitle("Package details")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: retry) {
            failure = nil
            missing = false
            do {
                let value = try await PyPISearch.shared.project(name)
                try Task.checkCancellation()
                selected = value.recommended?.version
                showAll = value.recommended == nil
                project = value
            } catch PyPISearchError.notFound {
                missing = true
                failure = "PyPI has no project named “\(name)”. Go back and check the name."
            } catch {
                if !Task.isCancelled { failure = error.localizedDescription }
            }
        }
    }

    private func details(_ package: PyPIProject) -> some View {
        let releases = showAll ? package.releases : package.releases.filter { $0.isCompatible && !$0.isPrerelease }
        let choice = package.releases.first { $0.version == selected && $0.isCompatible }
        return ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(package.name).font(.title2.bold()).foregroundStyle(AppTheme.primary)
                            .textSelection(.enabled)
                        Spacer()
                        Link(destination: package.url) { Label("PyPI", systemImage: "arrow.up.right") }
                            .font(.subheadline.weight(.medium))
                    }
                    if !package.summary.isEmpty { Text(package.summary).font(.subheadline).foregroundStyle(AppTheme.secondary) }
                    if let localVersion {
                        Label("\(localVersion) installed in \(projectName)", systemImage: "checkmark.circle.fill")
                            .font(.subheadline).foregroundStyle(AppTheme.mint)
                    }
                    if let includedVersion {
                        Text("Available from Pythilo · \(includedVersion)").font(.footnote).foregroundStyle(AppTheme.muted)
                    }
                    if isPip {
                        Text("Pythilo includes pip. It updates with the app.").font(.subheadline).foregroundStyle(AppTheme.secondary)
                    } else if !package.releases.contains(where: \.isCompatible) {
                        Text("No compatible pure-Python wheel was found for Python 3.14. Check Downloads for a signed runtime.")
                            .font(.subheadline).foregroundStyle(AppTheme.amber)
                        DownloadsLink()
                    } else {
                        Text("Python 3.14 · Pure-Python wheels. pip checks dependencies during installation.")
                            .font(.footnote).foregroundStyle(AppTheme.muted)
                    }
                }
                if !isPip {
                    HStack {
                        Text("Versions").font(.headline)
                        Spacer()
                        if releases.count != package.releases.count || showAll {
                            Toggle("Show all", isOn: $showAll)
                                .font(.subheadline).fixedSize()
                                .accessibilityIdentifier("package-show-all")
                        }
                    }
                    if showAll {
                        Text("Includes preview and incompatible releases.").font(.footnote).foregroundStyle(AppTheme.muted)
                    }
                    LazyVStack(spacing: 0) {
                        ForEach(releases) { release in
                            if release.id != releases.first?.id { Divider().padding(.leading, 14) }
                            versionRow(release, recommended: release.version == package.recommended?.version)
                        }
                    }.panelCard()
                }
            }
            .padding(16).frame(maxWidth: 720).frame(maxWidth: .infinity)
        }
        .safeAreaInset(edge: .bottom) {
            if let choice, !isPip {
                let same = localVersion == choice.version
                VStack(spacing: 6) {
                    Button { install(package.name, choice.version) } label: {
                        Text(same ? "\(choice.version) installed" : "Install \(choice.version)")
                            .font(.headline).foregroundStyle(AppTheme.onBlue)
                            .frame(maxWidth: .infinity, minHeight: 48)
                            .background(AppTheme.blue, in: RoundedRectangle(cornerRadius: 13))
                    }
                    .buttonStyle(.app)
                    .disabled(busy || same)
                    .accessibilityIdentifier("package-install-version")
                    Text("Only in \(projectName)").font(.footnote).foregroundStyle(AppTheme.secondary).lineLimit(1)
                }
                .padding(.horizontal, 16).padding(.vertical, 10).frame(maxWidth: 720)
                .frame(maxWidth: .infinity).background(.regularMaterial)
            }
        }
        .onChange(of: showAll) { _, all in
            if !all && choice?.isPrerelease == true { selected = package.recommended?.version }
        }
    }

    private func versionRow(_ release: PyPIRelease, recommended: Bool) -> some View {
        let chosen = selected == release.version
        return Button { selected = release.version } label: {
            HStack(spacing: 12) {
                Image(systemName: chosen ? "checkmark.circle.fill" : (release.isCompatible ? "circle" : "minus.circle"))
                    .foregroundStyle(chosen ? AppTheme.blue : AppTheme.muted)
                VStack(alignment: .leading, spacing: 3) {
                    Text(release.version).font(.body.monospacedDigit().weight(.medium))
                    Text(description(release, recommended: recommended)).font(.footnote)
                        .foregroundStyle(release.isCompatible ? AppTheme.muted : AppTheme.amber)
                }
                Spacer()
                if release.version == localVersion {
                    Text("Installed").font(.caption.weight(.medium)).foregroundStyle(AppTheme.mint)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 40, alignment: .leading)
            .padding(.vertical, 8).padding(.horizontal, 14).contentShape(Rectangle())
        }
        .buttonStyle(.plain).disabled(!release.isCompatible)
        .accessibilityIdentifier("package-version-\(release.version)")
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }

    private func description(_ release: PyPIRelease, recommended: Bool) -> String {
        switch release.compatibility {
        case .compatible:
            let kind = recommended ? "Latest compatible" : (release.isPrerelease ? "Pre-release" : "Pure Python")
            if let python = release.requiresPython, !python.isEmpty { return "\(kind) · Python \(python)" }
            return kind
        case .requiresPython: return "Requires Python \(release.requiresPython ?? "outside 3.14")"
        case .noPureWheel: return "No pure-Python wheel"
        case .yanked: return "Withdrawn by the publisher"
        case .unknown: return "Compatibility unknown"
        }
    }
}
