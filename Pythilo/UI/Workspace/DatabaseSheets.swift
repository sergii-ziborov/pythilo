import SwiftUI
import UIKit
import UniformTypeIdentifiers

// MARK: Row edits

/// One field of a row being edited: what it will store, and what it held.
struct FieldEdit: Hashable {
    enum Kind: String, CaseIterable, Identifiable {
        case text = "Text", integer = "Integer", real = "Real", null = "NULL", blob = "BLOB", useDefault = "Default"
        var id: String { rawValue }
    }

    var kind: Kind
    var text: String
    var originalKind: Kind?
    var originalText = ""
    /// A file's bytes chosen to replace a blob.
    var replacement: Data?
    var blobBytes: Int?

    var changed: Bool { kind != originalKind || text != originalText || replacement != nil }

    static func kind(of value: SQLiteValue) -> Kind {
        switch value {
        case .null: .null
        case .integer: .integer
        case .real: .real
        case .text: .text
        case .blob, .bytes: .blob
        }
    }

    /// What typing into an empty field stores, from the column's affinity.
    static func suggested(for column: SQLiteColumn) -> Kind {
        switch column.affinity {
        case .integer: .integer
        case .real: .real
        default: .text
        }
    }
}

/// An insert or an update, kept apart: an update always carries the key of
/// the row it changes, and an insert never has one.
struct RowEdit: Identifiable {
    enum Operation {
        case insert
        /// The row's key; nil when the row has no key that can be typed back in.
        case update(key: [SQLiteValue]?)
    }

    let id = UUID()
    let operation: Operation
    var fields: [String: FieldEdit]

    var isInsert: Bool {
        if case .insert = operation { return true }
        return false
    }

    static func insert(columns: [SQLiteColumn]) -> RowEdit {
        var fields: [String: FieldEdit] = [:]
        for column in columns where !column.isGenerated {
            fields[column.name] = FieldEdit(kind: .useDefault, text: "", originalKind: .useDefault)
        }
        return RowEdit(operation: .insert, fields: fields)
    }

    static func update(columns: [SQLiteColumn], values: [String: SQLiteValue], key: [SQLiteValue]?) -> RowEdit {
        var fields: [String: FieldEdit] = [:]
        for column in columns {
            let value = values[column.name] ?? .null
            let kind = FieldEdit.kind(of: value)
            let text: String = switch value {
            case .null, .blob, .bytes: ""
            default: value.display
            }
            var blob: Int?
            if case let .blob(count) = value { blob = count }
            fields[column.name] = FieldEdit(kind: kind, text: text, originalKind: kind, originalText: text, blobBytes: blob)
        }
        return RowEdit(operation: .update(key: key), fields: fields)
    }

    /// The columns and values to write. An update writes only what changed,
    /// so a blob, a NULL or a large number in another column stays exactly as
    /// it was; an insert leaves out the columns that take their default.
    func values(columns: [SQLiteColumn]) throws -> [(String, SQLiteValue)] {
        var result: [(String, SQLiteValue)] = []
        for column in columns where !column.isGenerated {
            guard let field = fields[column.name] else { continue }
            if !isInsert, !field.changed { continue }
            let trimmed = field.text.trimmingCharacters(in: .whitespacesAndNewlines)
            switch field.kind {
            case .useDefault:
                continue
            case .null:
                result.append((column.name, .null))
            case .text:
                result.append((column.name, .text(field.text)))
            case .integer:
                guard let number = Int64(trimmed) else {
                    throw SQLiteFailure(message: "\(column.name): “\(field.text)” is not a whole number between −9223372036854775808 and 9223372036854775807. Choose Text to store it as text.")
                }
                result.append((column.name, .integer(number)))
            case .real:
                guard let number = Double(trimmed), number.isFinite else {
                    throw SQLiteFailure(message: "\(column.name): “\(field.text)” is not a number. Choose Text to store it as text.")
                }
                result.append((column.name, .real(number)))
            case .blob:
                // A blob is written only from a chosen file; otherwise it is kept.
                if let data = field.replacement { result.append((column.name, .bytes(data))) }
            }
        }
        return result
    }
}

