import SwiftUI

struct PackagesView: View {
    @Environment(\.dismiss) private var dismiss
    @Bindable var model: WorkspaceModel
    @State private var name = ""
    @State private var installed: [(String, String)] = []
    @State private var bundled: [(String, String)] = []
    @State private var selectedPackage: String?
    @State private var runningID: String?
    @State private var operation = ""
    @State private var failure: String?
    @State private var success: String?
    @FocusState private var editing: Bool

    private var session: RunSession { model.session }
    private var requirement: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var search: String? { PackageQuery.name(name, allowIncomplete: true) }
    private var directInstall: Bool { !requirement.isEmpty && search == nil }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    searchBar
                    report
                    if let search, search.count > 1 && runningID == nil {
                        PackageSearchResults(query: search, versions: availableVersions, open: open)
                            .id(search)
                    } else if runningID == nil {
                        if directInstall {
                            Text("Install this requirement in \(model.project.name) with pip.")
                                .font(.subheadline).foregroundStyle(AppTheme.secondary)
                        } else if search != nil {
                            Text("Type at least two characters for package suggestions.")
                                .font(.subheadline).foregroundStyle(AppTheme.secondary)
                            if let exact = PackageQuery.name(name) {
                                Button("Look up “\(exact)” on PyPI") { open(exact) }.buttonStyle(.app)
                            }
                        } else {
                            help
                        }
                    }
                    if requirement.isEmpty || runningID != nil {
                        projectPackages
                        includedPackages
                    }
                }
                .padding(16)
                .frame(maxWidth: 720)
                .frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(AppTheme.background.ignoresSafeArea())
            .navigationTitle("Packages")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
                ToolbarItem(placement: .primaryAction) { DownloadsLink() }
            }
            .navigationDestination(item: $selectedPackage) { package in
                let key = PackageQuery.key(package)
                PyPIPackageView(
                    name: package, projectName: model.project.name,
                    localVersion: installed.first { PackageQuery.key($0.0) == key }?.1,
                    includedVersion: bundled.first { PackageQuery.key($0.0) == key }?.1,
                    busy: session.isBusy
                ) { package, version in
                    selectedPackage = nil
                    let pin = version.map { "\(package)==\($0)" } ?? package
                    run(["install", "--", pin], localPackage: version == nil ? nil : package)
                }
                .toolbar { ToolbarItem(placement: .primaryAction) { DownloadsLink() } }
            }
            .onAppear(perform: reload)
            .onChange(of: ContentStore.shared.packagePaths) { reload() }
            .onChange(of: name) {
                if !name.isEmpty { failure = nil; success = nil }
            }
            .onChange(of: session.lastOutcome?.id) { finishInstallation() }
        }
    }

    private var searchBar: some View {
        HStack(spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(AppTheme.muted)
                TextField("Search PyPI or enter a requirement", text: $name)
                    .font(.subheadline)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.asciiCapable)
                    .submitLabel(.search)
                    .focused($editing)
                    .accessibilityIdentifier("package-name")
                    .onSubmit {
                        editing = false
                        if directInstall { installRequirement() }
                        else if let exact = PackageQuery.name(name), exact.count == 1 { open(exact) }
                    }
                if !name.isEmpty {
                    Button { name = ""; editing = true } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(AppTheme.muted)
                    }
                    .buttonStyle(.app)
                    .accessibilityLabel("Clear search")
                }
            }
            .padding(.leading, 13).padding(.trailing, name.isEmpty ? 12 : 0)
            .frame(minHeight: 48)
            .panelCard(cornerRadius: 12)
            .disabled(runningID != nil)
            if directInstall {
                Button(action: installRequirement) {
                    Text("Install").font(.subheadline.bold()).foregroundStyle(AppTheme.onBlue)
                        .padding(.horizontal, 16).frame(minHeight: 48)
                        .background(AppTheme.blue, in: RoundedRectangle(cornerRadius: 12))
                }
                .buttonStyle(.app)
                .disabled(session.isBusy)
                .accessibilityIdentifier("package-install")
            }
        }
    }

    private var help: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Choose a version to install in this project, or enter a requirement like requests>=2. Native packages are available in Downloads.")
                .font(.footnote).foregroundStyle(AppTheme.secondary)
            if FileManager.default.fileExists(atPath: model.fileURL("requirements.txt").path) {
                Button("Install requirements.txt", systemImage: "doc.badge.arrow.up") {
                    model.saveAll()
                    run(["install", "-r", "requirements.txt"])
                }
                .buttonStyle(.app).disabled(session.isBusy)
                .accessibilityIdentifier("package-requirements")
            }
        }
    }

    @ViewBuilder private var report: some View {
        if let runningID {
            HStack {
                ProgressView().controlSize(.small)
                Text(operation).font(.subheadline).lineLimit(3)
                Spacer()
                Button("Stop") {
                    if session.activeRunID == runningID { session.stop() }
                }.buttonStyle(.app).foregroundStyle(AppTheme.coralInk)
            }
            .padding(.horizontal, 12).padding(.vertical, 4).panelCard()
        } else if let failure {
            VStack(alignment: .leading, spacing: 6) {
                Label(failure, systemImage: "exclamationmark.triangle").font(.subheadline.weight(.medium))
                    .foregroundStyle(AppTheme.coralInk)
                Button("View pip output in Terminal") {
                    model.panel = .terminal
                    dismiss()
                }
            }
            .padding(12).frame(maxWidth: .infinity, alignment: .leading)
            .background(AppTheme.dangerPanel, in: RoundedRectangle(cornerRadius: 12))
        } else if let success {
            Label(success, systemImage: "checkmark.circle.fill").font(.subheadline.weight(.medium))
                .foregroundStyle(AppTheme.mint)
        }
    }

    private var projectPackages: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text("IN THIS PROJECT").sectionLabel()
            VStack(spacing: 0) {
                if installed.isEmpty {
                    Text("No local packages yet. Packages you install here belong to \(model.project.name).")
                        .font(.subheadline).foregroundStyle(AppTheme.muted)
                        .padding(14).frame(maxWidth: .infinity, alignment: .leading)
                }
                ForEach(installed, id: \.0) { package in
                    if package.0 != installed.first?.0 { Divider().padding(.leading, 13) }
                    HStack(spacing: 4) {
                        packageLink(package)
                        Button { run(["uninstall", "--", package.0]) } label: {
                            Image(systemName: "trash").foregroundStyle(AppTheme.coralInk)
                        }
                        .buttonStyle(.app).disabled(session.isBusy)
                        .accessibilityLabel("Remove \(package.0)")
                    }
                    .padding(.trailing, 6)
                }
            }.panelCard()
        }
    }

    private var includedPackages: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text("INCLUDED WITH PYTHILO").sectionLabel()
            LazyVStack(spacing: 0) {
                ForEach(bundled, id: \.0) { package in
                    if package.0 != bundled.first?.0 { Divider().padding(.leading, 13) }
                    packageLink(package).padding(.trailing, 14)
                }
            }.panelCard()
        }
    }

    private func packageLink(_ package: (String, String)) -> some View {
        Button { open(package.0) } label: {
            HStack(spacing: 8) {
                Text(package.0).font(.subheadline.weight(.medium)).foregroundStyle(AppTheme.primary)
                Spacer()
                Text(package.1).font(.footnote.monospaced()).foregroundStyle(AppTheme.muted)
                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(AppTheme.muted)
            }
            .padding(.leading, 13).frame(minHeight: 48)
        }
        .buttonStyle(.app)
        .accessibilityHint("View versions on PyPI.")
    }

    private var availableVersions: [String: String] {
        var versions: [String: String] = [:]
        for (name, version) in bundled { versions[PackageQuery.key(name)] = "Included · \(version)" }
        for (name, version) in installed { versions[PackageQuery.key(name)] = "In this project · \(version)" }
        return versions
    }

    private func open(_ package: String) {
        guard PackageQuery.name(package) != nil else { return }
        editing = false
        selectedPackage = package
    }

    private func installRequirement() {
        guard directInstall else { return }
        run(["install"], requirements: WorkspaceModel.plainCommand(requirement))
    }

    private func run(_ args: [String], requirements: String? = nil, localPackage: String? = nil) {
        guard !session.isBusy else { return }
        failure = nil
        success = nil
        editing = false
        let line = (["pip"] + args + [requirements].compactMap { $0 }).joined(separator: " ")
        operation = args.first == "uninstall" ? "Removing \(args.last ?? "")" : "Installing \(requirements ?? args.last ?? "")"
        session.noteTerminal("$ \(line)\n", kind: .input)
        var job: [String: Any] = [
            "kind": "pip", "args": args, "root": model.project.url.path, "cwd": model.project.url.path
        ]
        job["requirements"] = requirements
        job["localPackage"] = localPackage
        runningID = session.submit(job, label: line, channel: .terminal)
        if runningID == nil { failure = "Could not start pip." }
    }

    private func finishInstallation() {
        guard let id = runningID, let outcome = session.lastOutcome, outcome.id == id else { return }
        runningID = nil
        let previous = installed
        reload()
        if outcome.status == "cancelled" {
            failure = "Package operation cancelled."
        } else if outcome.code != 0 {
            failure = "pip could not complete the request."
        } else {
            name = ""
            let changed = installed.filter { current in !previous.contains(where: { $0 == current }) }
            if let item = changed.first {
                success = changed.count == 1 ? "Installed \(item.0) \(item.1) in \(model.project.name)." :
                    "Installed \(changed.count) packages in \(model.project.name)."
            } else if installed.count < previous.count {
                success = "Package removed from this project."
            } else {
                success = "pip finished. The installed versions are unchanged."
            }
        }
    }

    private func reload() {
        let site = model.project.url.appending(path: ".pythilo/site-packages")
        installed = Self.distributions(in: site)
        let packages = Bundle.main.bundleURL.appending(path: "app_packages")
        let folders = ContentStore.shared.packagePaths.map { URL(filePath: $0) } + [packages]
        var seen = Set<String>()
        bundled = folders.flatMap(Self.distributions(in:))
            .filter { seen.insert(PackageQuery.key($0.0)).inserted }
            .sorted { $0.0.localizedCaseInsensitiveCompare($1.0) == .orderedAscending }
    }

    private static func distributions(in folder: URL) -> [(String, String)] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return names.compactMap { name -> (String, String)? in
            guard name.hasSuffix(".dist-info") else { return nil }
            let stem = name.dropLast(".dist-info".count)
            guard let dash = stem.lastIndex(of: "-") else { return nil }
            return (String(stem[..<dash]), String(stem[stem.index(after: dash)...]))
        }
        .sorted { $0.0.lowercased() < $1.0.lowercased() }
    }
}
