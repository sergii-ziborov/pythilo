import SwiftUI

struct PackagesView: View {
    @Environment(\.dismiss) private var dismiss
    @Bindable var model: WorkspaceModel
    @State private var name = ""
    @State private var installed: [(String, String)] = []
    @State private var bundled: [(String, String, Bool)] = []
    @State private var runningID: String?
    @State private var failure: String?
    @State private var runningCommand = ""

    private var session: RunSession { model.session }
    private var busy: Bool { session.isBusy }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 8) {
                        TextField("Package name", text: $name)
                            .font(.system(size: 15, design: .monospaced))
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .padding(.horizontal, 12)
                            .frame(height: 48)
                            .background(AppTheme.panel, in: RoundedRectangle(cornerRadius: 12))
                            .overlay { RoundedRectangle(cornerRadius: 12).stroke(AppTheme.border, lineWidth: 1) }
                            .accessibilityIdentifier("package-name")
                        Button(action: install) {
                            HStack {
                                if busy { ProgressView().controlSize(.small) }
                                Text("Install")
                            }
                            .font(.system(size: 15, weight: .bold))
                            .foregroundStyle(AppTheme.onBlue)
                            .padding(.horizontal, 16)
                            .frame(height: 48)
                            .background(AppTheme.blue, in: RoundedRectangle(cornerRadius: 12))
                        }
                        .buttonStyle(.app)
                        .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || busy)
                        .accessibilityIdentifier("package-install")
                    }

                    Text("Install pure-Python wheels from PyPI. Use Downloads for signed packages such as NumPy, PyTorch and Pydantic.")
                        .font(.footnote)
                        .foregroundStyle(AppTheme.secondary)
                    if FileManager.default.fileExists(atPath: model.fileURL("requirements.txt").path) {
                        Button("Install requirements.txt", systemImage: "doc.badge.arrow.up") {
                            run(["install", "-r", "requirements.txt"])
                        }
                        .disabled(busy)
                        .accessibilityIdentifier("package-requirements")
                    }

                    if let failure {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(failure).font(.system(size: 14, weight: .bold))
                            Button("View pip output in Terminal") {
                                model.panel = .terminal
                                dismiss()
                            }
                        }
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(AppTheme.dangerPanel, in: RoundedRectangle(cornerRadius: 12))
                        .overlay { RoundedRectangle(cornerRadius: 12).stroke(AppTheme.dangerBorder, lineWidth: 1) }
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        Text("IN THIS PROJECT").sectionLabel()
                        VStack(spacing: 0) {
                            if installed.isEmpty {
                                Text("Nothing yet. Packages go in .pythilo/site-packages, so each project has its own.")
                                    .font(.system(size: 14))
                                    .foregroundStyle(AppTheme.muted)
                                    .padding(13)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            ForEach(installed, id: \.0) { package in
                                HStack(spacing: 8) {
                                    Text(package.0).font(.system(size: 15, weight: .semibold))
                                    Spacer()
                                    Text(package.1).font(.system(size: 13, design: .monospaced)).foregroundStyle(AppTheme.muted)
                                    Button {
                                        run(["uninstall", "--", package.0])
                                    } label: {
                                        Image(systemName: "trash").foregroundStyle(AppTheme.coralInk).frame(width: 40, height: 44)
                                    }
                                    .buttonStyle(.app)
                                    .disabled(busy)
                                    .accessibilityLabel("Remove \(package.0)")
                                }
                                .padding(.leading, 13)
                                .padding(.trailing, 6)
                                .frame(minHeight: 50)
                            }
                        }
                        .panelCard()
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        Text("AVAILABLE TO THIS PYTHON SESSION").sectionLabel()
                        VStack(spacing: 0) {
                            ForEach(bundled, id: \.0) { package in
                                HStack(spacing: 8) {
                                    Text(package.0).font(.system(size: 15))
                                    if package.2 {
                                        Text("compiled").font(.system(size: 11.5, weight: .bold)).foregroundStyle(AppTheme.amber)
                                    }
                                    Spacer()
                                    Text(package.1).font(.system(size: 13, design: .monospaced)).foregroundStyle(AppTheme.muted)
                                }
                                .padding(.horizontal, 13)
                                .frame(minHeight: 44)
                            }
                        }
                        .panelCard()
                    }
                }
                .padding(16)
                .frame(maxWidth: 720)
                .frame(maxWidth: .infinity)
            }
            .background(AppTheme.background, ignoresSafeAreaEdges: [])
            .navigationTitle("Packages")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
                ToolbarItem(placement: .primaryAction) { DownloadsLink() }
            }
            .onAppear(perform: reload)
            .onChange(of: ContentStore.shared.packagePaths) { reload() }
            .onChange(of: session.phase) { _, phase in
                guard phase == .idle, let id = runningID else { return }
                if session.lastOutcome?.id == id, session.lastOutcome?.code != 0 {
                    failure = "Could not complete \(runningCommand)"
                } else if runningCommand.hasPrefix("pip install ") {
                    name = ""
                }
                runningID = nil
                reload()
            }
        }
    }

    private func install() {
        run(["install"], requirements: name.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    private func run(_ args: [String], requirements: String? = nil) {
        guard !busy else { return }
        failure = nil
        let line = (["pip"] + args + [requirements].compactMap { $0 }).joined(separator: " ")
        runningCommand = line
        session.noteTerminal("$ \(line)\n", kind: .input)
        var job: [String: Any] = [
            "kind": "pip", "args": args, "root": model.project.url.path, "cwd": model.project.url.path
        ]
        job["requirements"] = requirements
        runningID = session.submit(job, label: line, channel: .terminal)
        if runningID == nil { failure = "Could not start pip." }
    }

    private func reload() {
        let site = model.project.url.appending(path: ".pythilo/site-packages")
        installed = Self.distributions(in: site).map { ($0.0, $0.1) }
        let packages = Bundle.main.bundleURL.appending(path: "app_packages")
        let folders = ContentStore.shared.packagePaths.map { URL(filePath: $0) } + [packages]
        let compiled: Set<String> = ["numpy", "torch", "pydantic_core"]
        var seen = Set(installed.map { $0.0.lowercased() })
        bundled = folders.flatMap(Self.distributions(in:))
            .filter { seen.insert($0.0.lowercased()).inserted }
            .map { ($0.0, $0.1, compiled.contains($0.0.lowercased())) }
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