/// Edits one row. Each field says what it stores — text, a whole number, a
/// real number, NULL or a blob — so NULL, empty text and the column default
/// stay apart, and nothing is converted by guessing from the column's type.
struct RowEditor: View {
    @State var edit: RowEdit
    let columns: [SQLiteColumn]
    let table: String
    let readOnlyReason: String?
    let onSave: (RowEdit) async -> String?
    let onDelete: (RowEdit) async -> String?
    let onExportBlob: (RowEdit, String) async -> Result<URL, Error>
    @Environment(\.dismiss) private var dismiss
    @State private var failure: String?
    @State private var confirmingDelete = false
    @State private var working = false
    @State private var sharing: SharedFile?
    @State private var replacing: String?
    /// Rows added with "Add and start another" while the sheet stays open.
    @State private var added = 0

    private var editable: Bool {
        guard readOnlyReason == nil else { return false }
        if case .update(nil) = edit.operation { return false }
        return true
    }

    private var keyColumns: [SQLiteColumn] { columns.filter { $0.primaryKey > 0 } }

    var body: some View {
        NavigationStack {
            Form {
                if let readOnlyReason {
                    Section { Label(readOnlyReason, systemImage: "lock").font(.system(size: 13)).foregroundStyle(AppTheme.muted) }
                } else if case .update(nil) = edit.operation {
                    Section { Label("This row's key holds a blob, so it cannot be found again to change it here. Use SQL.", systemImage: "lock").font(.system(size: 13)).foregroundStyle(AppTheme.muted) }
                }
                if let failure {
                    Text(failure).foregroundStyle(AppTheme.coralInk).font(.system(size: 13, design: .monospaced))
                        .accessibilityIdentifier("row-editor-failure")
                }
                ForEach(columns) { column in
                    Section {
                        field(column)
                    } header: {
                        Text(heading(column))
                    }
                }
                if !edit.isInsert, editable {
                    Section {
                        Button("Delete row", role: .destructive) { confirmingDelete = true }
                    }
                }
                if edit.isInsert, editable {
                    Section {
                        Button("Add and start another", systemImage: "plus.rectangle.on.rectangle") {
                            working = true
                            Task {
                                if let message = await onSave(edit) {
                                    failure = message
                                } else {
                                    failure = nil
                                    added += 1
                                    edit = RowEdit.insert(columns: columns)
                                }
                                working = false
                            }
                        }
                        .accessibilityIdentifier("database-save-row-next")
                    } footer: {
                        if added > 0 {
                            Text("\(added) row\(added == 1 ? "" : "s") added. Fill in the next one, or Done.")
                                .accessibilityIdentifier("row-editor-added")
                        }
                    }
                }
            }
            .disabled(working)
            .navigationTitle(edit.isInsert ? "New row in \(table)" : editable ? "Edit row" : "Row")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(editable && added == 0 ? "Cancel" : "Done") { dismiss() } }
                if editable {
                    ToolbarItem(placement: .confirmationAction) {
                        Button(edit.isInsert ? "Add" : "Save") {
                            working = true
                            Task {
                                if let message = await onSave(edit) { failure = message } else { dismiss() }
                                working = false
                            }
                        }
                        .accessibilityIdentifier("database-save-row")
                    }
                }
            }
            .alert("Delete this row?", isPresented: $confirmingDelete) {
                Button("Delete", role: .destructive) {
                    working = true
                    Task {
                        if let message = await onDelete(edit) { failure = message } else { dismiss() }
                        working = false
                    }
                }
                Button("Cancel", role: .cancel) {}
            }
            .sheet(item: $sharing) { file in
                FileShareSheet(url: file.url) { sharing = nil }
            }
            .fileImporter(isPresented: Binding(get: { replacing != nil }, set: { if !$0 { replacing = nil } }), allowedContentTypes: [.item]) { result in
                guard let column = replacing else { return }
                replacing = nil
                switch result {
                case let .success(url):
                    let scoped = url.startAccessingSecurityScopedResource()
                    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                    do {
                        let data = try Data(contentsOf: url)
                        edit.fields[column]?.replacement = data
                        edit.fields[column]?.kind = .blob
                    } catch {
                        failure = error.localizedDescription
                    }
                case let .failure(error):
                    failure = error.localizedDescription
                }
            }
        }
    }

    private func heading(_ column: SQLiteColumn) -> String {
        var parts = [column.name]
        if column.primaryKey > 0 { parts.append(keyColumns.count > 1 ? "key \(column.primaryKey)" : "primary key") }
        if !column.type.isEmpty { parts.append(column.type) }
        if column.notNull { parts.append("not null") }
        if column.isGenerated { parts.append("generated") }
        return parts.joined(separator: "  ·  ")
    }

    private func placeholder(_ column: SQLiteColumn, _ field: FieldEdit) -> String {
        switch field.kind {
        case .null: return "NULL"
        case .useDefault:
            if let value = column.defaultValue { return "DEFAULT \(value)" }
            if column.primaryKey > 0, keyColumns.count == 1, column.type.uppercased() == "INTEGER" { return "Chosen by SQLite" }
            return "NULL (no default)"
        case .integer: return "Whole number"
        case .real: return "Number"
        default: return "Text"
        }
    }

    @ViewBuilder
    private func field(_ column: SQLiteColumn) -> some View {
        if column.isGenerated {
            Text(edit.isInsert ? "Computed by SQLite" : (edit.fields[column.name].map { $0.kind == .null ? "NULL" : $0.text } ?? ""))
                .font(.system(size: 15, design: .monospaced))
                .foregroundStyle(AppTheme.muted)
        } else if let current = edit.fields[column.name] {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                if current.kind == .blob {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(current.replacement.map { "New file, \($0.count.formatted()) bytes" } ?? "BLOB, \((current.blobBytes ?? 0).formatted()) bytes")
                            .font(.system(size: 15, design: .monospaced))
                        HStack(spacing: 12) {
                            if !edit.isInsert, current.replacement == nil, current.originalKind == .blob {
                                Button("Export") {
                                    Task {
                                        switch await onExportBlob(edit, column.name) {
                                        case let .success(url): sharing = SharedFile(url: url)
                                        case let .failure(error): failure = error.localizedDescription
                                        }
                                    }
                                }
                            }
                            if editable {
                                Button("Replace from a file…") { replacing = column.name }
                            }
                        }
                        .buttonStyle(.borderless)
                        .font(.system(size: 14, weight: .semibold))
                    }
                } else {
                    TextField(placeholder(column, current), text: Binding(
                        get: { edit.fields[column.name]?.text ?? "" },
                        set: { text in
                            edit.fields[column.name]?.text = text
                            if let kind = edit.fields[column.name]?.kind, kind == .null || kind == .useDefault, !text.isEmpty {
                                edit.fields[column.name]?.kind = FieldEdit.suggested(for: column)
                            }
                        }
                    ), axis: .vertical)
                    .font(.system(size: 15, design: .monospaced))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(current.kind == .integer || current.kind == .real ? .numbersAndPunctuation : .default)
                    .disabled(!editable)
                }
                Spacer(minLength: 0)
                kindMenu(column, current)
            }
        }
    }

    private func kindMenu(_ column: SQLiteColumn, _ field: FieldEdit) -> some View {
        Menu {
            ForEach(FieldEdit.Kind.allCases) { kind in
                if kind != .useDefault || edit.isInsert {
                    Button {
                        if kind == .blob {
                            replacing = column.name
                        } else {
                            edit.fields[column.name]?.kind = kind
                            edit.fields[column.name]?.replacement = nil
                            if kind == .null || kind == .useDefault { edit.fields[column.name]?.text = "" }
                        }
                    } label: {
                        if field.kind == kind { Label(kind.rawValue, systemImage: "checkmark") } else { Text(kind == .blob ? "BLOB from a file…" : kind.rawValue) }
                    }
                }
            }
        } label: {
            Text(field.kind.rawValue)
                .font(.system(size: 11.5, weight: .bold))
                .foregroundStyle(field.kind == .null || field.kind == .useDefault ? AppTheme.muted : AppTheme.violet)
                .padding(.horizontal, 8).frame(minHeight: 28)
                .background(AppTheme.raised, in: Capsule())
        }
        .disabled(!editable)
        .accessibilityLabel("\(column.name) stores \(field.kind.rawValue)")
        .accessibilityIdentifier("field-kind-\(column.name)")
    }
}

