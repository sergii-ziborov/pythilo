import SwiftUI

struct AutomationEntryLabel: View {
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "square.stack.3d.up.fill")
                .font(.system(size: 19, weight: .semibold))
                .foregroundStyle(AppTheme.violet)
                .frame(width: 42, height: 42)
                .background(AppTheme.violet.opacity(0.13), in: RoundedRectangle(cornerRadius: 11))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text("iOS automation").font(.headline).foregroundStyle(AppTheme.primary)
                Text("Try Python with Apple Shortcuts, dialogs, photos and more.")
                    .font(.subheadline).foregroundStyle(AppTheme.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .contentShape(Rectangle())
    }
}

/// Both New project and Labs open this same collection. A project is only
/// added to Documents when the user chooses Create project.
struct AutomationLabView: View {
    let store: ProjectStore
    let projectName: String
    let onCreated: (Project) -> Void
    @State private var selected: AutomationExample
    @State private var input: String
    @State private var running = false
    @State private var result: String?
    @State private var failure: String?
    @FocusState private var editing: Bool

    init(store: ProjectStore = .shared, projectName: String = "", initial: AutomationExample = .cleanText,
         onCreated: @escaping (Project) -> Void) {
        self.store = store
        self.projectName = projectName.trimmingCharacters(in: .whitespacesAndNewlines)
        self.onCreated = onCreated
        _selected = State(initialValue: initial)
        _input = State(initialValue: initial.preview?.sample ?? "")
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("CHOOSE AN EXAMPLE").sectionLabel()
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 140), spacing: 8)], spacing: 8) {
                    ForEach(AutomationExample.all) { example in choice(example) }
                }
                .disabled(running)
                VStack(alignment: .leading, spacing: 12) {
                    Text(selected.title).font(.title3.bold())
                    Text(selected.summary).foregroundStyle(AppTheme.secondary)
                    if let preview = selected.preview { previewControls(preview) }
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .panelCard(cornerRadius: 16)
                Text(selected.preview == nil ? "TRY IT IN PYTHILO" : "SET UP YOUR SHORTCUT").sectionLabel()
                ForEach(Array(selected.steps.enumerated()), id: \.offset) { index, step in
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text("\(index + 1)").font(.subheadline.bold()).foregroundStyle(AppTheme.violet)
                            .frame(width: 24, height: 24)
                            .background(AppTheme.violet.opacity(0.12), in: Circle())
                        Text(step).font(.subheadline).foregroundStyle(AppTheme.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                DisclosureGroup("View main.py") {
                    ScrollView(.horizontal) {
                        HighlightedCode(source: selected.source, path: "main.py")
                            .fixedSize(horizontal: true, vertical: true)
                            .padding(.vertical, 10)
                    }
                }
                .font(.subheadline.weight(.semibold))
                .padding(14)
                .panelCard()
                .accessibilityIdentifier("automation-source")
            }
            .padding(16)
            .frame(maxWidth: 720)
            .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(AppTheme.background)
        .navigationTitle("iOS automation")
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if !editing { createButton }
        }
        .alert("Could not do that", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(failure ?? "") }
        .task(id: running) {
            guard running else { return }
            defer { running = false }
            do { result = try await previewResult() }
            catch is CancellationError {}
            catch { failure = error.localizedDescription }
        }
    }

    private func choice(_ example: AutomationExample) -> some View {
        let active = selected == example
        return Button {
            guard !active else { return }
            editing = false
            selected = example
            input = example.preview?.sample ?? ""
            result = nil
        } label: {
            HStack(spacing: 8) {
                Image(systemName: example.icon).frame(width: 20)
                Text(example.title).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(active ? AppTheme.onBlue : AppTheme.primary)
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, minHeight: 50, alignment: .leading)
            .background(active ? AppTheme.violet : AppTheme.panel, in: RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.app)
        .accessibilityAddTraits(active ? .isSelected : [])
        .accessibilityIdentifier("automation-example-\(example.id)")
    }

    @ViewBuilder private func previewControls(_ preview: AutomationExample.Preview) -> some View {
        TextField(preview == .text ? "Shortcut input" : "Items separated by commas", text: $input)
            .focused($editing)
            .accessibilityIdentifier("automation-input")
            .textFieldStyle(.roundedBorder)
            .autocorrectionDisabled()
            .submitLabel(.done)
            .onSubmit { editing = false }
            .onChange(of: input) { result = nil }
            .disabled(running)
        Button {
            editing = false
            result = nil
            running = true
        } label: {
            HStack {
                if running { ProgressView().tint(AppTheme.onRun) }
                else { Image(systemName: "play.fill") }
                Text(running ? "Running…" : "Run preview").fontWeight(.semibold)
            }
            .foregroundStyle(AppTheme.onRun)
            .frame(maxWidth: .infinity, minHeight: 46)
            .background(AppTheme.run, in: RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.app)
        .disabled(running || input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        .accessibilityIdentifier("automation-preview")
        if let result {
            Text(preview == .text ? "SHORTCUT OUTPUT" : "CHECKLIST.MD").sectionLabel()
            Text(result).font(AppTheme.mono).textSelection(.enabled)
                .accessibilityIdentifier("automation-result")
        } else {
            Text("Run this Python script here with sample Shortcuts input. No project is saved.")
                .font(.footnote).foregroundStyle(AppTheme.muted)
        }
    }

    private var createButton: some View {
        Button {
            let name = projectName.isEmpty ? selected.id : projectName
            guard ScriptLink.validName(name) else {
                failure = "Choose a project name without a leading dot, slash or control character."
                return
            }
            do { onCreated(try store.create(name: name, template: selected.template)) }
            catch { failure = error.localizedDescription }
        } label: {
            Label("Create project", systemImage: "plus")
                .font(.headline)
                .foregroundStyle(AppTheme.onBlue)
                .frame(maxWidth: .infinity, minHeight: 50)
                .background(AppTheme.blue, in: RoundedRectangle(cornerRadius: 14))
        }
        .buttonStyle(.app)
        .disabled(running)
        .accessibilityIdentifier("automation-create")
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .frame(maxWidth: 720)
        .frame(maxWidth: .infinity)
        .background(.bar)
    }

    /// The real Shortcuts runner captures stdout and file output privately,
    /// refuses to interrupt another job, and cannot access interactive services.
    private func previewResult() async throws -> String {
        guard let preview = selected.preview else { throw ScriptBridgeError("Create this example to run it in Pythilo.") }
        let root = FileManager.default.temporaryDirectory.appending(path: "automation-preview-\(UUID())")
        let script = root.appending(path: "example/main.py")
        try FileManager.default.createDirectory(at: script.deletingLastPathComponent(), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try selected.source.write(to: script, atomically: true, encoding: .utf8)
        let link = ScriptLink(project: "example", script: "main.py", arguments: [input])
        let output = try await ShortcutRun(wantsFiles: preview == .file).execute(link, root: root)
        switch output {
        case .text(let text):
            guard preview != .file else { throw ScriptBridgeError("Enter at least one item.") }
            return text.trimmingCharacters(in: .newlines)
        case .files(let files):
            guard let file = files.first else { throw ScriptBridgeError("Enter at least one item.") }
            return String(decoding: file.data, as: UTF8.self).trimmingCharacters(in: .newlines)
        }
    }
}
