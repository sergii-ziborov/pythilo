import SwiftUI

struct ScriptAutomationView: View {
    let project: String
    let script: String
    @Environment(\.dismiss) private var dismiss
    @State private var arguments = ""
    @State private var run = true
    @State private var copied: URL?

    private var link: ScriptLink {
        ScriptLink(project: project, script: script,
                   arguments: run && !arguments.isEmpty ? arguments.components(separatedBy: "\n") : [],
                   run: run)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    LabeledContent("Project", value: project)
                    LabeledContent("Script", value: script)
                }
                Section("Apple Shortcuts") {
                    Text("Add “Run Pythilo Script” in Shortcuts. Choose this project and enter the script path above. Pass text in Arguments or use Input Files.")
                    Text("Read sys.argv[1:] in Python. Use print() for text or “Run Pythilo Script for Files” to return files. You can enable Show in Share Sheet in your shortcut’s details.")
                    Link(destination: URL(string: "shortcuts://create-shortcut")!) {
                        Label("Create a shortcut", systemImage: "arrow.up.forward.app")
                    }
                }
                Section {
                    Picker("Action", selection: $run) {
                        Text("Open").tag(false)
                        Text("Run").tag(true)
                    }.pickerStyle(.segmented)
                    if run {
                        TextField("Arguments, one per line", text: $arguments, axis: .vertical)
                            .lineLimit(2...6)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .accessibilityIdentifier("automation-arguments")
                    }
                    Text(link.url.absoluteString).font(.footnote.monospaced()).textSelection(.enabled)
                    Button {
                        UIPasteboard.general.string = link.url.absoluteString
                        copied = link.url
                    } label: {
                        if copied == link.url { Label("Copied", systemImage: "checkmark") }
                        else { Label("Copy link", systemImage: "doc.on.doc") }
                    }
                    .disabled(link.url.absoluteString.utf8.count > 32_768 || link.arguments.count > 256)
                    .accessibilityIdentifier("automation-copy")
                } header: {
                    Text("Link to this script")
                } footer: {
                    Text("Links work on a device with this project. Pythilo asks before running. Anyone with the link can read its arguments, so leave out passwords and tokens.")
                }
            }
            .navigationTitle("iOS automation")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
    }
}

struct ScriptLinkReview: View {
    let link: ScriptLink
    let onRun: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    LabeledContent("Project", value: link.project)
                    LabeledContent("Script", value: link.script)
                } footer: {
                    Text("A link requested this run. Scripts can change files and use the network. Run only code you trust with the arguments shown here.")
                }
                if !link.arguments.isEmpty {
                    Section("Arguments") {
                        ForEach(link.arguments.indices, id: \.self) { i in
                            Text(link.arguments[i].debugDescription).font(.body.monospaced()).textSelection(.enabled)
                        }
                    }
                }
                Section {
                    Button("Review in editor", systemImage: "doc.text") { dismiss() }
                    Button("Run script", systemImage: "play.fill", action: onRun)
                        .accessibilityIdentifier("confirm-script-run")
                }
            }
            .navigationTitle("Run this script?")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
        }
    }
}

struct ScriptAutomationSheets: ViewModifier {
    @Bindable var model: WorkspaceModel
    @State private var confirmedScript: ScriptLink?

    func body(content: Content) -> some View {
        content
            .sheet(isPresented: $model.showingAutomation) {
                if let path = model.selectedPath {
                    ScriptAutomationView(project: model.project.name, script: path)
                }
            }
            .sheet(item: $model.scriptReview, onDismiss: runConfirmedScript) { link in
                ScriptLinkReview(link: link) {
                    confirmedScript = link
                    model.scriptReview = nil
                }
            }
            .alert("Cannot open this script", isPresented: Binding(
                get: { model.scriptError != nil }, set: { if !$0 { model.scriptError = nil } }
            )) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(model.scriptError ?? "")
            }
    }

    private func runConfirmedScript() {
        guard let link = confirmedScript else { return }
        confirmedScript = nil
        do {
            let project = try link.resolve(in: ProjectStore.shared.root)
            guard project.id == model.project.id, model.selectedPath == link.script, !model.session.isAnythingRunning else {
                throw ScriptBridgeError("The open script changed or Python is busy. Open the link again.")
            }
            model.runSelected(arguments: link.arguments)
        } catch {
            model.scriptError = error.localizedDescription
        }
    }
}