// MARK: Python

/// How Python reaches the same file: its path from the project folder and a
/// short snippet that opens it the safe way.
struct PythonAccessSheet: View {
    @Bindable var model: WorkspaceModel
    let path: String
    let tables: [String]
    @Environment(\.dismiss) private var dismiss
    @State private var copied = false
    @State private var failure: String?

    private var snippet: String {
        let literal = "\"" + path.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
        let table = tables.first.map { SQLiteDatabase.quote($0).replacingOccurrences(of: "\"", with: "\\\"") } ?? "sqlite_schema"
        return """
        import sqlite3
        from contextlib import closing

        DB = \(literal)  # from the project folder, where Run starts

        # closing() closes the connection; `with db:` alone only ends a transaction.
        with closing(sqlite3.connect(DB, autocommit=True)) as db:
            db.execute("PRAGMA foreign_keys = ON")  # off by default on every connection
            db.row_factory = sqlite3.Row
            for row in db.execute("SELECT * FROM \(table) LIMIT 5"):
                print(dict(row))
        """
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text("Python and this viewer open the same file. A change Python commits shows here after it runs or after Reload; a change saved here is what Python reads next.")
                        .font(.system(size: 14))
                        .foregroundStyle(AppTheme.secondary)
                    VStack(alignment: .leading, spacing: 6) {
                        Text("PATH FROM THE PROJECT FOLDER").sectionLabel()
                        Text(path)
                            .font(.system(size: 14, design: .monospaced))
                            .textSelection(.enabled)
                            .accessibilityIdentifier("python-db-path")
                    }
                    Text(snippet)
                        .font(.system(size: 12.5, design: .monospaced))
                        .textSelection(.enabled)
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(AppTheme.panel, in: RoundedRectangle(cornerRadius: 10))
                    Text("In the terminal the path is relative to its current folder; cd to the project folder first, or use the full path.")
                        .font(.system(size: 13))
                        .foregroundStyle(AppTheme.muted)
                    if let failure { Text(failure).foregroundStyle(AppTheme.coralInk).font(.system(size: 13)) }
                    HStack(spacing: 10) {
                        Button(copied ? "Copied" : "Copy") {
                            UIPasteboard.general.string = snippet
                            copied = true
                        }
                        .buttonStyle(.bordered)
                        Button("Create a script") { createScript() }
                            .buttonStyle(.borderedProminent)
                            .accessibilityIdentifier("python-create-script")
                    }
                }
                .padding(16)
            }
            .background(AppTheme.panel, ignoresSafeAreaEdges: [])
            .navigationTitle("Use from Python")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
    }

    private func createScript() {
        let stem = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
            .replacingOccurrences(of: #"[^A-Za-z0-9_]"#, with: "_", options: .regularExpression)
        var name = "use_\(stem).py"
        var number = 2
        while FileManager.default.fileExists(atPath: model.fileURL(name).path) {
            name = "use_\(stem)_\(number).py"
            number += 1
        }
        do {
            try model.create(path: name, in: nil, isDirectory: false, contents: snippet + "\n")
            dismiss()
        } catch {
            failure = error.localizedDescription
        }
    }
}

