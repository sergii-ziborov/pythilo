import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Add files: copies files picked in Files or iCloud Drive into a folder of the
/// open project. A name that is taken asks first; keeping both is the default.
struct ProjectFileImport: ViewModifier {
    @Bindable var model: WorkspaceModel
    /// The folder to add to; setting it shows the picker.
    @Binding var target: NewItemTarget?
    @State private var picking = false
    @State private var pickingFolder: String?
    @State private var pending: [URL] = []
    @State private var pendingFolder: String?
    @State private var conflicts: [String] = []
    @State private var report: String?
    @State private var working = false

    func body(content: Content) -> some View {
        content
            .onChange(of: target?.id) { _, id in
                guard id != nil else { return }
                pickingFolder = target?.folder
                target = nil
                picking = true
            }
            .fileImporter(isPresented: $picking, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
                let folder = pickingFolder
                guard case let .success(urls) = result, !urls.isEmpty else {
                    if case let .failure(error) = result { report = error.localizedDescription }
                    return
                }
                pending = urls
                pendingFolder = folder
                conflicts = model.importConflicts(urls, into: folder)
                if conflicts.isEmpty { run(.keepBoth) }
            }
            .confirmationDialog(
                conflicts.count == 1 ? "\(conflicts[0]) already exists" : "\(conflicts.count) files already exist",
                isPresented: Binding(get: { !conflicts.isEmpty }, set: { if !$0 { conflicts = [] } }),
                titleVisibility: .visible
            ) {
                Button("Keep both") { run(.keepBoth) }
                Button("Replace", role: .destructive) { run(.replace) }
                Button("Cancel", role: .cancel) { pending = [] }
            } message: {
                Text("Keep both adds the new file under a free name, such as “data 2.csv”. Replace overwrites the file in the project.")
            }
            .alert("Added files", isPresented: Binding(get: { report != nil }, set: { if !$0 { report = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(report ?? "")
            }
            .overlay {
                if working {
                    ProgressView("Copying…")
                        .padding(18)
                        .background(AppTheme.raised, in: RoundedRectangle(cornerRadius: 14))
                }
            }
    }

    private func run(_ conflict: WorkspaceModel.ImportConflict) {
        let urls = pending
        let folder = pendingFolder
        pending = []
        conflicts = []
        guard !urls.isEmpty else { return }
        working = true
        Task {
            defer { working = false }
            do {
                let added = try await model.importFiles(urls, into: folder, conflict: conflict)
                if added.paths.count == 1, let path = added.paths.first { model.open(path) }
                if !added.notes.isEmpty {
                    report = (["Added " + added.paths.joined(separator: ", ") + "."] + added.notes).joined(separator: "\n\n")
                }
            } catch {
                report = "Nothing was replaced. " + error.localizedDescription
            }
        }
    }
}

extension View {
    func projectFileImport(model: WorkspaceModel, target: Binding<NewItemTarget?>) -> some View {
        modifier(ProjectFileImport(model: model, target: target))
    }
}

/// The system share sheet for a file made on demand, such as a database snapshot.
struct FileShareSheet: UIViewControllerRepresentable {
    let url: URL
    var onComplete: @MainActor () -> Void = {}

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let controller = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        controller.completionWithItemsHandler = { [onComplete] _, _, _, _ in
            Task { @MainActor in onComplete() }
        }
        return controller
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

struct SharedFile: Identifiable {
    let url: URL
    var id: String { url.path }
}

enum DatabaseSnapshot {
    /// A snapshot of the database at `url` in a fresh temporary folder, under
    /// the same file name, ready to share.
    static func make(of url: URL) async throws -> URL {
        try await Task.detached(priority: .userInitiated) {
            let folder = FileManager.default.temporaryDirectory.appending(path: "snapshots/\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let target = folder.appending(path: url.lastPathComponent)
            try SQLiteDatabase.snapshot(from: url, to: target)
            return target
        }.value
    }
}
