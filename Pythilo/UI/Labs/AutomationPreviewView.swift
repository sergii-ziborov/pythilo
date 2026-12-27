import SwiftUI
import UniformTypeIdentifiers

struct AutomationPreviewView: View {
    let example: AutomationExample
    let preview: AutomationExample.Preview
    @Binding var running: Bool
    @Binding var failure: String?
    var editing: FocusState<Bool>.Binding
    let revealOutput: () -> Void
    @State private var draft: String?
    @State private var output: AutomationOutput?
    private var input: String { draft ?? preview.sample }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if case .custom(let sample, let prompt, _) = preview {
                VStack(alignment: .leading, spacing: 6) {
                    Text(prompt).font(.footnote.weight(.medium)).foregroundStyle(AppTheme.muted)
                    TextField(prompt, text: Binding(get: { input }, set: { draft = $0 }), axis: .vertical)
                        .lineLimit(1...6).focused(editing)
                        .autocorrectionDisabled().textInputAutocapitalization(.never)
                        .textFieldStyle(.roundedBorder)
                        .font(.body)
                        .accessibilityIdentifier("automation-input")
                        .onChange(of: input) { output = nil }
                    if input != sample {
                        Button("Restore sample") { draft = nil }
                            .font(.subheadline).buttonStyle(.app)
                    }
                }
                .disabled(running)
            }
            Button {
                editing.wrappedValue = false
                running = true
            } label: {
                HStack {
                    if running { ProgressView().tint(AppTheme.onRun) }
                    else { Image(systemName: preview.usesPhoto ? "photo" : "play.fill") }
                    Text(running ? "Running…" : (preview.usesPhoto ? "Choose photo" : "Run preview"))
                        .fontWeight(.semibold)
                }
                .foregroundStyle(AppTheme.onRun)
                .frame(maxWidth: .infinity, minHeight: 46)
                .background(AppTheme.run, in: RoundedRectangle(cornerRadius: 12))
            }
            .buttonStyle(.app)
            .disabled(running || (!preview.usesPhoto && input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty))
            .accessibilityIdentifier("automation-preview")
            .id("preview-button")
            if let output {
                AutomationResultView(output: output, failure: $failure)
                    .onAppear { revealOutput() }
            } else {
                Text(preview.usesPhoto
                     ? "Run locally on one PNG, JPEG or HEIC up to 8 MiB and 25 MP. No photo is saved to a project."
                     : "Runs locally with this input. No project is saved.")
                    .font(.footnote).foregroundStyle(AppTheme.muted)
            }
        }
        .task(id: running) {
            guard running else { return }
            defer { running = false }
            do {
                var photo: ShortcutRun.File?
                if preview.usesPhoto {
                    guard let image = try await ScriptServices.pickPreviewPhoto() else { return }
                    photo = image
                }
                output = nil
                output = try await example.runPreview(input: input, photo: photo)
            } catch is CancellationError {
            } catch {
                if !Task.isCancelled { failure = error.localizedDescription }
            }
        }
    }
}

private struct AutomationResultView: View {
    let output: AutomationOutput
    @Binding var failure: String?
    @State private var exporting = false
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            switch output {
            case .text:
                Text("SHORTCUT OUTPUT").sectionLabel()
            case let .file(data, name, type):
                HStack {
                    Text(name.uppercased()).sectionLabel()
                    Spacer()
                    Text(ByteCountFormatter.string(fromByteCount: Int64(data.count), countStyle: .file))
                        .font(.footnote).foregroundStyle(AppTheme.muted)
                }
                if type.conforms(to: .image), let image = UIImage(data: data) {
                    Image(uiImage: image).resizable()
                        .interpolation(type == .png ? .none : .high)
                        .scaledToFit().frame(maxWidth: .infinity, maxHeight: 260)
                        .accessibilityLabel(name)
                        .accessibilityIdentifier("automation-image")
                }
            }
            if let text = output.text {
                Text(String(text.prefix(4000))).font(AppTheme.mono).textSelection(.enabled)
                    .accessibilityIdentifier("automation-result")
                if text.utf8.count > 4000 && text.count > 4000 {
                    Text("Showing the first 4,000 characters. Copy or save for the full result.")
                        .font(.footnote).foregroundStyle(AppTheme.muted)
                }
            }
            HStack(spacing: 18) {
                if let text = output.text {
                    Button {
                        UIPasteboard.general.string = text
                        copied = true
                    } label: {
                        Label(copied ? "Copied" : "Copy", systemImage: copied ? "checkmark" : "doc.on.doc")
                    }
                    .accessibilityIdentifier("automation-copy")
                }
                switch output {
                case .text(let value):
                    ShareLink(item: value) { Label("Share", systemImage: "square.and.arrow.up") }
                case let .file(data, name, type):
                    Button { exporting = true } label: {
                        Label("Save to Files", systemImage: "square.and.arrow.down")
                    }
                    .accessibilityIdentifier("automation-export")
                    .fileExporter(isPresented: $exporting, document: PreviewDocument(data: data),
                                  contentType: type, defaultFilename: name) { result in
                        if case .failure(let error) = result { failure = error.localizedDescription }
                    }
                }
            }
            .font(.subheadline.weight(.semibold))
            .buttonStyle(.app)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AppTheme.background, in: RoundedRectangle(cornerRadius: 10))
    }
}

private struct PreviewDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.data] }
    let data: Data

    init(data: Data) { self.data = data }

    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else { throw CocoaError(.fileReadUnknown) }
        self.data = data
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}