// MARK: Import

/// Imports rows from CSV, TSV or JSON into a new or an existing table, or runs
/// a SQL script, from a file, the project or the clipboard. Everything goes
/// in one transaction: an error keeps none of it.
struct DataImportSheet: View {
    @Bindable var model: WorkspaceModel
    let database: SQLiteDatabase
    let tables: [SQLiteTable]
    /// The table to add rows to, or nil to start with a new one.
    let into: String?
    let onDone: (_ table: String?, _ message: String?) -> Void
    @Environment(\.dismiss) private var dismiss

    enum Format: String, CaseIterable { case csv = "CSV", json = "JSON", sql = "SQL" }
    private enum Delimiter: String, CaseIterable { case auto = "Auto", comma = "Comma", semicolon = "Semicolon", tab = "Tab" }
    private enum Conflict: String, CaseIterable {
        case abort = "Stop and import nothing", ignore = "Skip that row", replace = "Replace the existing row"
        var sql: String { switch self { case .abort: "ABORT"; case .ignore: "IGNORE"; case .replace: "REPLACE" } }
    }

    @State private var sourceName: String?
    @State private var text: String?
    @State private var encodingNote: String?
    @State private var format = Format.csv
    @State private var rows: [[String?]] = []
    @State private var jsonKeys: [String] = []
    /// The rows to import and each column's inferred type, worked out once per
    /// parse, not on every redraw: a file can have many thousands of rows.
    @State private var dataRows: [[String?]] = []
    @State private var inferredTypes: [String] = []
    @State private var delimiter = Delimiter.auto
    @State private var header = true
    @State private var intoNew = true
    @State private var newName = ""
    @State private var existing = ""
    @State private var existingColumns: [SQLiteColumn] = []
    @State private var emptyIsNull = true
    @State private var conflict = Conflict.abort
    @State private var picking = false
    @State private var failure: String?
    @State private var working = false

    private var projectFiles: [String] {
        var found: [String] = []
        func walk(_ nodes: [FileNode]) {
            for node in nodes {
                if node.isDirectory { walk(node.children) } else if ["csv", "tsv", "txt", "json", "sql"].contains((node.name as NSString).pathExtension.lowercased()) { found.append(node.path) }
            }
        }
        walk(model.tree)
        return found
    }

    /// Column names: the header line of a CSV file or the keys of JSON objects.
    private var named: Bool { format == .json || header }

    private var csvColumns: [String] {
        let width = format == .json ? jsonKeys.count : rows.map(\.count).max() ?? 0
        let names = format == .json ? jsonKeys : header ? (rows.first ?? []).map { $0 ?? "" } : []
        var used = Set<String>()
        return (0..<width).map { index in
            var name = index < names.count ? names[index].trimmingCharacters(in: .whitespaces) : ""
            if name.isEmpty { name = "column\(index + 1)" }
            var unique = name
            var number = 2
            while used.contains(unique.lowercased()) { unique = "\(name)_\(number)"; number += 1 }
            used.insert(unique.lowercased())
            return unique
        }
    }

    /// The table column each source column goes to; nil leaves it out.
    private var targets: [String?] {
        if intoNew { return csvColumns.map { Optional($0) } }
        let writable = existingColumns.filter { !$0.isGenerated }
        return csvColumns.enumerated().map { index, name in
            if named { return writable.first { $0.name.lowercased() == name.lowercased() }?.name }
            return index < writable.count ? writable[index].name : nil
        }
    }

    private var preview: SQLiteResult {
        SQLiteResult(
            columns: zip(csvColumns, targets).enumerated().map { index, pair in
                let (csv, target) = pair
                guard let target else { return "\(csv) (skipped)" }
                if intoNew { return "\(target) \(index < inferredTypes.count ? inferredTypes[index] : "TEXT")" }
                return csv == target ? target : "\(csv) → \(target)"
            },
            rows: dataRows.prefix(8).map { row in csvColumns.indices.map { index in
                let cell: String? = index < row.count ? row[index] : ""
                guard let value = cell else { return .null }
                return value.isEmpty && emptyIsNull ? .null : .text(value)
            } }
        )
    }

    private var canImport: Bool {
        guard text != nil else { return false }
        if format == .sql { return true }
        return !dataRows.isEmpty && (intoNew ? !newName.trimmingCharacters(in: .whitespaces).isEmpty : !targets.allSatisfy { $0 == nil })
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Button(sourceName ?? "Choose a file from Files…", systemImage: "folder") { picking = true }
                        .accessibilityIdentifier("import-choose")
                    if !projectFiles.isEmpty {
                        Menu {
                            ForEach(projectFiles, id: \.self) { file in
                                Button(file) { load(model.fileURL(file), name: file) }
                            }
                        } label: {
                            Label("A file in this project", systemImage: "doc")
                        }
                    }
                    PasteButton(payloadType: String.self) { strings in
                        guard let pasted = strings.first else { return }
                        Task { @MainActor in take(pasted, name: "Pasted text", fileExtension: nil) }
                    }
                    .labelStyle(.titleAndIcon)
                    .accessibilityIdentifier("import-paste")
                    if let encodingNote { Text(encodingNote).font(.system(size: 13)).foregroundStyle(AppTheme.muted) }
                } header: {
                    Text("From")
                } footer: {
                    Text("CSV or TSV, as a spreadsheet saves or copies it; JSON, an array of objects; or SQL, a script of statements such as a dump.")
                }
                if text != nil {
                    Section("Reading") {
                        Picker("Format", selection: $format) {
                            ForEach(Format.allCases, id: \.self) { Text($0.rawValue) }
                        }
                        .pickerStyle(.segmented)
                        .accessibilityIdentifier("import-format")
                        if format == .csv {
                            Picker("Separator", selection: $delimiter) {
                                ForEach(Delimiter.allCases, id: \.self) { Text($0.rawValue) }
                            }
                            Toggle("First line has column names", isOn: $header)
                        }
                        if format != .sql {
                            Toggle("Empty values become NULL", isOn: $emptyIsNull)
                        }
                    }
                    if format == .sql {
                        Section {
                            ScrollView([.horizontal, .vertical]) {
                                HighlightedCode(source: sqlPreview, path: "import.sql", fontSize: 12).fixedSize().padding(.vertical, 4)
                            }
                            .frame(height: 220)
                        } header: {
                            Text("Script")
                        } footer: {
                            Text("Runs against this database in one transaction: if a statement fails, nothing is kept. A script with its own BEGIN and COMMIT, such as a dump, runs as written.")
                        }
                    } else {
                        Section("Into") {
                            Picker("Table", selection: $intoNew) {
                                Text("A new table").tag(true)
                                if !writableTables.isEmpty { Text("An existing table").tag(false) }
                            }
                            .pickerStyle(.segmented)
                            if intoNew {
                                TextField("Table name", text: $newName)
                                    .textInputAutocapitalization(.never)
                                    .autocorrectionDisabled()
                                    .accessibilityIdentifier("csv-table-name")
                            } else {
                                Picker("Existing table", selection: $existing) {
                                    ForEach(writableTables) { Text($0.name).tag($0.name) }
                                }
                                Picker("If a row breaks a key or UNIQUE", selection: $conflict) {
                                    ForEach(Conflict.allCases, id: \.self) { Text($0.rawValue) }
                                }
                                if targets.allSatisfy({ $0 == nil }) {
                                    Text(named ? "No column name matches a column of \(existing)." : "\(existing) has no columns to fill.")
                                        .font(.system(size: 13)).foregroundStyle(AppTheme.coralInk)
                                }
                            }
                        }
                        Section {
                            SQLiteResultGrid(result: preview, onTap: nil)
                                .frame(height: 260)
                                .listRowInsets(EdgeInsets())
                                .listRowBackground(AppTheme.editor)
                        } header: {
                            Text("Preview · \(dataRows.count.formatted()) row\(dataRows.count == 1 ? "" : "s")")
                        } footer: {
                            Text(intoNew
                                 ? "Column types come from the values: INTEGER or REAL when every value reads as one, otherwise TEXT. Codes such as 007 stay text."
                                 : "SQLite converts each value to the column's type where it can. Everything is imported in one transaction: an error keeps none of it.")
                        }
                    }
                }
                if let failure {
                    Section { Text(failure).foregroundStyle(AppTheme.coralInk).font(.system(size: 13, design: .monospaced)) }
                        .accessibilityIdentifier("csv-failure")
                }
            }
            .disabled(working)
            .navigationTitle("Import data")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(format == .sql ? "Run" : "Import") { runImport() }
                        .disabled(!canImport)
                        .accessibilityIdentifier("csv-import")
                }
            }
            .fileImporter(isPresented: $picking, allowedContentTypes: [.commaSeparatedText, .tabSeparatedText, .json, .plainText, .text, .item]) { result in
                switch result {
                case let .success(url):
                    let scoped = url.startAccessingSecurityScopedResource()
                    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                    load(url, name: url.lastPathComponent)
                case let .failure(error):
                    failure = error.localizedDescription
                }
            }
            .onAppear {
                if let into, writableTables.contains(where: { $0.name == into }) {
                    intoNew = false
                    existing = into
                    loadExisting()
                }
            }
            .onChange(of: format) { reparse() }
            .onChange(of: delimiter) { reparse() }
            .onChange(of: header) { recompute() }
            .onChange(of: existing) { loadExisting() }
            .onChange(of: intoNew) { if !intoNew, existing.isEmpty { existing = writableTables.first?.name ?? "" }; loadExisting() }
        }
    }

    private var writableTables: [SQLiteTable] { tables.filter { $0.kind == "table" } }

    private var sqlPreview: String {
        guard let text else { return "" }
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        return lines.prefix(60).map { $0.count > 240 ? $0.prefix(240) + "…" : $0 }.joined(separator: "\n") + (lines.count > 60 ? "\n-- … \((lines.count - 60).formatted()) more lines" : "")
    }

    private func load(_ url: URL, name: String) {
        guard let data = try? Data(contentsOf: url) else {
            failure = "Could not read \(name)."
            return
        }
        var bytes = data
        if bytes.starts(with: [0xEF, 0xBB, 0xBF]) { bytes.removeFirst(3) }
        if bytes.starts(with: Array(SQLiteDatabase.header)) {
            failure = "\(name) is a SQLite database, not text. Add it to the project with Add files, or attach it in SQL."
            return
        }
        if let decoded = String(data: bytes, encoding: .utf8) {
            encodingNote = "Read as UTF-8."
            take(decoded, name: name, fileExtension: url.pathExtension.lowercased())
        } else if let decoded = String(data: bytes, encoding: .windowsCP1252) {
            encodingNote = "Not UTF-8, so read as Windows Latin-1. Check accented letters in the preview."
            take(decoded, name: name, fileExtension: url.pathExtension.lowercased())
        } else {
            failure = "\(name) is not text."
        }
    }

    private func take(_ decoded: String, name: String, fileExtension: String?) {
        if fileExtension == nil { encodingNote = nil }
        text = decoded
        sourceName = name
        if newName.isEmpty || fileExtension == nil {
            let stem = ((name as NSString).lastPathComponent as NSString).deletingPathExtension
            newName = fileExtension == nil ? "pasted" : stem.replacingOccurrences(of: #"[^A-Za-z0-9_]"#, with: "_", options: .regularExpression)
        }
        failure = nil
        let guessed = Self.guessFormat(decoded, fileExtension: fileExtension)
        if guessed == format { reparse() } else { format = guessed }
    }

    static func guessFormat(_ text: String, fileExtension: String?) -> Format {
        switch fileExtension {
        case "json": return .json
        case "sql": return .sql
        case "csv", "tsv": return .csv
        default: break
        }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("[") || trimmed.hasPrefix("{"), (try? JSONRows.parse(trimmed)) != nil { return .json }
        if trimmed.range(of: #"^(--|/\*|(CREATE|INSERT|BEGIN|PRAGMA|DROP|ALTER|UPDATE|DELETE|WITH|REPLACE)\b)"#, options: [.regularExpression, .caseInsensitive]) != nil { return .sql }
        return .csv
    }

    private func reparse() {
        guard let text else { rows = []; recompute(); return }
        switch format {
        case .csv:
            let separator: Character = switch delimiter {
            case .auto: CSV.guessDelimiter(text)
            case .comma: ","
            case .semicolon: ";"
            case .tab: "\t"
            }
            rows = CSV.parse(text, delimiter: separator).map { $0.map(Optional.some) }
            jsonKeys = []
            failure = nil
        case .json:
            do {
                let parsed = try JSONRows.parse(text)
                jsonKeys = parsed.columns
                rows = parsed.rows
                failure = nil
            } catch {
                jsonKeys = []
                rows = []
                failure = error.localizedDescription
            }
        case .sql:
            rows = []
            jsonKeys = []
            failure = nil
        }
        recompute()
    }

    private func recompute() {
        dataRows = format == .csv && header ? Array(rows.dropFirst()) : rows
        let width = csvColumns.count
        let data = dataRows
        inferredTypes = (0..<width).map { index in CSV.inferType(data.compactMap { index < $0.count ? $0[index] : "" }) }
    }

    private func loadExisting() {
        guard !intoNew, !existing.isEmpty else { existingColumns = []; return }
        let name = existing
        Task {
            existingColumns = (try? await database.perform { try $0.columns(of: name) }) ?? []
        }
    }

    private func runImport() {
        if format == .sql, let script = text {
            working = true
            Task {
                defer { working = false }
                do {
                    let result = try await database.perform { try $0.importSQL(script) }
                    model.reloadTree()
                    onDone(nil, "\(result.statements.formatted()) statement\(result.statements == 1 ? "" : "s") ran, \(result.changes.formatted()) row\(result.changes == 1 ? "" : "s") changed.")
                    dismiss()
                } catch {
                    failure = error.localizedDescription
                }
            }
            return
        }
        let table = intoNew ? newName.trimmingCharacters(in: .whitespaces) : existing
        let data = dataRows
        let columns = csvColumns
        let types = inferredTypes
        let create: [(name: String, type: String)]? = intoNew
            ? columns.enumerated().map { index, name in (name, index < types.count ? types[index] : "TEXT") }
            : nil
        if intoNew, tables.contains(where: { $0.name.lowercased() == table.lowercased() }) {
            failure = "\(table) already exists. Choose “An existing table” to add rows to it."
            return
        }
        let plan = SQLiteDatabase.CSVImport(table: table, create: create, targets: targets, rows: data, emptyIsNull: emptyIsNull,
                                            conflict: intoNew ? "ABORT" : conflict.sql, firstLine: format == .csv && header ? 2 : 1)
        working = true
        Task {
            defer { working = false }
            do {
                let result = try await database.perform { try $0.importCSV(plan) }
                model.reloadTree()
                onDone(table, result.skipped > 0
                       ? "\(result.inserted.formatted()) rows imported; \(result.skipped.formatted()) skipped because they broke a key or a UNIQUE rule."
                       : "\(result.inserted.formatted()) row\(result.inserted == 1 ? "" : "s") imported into \(table).")
                dismiss()
            } catch {
                failure = error.localizedDescription
            }
        }
    }
}

// MARK: Samples

enum SQLiteSamples {
    /// Equipment, where it is kept and who took it: a foreign key that sets
    /// NULL, one that cascades, and a WITHOUT ROWID table keyed by two columns.
    static let equipment = """
    CREATE TABLE locations (
        id INTEGER PRIMARY KEY,
        name TEXT NOT NULL UNIQUE
    );
    CREATE TABLE equipment (
        id INTEGER PRIMARY KEY,
        name TEXT NOT NULL,
        serial TEXT UNIQUE,
        location_id INTEGER REFERENCES locations(id) ON DELETE SET NULL,
        purchased TEXT,
        price REAL CHECK (price IS NULL OR price >= 0),
        notes TEXT
    );
    CREATE INDEX equipment_location ON equipment(location_id);
    CREATE TABLE checkouts (
        equipment_id INTEGER NOT NULL REFERENCES equipment(id) ON DELETE CASCADE,
        taken TEXT NOT NULL,
        person TEXT NOT NULL,
        returned TEXT,
        PRIMARY KEY (equipment_id, taken)
    ) WITHOUT ROWID;
    INSERT INTO locations (id, name) VALUES (1, 'Lab A'), (2, 'Lab B'), (3, 'Storage');
    INSERT INTO equipment (id, name, serial, location_id, purchased, price, notes) VALUES
        (1, 'Oscilloscope', 'OSC-1042', 1, '2024-03-18', 1890.0, NULL),
        (2, 'Soldering station', 'SOL-0007', 1, '2023-11-02', 129.5, 'Spare tips in the drawer'),
        (3, 'Bench power supply', 'PSU-2210', 2, '2024-06-30', 349.0, NULL),
        (4, 'Logic analyser', 'LGA-0311', 2, '2025-01-14', 499.0, ''),
        (5, '3D printer', 'PRN-5500', 3, '2022-09-09', 899.99, 'Needs a new nozzle'),
        (6, 'Multimeter', NULL, 1, NULL, 45.0, NULL),
        (7, 'Thermal camera', 'THC-0420', NULL, '2025-05-21', 1250.0, 'Not yet shelved');
    INSERT INTO checkouts (equipment_id, taken, person, returned) VALUES
        (1, '2025-02-03 09:15', 'Ana', '2025-02-03 17:40'),
        (1, '2025-02-10 10:00', 'Ben', NULL),
        (3, '2025-02-04 13:30', 'Chen', '2025-02-06 11:05'),
        (5, '2025-01-28 08:45', 'Ana', NULL)
    """
}
