import SwiftUI

/// Browses and edits a SQLite file: its tables, their rows and schema, and SQL.
/// Every query runs on the connection's own queue, so the interface never
/// waits for SQLite, and Stop interrupts the statement running now.
struct DatabaseView: View {
    @Bindable var model: WorkspaceModel
    let path: String

    private enum Mode: String, CaseIterable { case data = "Data", schema = "Schema", sql = "SQL" }

    static let pageSize = 100
    static let previewLimit = 500

    @State private var database: SQLiteDatabase?
    /// A second, read-only connection for counts, checks and exports, so they
    /// never queue behind a long query.
    @State private var reader: SQLiteDatabase?
    @State private var readOnly = false
    @State private var openFailure: String?
    @State private var tables: [SQLiteTable] = []
    @State private var selected: String?
    @State private var mode = Mode.data

    @State private var columns: [SQLiteColumn] = []
    @State private var identity = SQLiteRowIdentity.none("")
    @State private var page = SQLitePage()
    @State private var offset = 0
    @State private var total: Int?
    @State private var filter = ""
    @State private var appliedFilter = ""
    @State private var sortColumn: String?
    @State private var ascending = true
    @State private var loading = false
    @State private var failure: String?
    @State private var loadToken = UUID()
    @State private var foreignKeys: [SQLiteForeignKey] = []
    @State private var indexes: [SQLiteIndex] = []

    @State private var query = ""
    @State private var sqlSelection = NSRange(location: 0, length: 0)
    @State private var sqlCursor = 0
    @StateObject private var sqlKeys = EditorKeyboardBridge()
    @State private var running = false
    @State private var lastRun: SQLiteScriptOutcome?
    @State private var lastSQL = ""
    @State private var history: [String] = []
    @State private var inTransaction = false

    @State private var editing: RowEdit?
    @State private var sharing: SharedFile?
    @State private var showingPython = false
    @State private var importing: ImportRequest?
    @State private var designing = false
    @State private var addingColumn = false
    @State private var editingColumn: SQLiteColumn?
    @State private var indexing: IndexRequest?
    @State private var sampling = false
    @State private var schemaColumns: [String: [SQLiteColumn]] = [:]
    @State private var prompt: NamePrompt?
    @State private var promptText = ""
    @State private var confirming: Confirmation?
    @State private var toast: String?
    @State private var notice: Notice?
    @State private var busy: String?
    @State private var confirmingSnapshot = false
    @State private var savingSQL = false
    @State private var sqlFileName = ""

    struct Notice: Identifiable {
        let id = UUID()
        let title: String
        let message: String
    }

    struct ImportRequest: Identifiable {
        let id = UUID()
        let into: String?
    }

    struct IndexRequest: Identifiable {
        let id = UUID()
        let columns: [String]
    }

    /// A name to type: a table or column renamed, or a table copied.
    enum NamePrompt: Identifiable {
        case renameTable(String), renameColumn(table: String, column: String), duplicateTable(String)
        var id: String {
            switch self {
            case let .renameTable(table): "rename-\(table)"
            case let .renameColumn(table, column): "rename-\(table)-\(column)"
            case let .duplicateTable(table): "copy-\(table)"
            }
        }
        var title: String {
            switch self {
            case let .renameTable(table): "Rename \(table)"
            case let .renameColumn(_, column): "Rename \(column)"
            case let .duplicateTable(table): "Duplicate \(table)"
            }
        }
    }

    /// Something that throws data away, asked about first.
    enum Confirmation: Identifiable {
        case dropTable(SQLiteTable), emptyTable(String), dropColumn(table: String, column: String), dropIndex(String), deleteRow(Int)
        var id: String {
            switch self {
            case let .dropTable(table): "drop-\(table.name)"
            case let .emptyTable(table): "empty-\(table)"
            case let .dropColumn(table, column): "drop-\(table)-\(column)"
            case let .dropIndex(index): "drop-index-\(index)"
            case let .deleteRow(row): "delete-row-\(row)"
            }
        }
    }

    private var table: SQLiteTable? { tables.first { $0.name == selected } }

    var body: some View {
        VStack(spacing: 0) {
            header
            Rectangle().fill(AppTheme.border).frame(height: 1)
            if inTransaction { transactionBar }
            if let openFailure, database == nil {
                ContentUnavailableView {
                    Label("Cannot open this database", systemImage: "cylinder.split.1x2")
                } description: {
                    Text(openFailure + "\n\nThe file was left as it is.")
                } actions: {
                    Button("Try again") { open() }
                }
            } else if tables.isEmpty && mode != .sql {
                ContentUnavailableView {
                    Label("No tables yet", systemImage: "tablecells")
                } description: {
                    Text(readOnly
                         ? "This database has no tables. Unlock it to create one."
                         : "Design a table column by column, import CSV, JSON or SQL, or write SQL yourself. In a Django project, python manage.py migrate makes the tables.")
                } actions: {
                    if !readOnly {
                        Button("Create a table") { openDesigner() }
                            .buttonStyle(.borderedProminent)
                            .accessibilityIdentifier("database-create-table")
                        Button("Import data") { importing = ImportRequest(into: nil) }
                            .accessibilityIdentifier("database-import")
                        Button("Add sample tables") { addSampleTables() }
                            .accessibilityIdentifier("database-sample-tables")
                    }
                    Button("Write SQL") { mode = .sql }
                }
            } else {
                switch mode {
                case .data: dataPane
                case .schema: schemaPane
                case .sql: sqlPane
                }
            }
        }
        .background(AppTheme.editor)
        .task(id: path) { open() }
        .onChange(of: model.fileGeneration) { reload() }
        .sheet(item: $editing) { edit in
            RowEditor(
                edit: edit,
                columns: columns,
                table: selected ?? "",
                readOnlyReason: readOnly ? "The database is open read-only. Unlock it to make changes." : identity.readOnlyReason,
                onSave: save,
                onDelete: delete,
                onExportBlob: exportBlob
            )
            // Most rows have more fields than half a screen holds.
            .presentationDetents([.large])
        }
        .sheet(item: $sharing) { file in
            FileShareSheet(url: file.url) { sharing = nil }
                .presentationDetents([.medium, .large])
        }
        .sheet(isPresented: $showingPython) {
            PythonAccessSheet(model: model, path: path, tables: tables.map(\.name))
        }
        .sheet(item: $importing) { request in
            if let database {
                DataImportSheet(model: model, database: database, tables: tables, into: request.into) { imported, message in
                    if let imported { selected = imported; mode = .data }
                    offset = 0
                    reload()
                    if let message { show(message) }
                }
            }
        }
        .sheet(isPresented: $designing) {
            TableDesignerSheet(tables: tables, schema: schemaColumns) { sql, name in
                await runChange(sql) {
                    selected = name
                    mode = .data
                    offset = 0
                    show("Created \(name).")
                }
            } onOpenInSQL: { sql in
                query = sql
                mode = .sql
            }
        }
        .sheet(isPresented: $addingColumn) {
            if let table = selected {
                AddColumnSheet(table: table, existing: columns, tables: tables, schema: schemaColumns) { sql in
                    await runChange(sql) { show("Column added.") }
                }
            }
        }
        .sheet(item: $editingColumn) { column in
            if let database, let table {
                EditColumnSheet(database: database, table: table, column: column) { change, name in
                    history = SQLHistory.record(change.script, model: model, path: path)
                    reload()
                    show(change.rebuilt ? "Changed \(name). " + change.summary : "Renamed to \(name).")
                }
            }
        }
        .sheet(item: $indexing) { request in
            if let table = selected {
                IndexSheet(table: table, columns: columns, existing: indexes, onCreate: { sql in
                    await runChange(sql) { show("Index created.") }
                }, chosen: request.columns)
            }
        }
        .sheet(isPresented: $sampling) {
            if let database, let table {
                SampleRowsSheet(database: database, table: table) { result in
                    show(result.skipped > 0
                         ? "Added \(result.inserted.formatted()) rows; \(result.skipped.formatted()) skipped because they repeated a unique value."
                         : "Added \(result.inserted.formatted()) row\(result.inserted == 1 ? "" : "s").")
                    reload()
                }
            }
        }
        .alert(prompt?.title ?? "", isPresented: Binding(get: { prompt != nil }, set: { if !$0 { prompt = nil } }), presenting: prompt) { request in
            TextField("Name", text: $promptText)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            switch request {
            case .duplicateTable:
                Button("With its rows") { finish(request, withRows: true) }
                Button("Columns only") { finish(request, withRows: false) }
            default:
                Button("Rename") { finish(request, withRows: false) }
            }
            Button("Cancel", role: .cancel) {}
        } message: { request in
            switch request {
            case .renameTable: Text("SQL that names the old table, in views, triggers and Python, has to change too. References from other tables follow.")
            case .renameColumn: Text("Indexes, references and triggers follow the new name. SQL elsewhere that names the old one has to change.")
            case .duplicateTable: Text("A new table with the same columns and rules. Indexes and triggers stay with the original.")
            }
        }
        .confirmationDialog(confirmationTitle, isPresented: Binding(get: { confirming != nil }, set: { if !$0 { confirming = nil } }), titleVisibility: .visible, presenting: confirming) { item in
            Button(confirmationAction(item), role: .destructive) { confirm(item) }
            Button("Cancel", role: .cancel) {}
        } message: { item in
            Text(confirmationMessage(item))
        }
        .alert(item: $notice) { notice in
            Alert(title: Text(notice.title), message: Text(notice.message), dismissButton: .cancel(Text("OK")))
        }
        .confirmationDialog("A transaction is open", isPresented: $confirmingSnapshot, titleVisibility: .visible) {
            Button("Commit, then export") { Task { await finishTransaction(commit: true); exportSnapshot() } }
            Button("Export committed data only") { exportSnapshot() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("A snapshot holds committed data. Changes in the open transaction are not in it unless you commit first.")
        }
        .alert("Save SQL as", isPresented: $savingSQL) {
            TextField("report.sql", text: $sqlFileName).textInputAutocapitalization(.never).autocorrectionDisabled()
            Button("Save") { saveSQL() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Saved beside the database. A .sql file is text: run it here or with sqlite3 in the terminal.")
        }
        .overlay {
            if let busy {
                ProgressView(busy)
                    .padding(18)
                    .background(AppTheme.raised, in: RoundedRectangle(cornerRadius: 14))
            }
        }
        .overlay(alignment: .bottom) {
            if let toast {
                Label(toast, systemImage: "checkmark.circle.fill")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(AppTheme.primary)
                    .padding(.horizontal, 16).padding(.vertical, 11)
                    .background(AppTheme.raised, in: Capsule())
                    .overlay { Capsule().stroke(AppTheme.border) }
                    .shadow(color: .black.opacity(0.25), radius: 10, y: 4)
                    .padding(.bottom, 64)
                    .padding(.horizontal, 16)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .accessibilityIdentifier("database-toast")
            }
        }
        .animation(.snappy, value: toast)
    }

    // MARK: Header

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Menu {
                    ForEach(tables) { table in
                        Button {
                            select(table.name)
                        } label: {
                            Label(table.name, systemImage: table.kind == "view" ? "eye" : selected == table.name ? "checkmark" : "tablecells")
                        }
                    }
                    if !readOnly, database != nil {
                        Divider()
                        Button("New table…", systemImage: "plus") { openDesigner() }
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: table?.kind == "view" ? "eye" : "tablecells").foregroundStyle(AppTheme.blue)
                        Text(selected ?? "No tables")
                            .font(.system(size: 15, weight: .semibold, design: .monospaced))
                            .foregroundStyle(AppTheme.primary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        if table != nil {
                            Text(!appliedFilter.isEmpty ? "filtered" : total.map { "\($0.formatted()) row\($0 == 1 ? "" : "s")" } ?? "counting…")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(AppTheme.muted)
                                .fixedSize()
                        }
                        Image(systemName: "chevron.up.chevron.down").font(.system(size: 11, weight: .semibold)).foregroundStyle(AppTheme.muted)
                    }
                    .padding(.horizontal, 10).frame(height: 34)
                    .background(AppTheme.panel, in: RoundedRectangle(cornerRadius: 9))
                    .overlay { RoundedRectangle(cornerRadius: 9).stroke(AppTheme.border) }
                }
                .disabled(tables.isEmpty && (readOnly || database == nil))
                .accessibilityLabel("Table: \(selected ?? "none")")
                .accessibilityIdentifier("database-table-picker")
                Spacer(minLength: 4)
                Button {
                    readOnly.toggle()
                    open()
                } label: {
                    Image(systemName: readOnly ? "lock.fill" : "lock.open")
                        .foregroundStyle(readOnly ? AppTheme.amber : AppTheme.muted)
                        .frame(width: 36, height: 36)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.app)
                .disabled(inTransaction)
                .accessibilityLabel(readOnly ? "Read only. Unlock to edit" : "Editing. Lock to read only")
                .accessibilityIdentifier("database-lock")
                Button { reload() } label: {
                    Image(systemName: "arrow.clockwise").frame(width: 36, height: 36).contentShape(Rectangle())
                }
                .buttonStyle(.app)
                .accessibilityLabel("Reload")
                actionsMenu
            }
            Picker("View", selection: $mode) {
                ForEach(Mode.allCases, id: \.self) { Text($0.rawValue) }
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("database-mode")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(AppTheme.rail)
    }

    private var actionsMenu: some View {
        Menu {
            if !readOnly, database != nil {
                Button("New table…", systemImage: "tablecells.badge.ellipsis") { openDesigner() }
                Button("Import data…", systemImage: "square.and.arrow.down") { importing = ImportRequest(into: nil) }
            }
            Menu {
                if let table = selected {
                    Section(table) {
                        ForEach(SQLiteDatabase.ExportFormat.allCases, id: \.self) { format in
                            Button(format.rawValue) { exportTable(table, format: format) }
                        }
                        if self.table?.kind == "table" {
                            Button("SQL") { exportSQL(tables: [table], name: table) }
                        }
                    }
                }
                Section("The whole database") {
                    Button("SQL script") {
                        exportSQL(tables: nil, name: ((path as NSString).lastPathComponent as NSString).deletingPathExtension)
                    }
                    Button("Database file…") {
                        if inTransaction { confirmingSnapshot = true } else { exportSnapshot() }
                    }
                }
            } label: {
                Label("Export", systemImage: "square.and.arrow.up")
            }
            Divider()
            Button("Use from Python", systemImage: "chevron.left.forwardslash.chevron.right") { showingPython = true }
            Button("Check integrity", systemImage: "checkmark.shield") { checkIntegrity() }
            Button("Open in the terminal", systemImage: "terminal") {
                model.panel = .terminal
                model.runTerminal("sqlite3 \(shellQuoted(path))")
            }
        } label: {
            Image(systemName: "ellipsis.circle").frame(width: 36, height: 36).contentShape(Rectangle())
        }
        .accessibilityLabel("Database actions")
        .accessibilityIdentifier("database-actions")
    }

    private var transactionBar: some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.circle.fill").foregroundStyle(AppTheme.amber)
            Text("A transaction is open. Other connections, Python included, see these changes after Commit.")
                .font(.system(size: 13))
                .foregroundStyle(AppTheme.primary)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button("Roll back") { Task { await finishTransaction(commit: false) } }
                .font(.system(size: 13, weight: .semibold))
                .accessibilityIdentifier("database-rollback")
            Button("Commit") { Task { await finishTransaction(commit: true) } }
                .font(.system(size: 13, weight: .bold))
                .accessibilityIdentifier("database-commit")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(AppTheme.amber.opacity(0.14))
    }

    // MARK: Data

    private var canEdit: Bool { !readOnly && identity.isEditable }

    private var dataPane: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(AppTheme.muted)
                TextField("Filter rows", text: $filter)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.search)
                    .onSubmit { applyFilter() }
                    .accessibilityIdentifier("database-filter")
                if !filter.isEmpty || !appliedFilter.isEmpty {
                    Button { filter = ""; applyFilter() } label: { Image(systemName: "xmark.circle.fill") }
                        .foregroundStyle(AppTheme.muted)
                        .accessibilityLabel("Clear filter")
                }
                if canEdit {
                    Menu {
                        Button("New row…", systemImage: "plus.rectangle") { editing = RowEdit.insert(columns: columns) }
                            .accessibilityIdentifier("database-add-row")
                        Button("Sample rows…", systemImage: "wand.and.stars") { sampling = true }
                            .accessibilityIdentifier("database-sample-rows")
                        Button("Paste or import rows…", systemImage: "doc.on.clipboard") { importing = ImportRequest(into: selected) }
                            .accessibilityIdentifier("database-import-rows")
                    } label: {
                        Image(systemName: "plus.circle.fill")
                            .font(.system(size: 22))
                            .foregroundStyle(AppTheme.blue)
                            .frame(width: 40, height: 36)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel("Add rows")
                    .accessibilityIdentifier("database-add")
                }
            }
            .font(.system(size: 15))
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            Rectangle().fill(AppTheme.border).frame(height: 1)
            if let reason = readOnly ? nil : identity.readOnlyReason, table != nil {
                Label(reason, systemImage: "lock")
                    .font(.system(size: 12.5))
                    .foregroundStyle(AppTheme.muted)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 12).padding(.vertical, 6)
            }
            if let failure {
                Text(failure).font(.system(size: 13, design: .monospaced)).foregroundStyle(AppTheme.coralInk).padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            SQLiteResultGrid(
                result: page.result,
                sortColumn: sortColumn,
                ascending: ascending,
                onSort: sort,
                onTap: { index in startEditing(index) },
                onDuplicate: canEdit ? { index in duplicateRow(index) } : nil,
                onDelete: canEdit ? { index in confirming = .deleteRow(index) } : nil
            )
            .overlay(alignment: .top) {
                if loading { ProgressView().padding(8) }
            }
            pager
        }
    }

    private var pager: some View {
        let shown = page.result.rows.count
        let hasNext = shown == Self.pageSize && (total.map { offset + shown < $0 } ?? true)
        return HStack(spacing: 4) {
            pagerButton("chevron.left.2", "First page", enabled: offset > 0) { go(to: 0) }
            pagerButton("chevron.left", "Previous page", enabled: offset > 0) { go(to: max(0, offset - Self.pageSize)) }
            Spacer(minLength: 2)
            Text(shown == 0 ? "No rows" + (appliedFilter.isEmpty ? "" : " match") : "\((offset + 1).formatted())–\((offset + shown).formatted()) of \(total.map { $0.formatted() } ?? "…")" + (appliedFilter.isEmpty ? "" : " matching"))
                .font(.system(size: 13, weight: .medium, design: .monospaced))
                .foregroundStyle(AppTheme.secondary)
                .accessibilityIdentifier("database-page")
            Spacer(minLength: 2)
            pagerButton("chevron.right", "Next page", enabled: hasNext) { go(to: offset + Self.pageSize) }
            pagerButton("chevron.right.2", "Last page", enabled: hasNext && total != nil) {
                if let total { go(to: max(0, (total - 1) / Self.pageSize * Self.pageSize)) }
            }
        }
        .padding(.horizontal, 8)
        .frame(height: 44)
        .background(AppTheme.rail)
        .overlay(alignment: .top) { Rectangle().fill(AppTheme.border).frame(height: 1) }
    }

    private func pagerButton(_ symbol: String, _ label: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .semibold))
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.app)
        .disabled(!enabled || loading)
        .accessibilityLabel(label)
    }

    // MARK: Schema

    private var schemaPane: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if let table {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            schemaTag(table.kind == "table" ? "TABLE" : table.kind.uppercased())
                            if table.withoutRowID { schemaTag("WITHOUT ROWID") }
                            if table.strict { schemaTag("STRICT") }
                        }
                        Text(identityDescription)
                            .font(.system(size: 13))
                            .foregroundStyle(AppTheme.secondary)
                        Text(database?.foreignKeysEnforced == true
                             ? "Foreign keys are enforced on this connection."
                             : "Foreign keys are not enforced on this connection.")
                            .font(.system(size: 13))
                            .foregroundStyle(database?.foreignKeysEnforced == true ? AppTheme.secondary : AppTheme.coralInk)
                    }
                    if !readOnly { structureTools(table) }
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(columns) { column in
                            columnItem(column, table: table)
                            Rectangle().fill(AppTheme.border).frame(height: 1)
                        }
                    }
                    .background(AppTheme.panel, in: RoundedRectangle(cornerRadius: 10))
                    .overlay { RoundedRectangle(cornerRadius: 10).stroke(AppTheme.border) }
                    if !readOnly, table.kind == "table" {
                        Text("Tap a column to change its type, rename it, index it or delete it.")
                            .font(.system(size: 12.5))
                            .foregroundStyle(AppTheme.muted)
                    }
                    if !foreignKeys.isEmpty {
                        Text("Foreign keys").sectionLabel()
                        ForEach(foreignKeys) { key in
                            Text("(\(key.from.joined(separator: ", "))) → \(key.table)(\(key.to.map { $0.isEmpty ? "primary key" : $0 }.joined(separator: ", ")))  on delete \(key.onDelete.lowercased()), on update \(key.onUpdate.lowercased())")
                                .font(.system(size: 12.5, design: .monospaced))
                                .textSelection(.enabled)
                        }
                    }
                    if !indexes.isEmpty || (!readOnly && table.kind == "table") {
                        Text("Indexes").sectionLabel()
                        if indexes.isEmpty {
                            Text("None yet. An index makes searching, sorting and joining by its columns fast.")
                                .font(.system(size: 13))
                                .foregroundStyle(AppTheme.muted)
                        }
                        ForEach(indexes) { index in
                            if !readOnly, index.origin == "c" {
                                Menu {
                                    Section(index.name) {
                                        if let sql = index.sql {
                                            Button("Open in SQL", systemImage: "chevron.left.forwardslash.chevron.right") { query = sql + ";"; mode = .sql }
                                        }
                                        Button("Delete index…", systemImage: "trash", role: .destructive) { confirming = .dropIndex(index.name) }
                                    }
                                } label: {
                                    indexRow(index, menu: true)
                                }
                                .accessibilityIdentifier("schema-index-\(index.name)")
                            } else {
                                indexRow(index, menu: false)
                            }
                        }
                    }
                    HStack {
                        Text("CREATE statement").sectionLabel()
                        Spacer()
                        Button("Open in SQL") {
                            query = table.sql + ";"
                            mode = .sql
                        }
                        .font(.system(size: 13, weight: .semibold))
                        .accessibilityIdentifier("schema-open-sql")
                    }
                    HighlightedCode(source: table.sql, path: "schema.sql", fontSize: 12.5)
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(AppTheme.panel, in: RoundedRectangle(cornerRadius: 10))
                }
            }
            .padding(12)
        }
    }

    /// Add column, Add index, and what can be done to the whole table.
    private func structureTools(_ table: SQLiteTable) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                if table.kind == "table" {
                    Button { openAddColumn() } label: { toolLabel("Add column", "plus") }
                        .buttonStyle(.app)
                        .accessibilityIdentifier("schema-add-column")
                    Button { indexing = IndexRequest(columns: []) } label: { toolLabel("Add index", "bolt") }
                        .buttonStyle(.app)
                        .accessibilityIdentifier("schema-add-index")
                }
                Menu {
                    if table.kind == "table" {
                        Button("Rename…", systemImage: "pencil") { ask(.renameTable(table.name), suggesting: table.name) }
                        Button("Duplicate…", systemImage: "plus.square.on.square") { ask(.duplicateTable(table.name), suggesting: table.name + "_copy") }
                        Button("Sample rows…", systemImage: "wand.and.stars") { sampling = true }
                        Divider()
                        Button("Delete all rows…", systemImage: "eraser", role: .destructive) { confirming = .emptyTable(table.name) }
                    }
                    Button(table.kind == "view" ? "Delete view…" : "Delete table…", systemImage: "trash", role: .destructive) { confirming = .dropTable(table) }
                } label: {
                    toolLabel(table.kind == "view" ? "View" : "Table", "ellipsis.circle")
                }
                .accessibilityIdentifier("schema-table-menu")
            }
        }
    }

    private func toolLabel(_ title: String, _ symbol: String) -> some View {
        Label(title, systemImage: symbol)
            .font(.system(size: 13.5, weight: .semibold))
            .foregroundStyle(AppTheme.primary)
            .padding(.horizontal, 12)
            .frame(height: 34)
            .background(AppTheme.panel, in: Capsule())
            .overlay { Capsule().stroke(AppTheme.border) }
    }

    @ViewBuilder
    private func columnItem(_ column: SQLiteColumn, table: SQLiteTable) -> some View {
        if !readOnly, table.kind == "table" {
            Menu {
                Section(column.name) {
                    Button("Change type or rules…", systemImage: "slider.horizontal.3") { editingColumn = column }
                    Button("Rename…", systemImage: "pencil") { ask(.renameColumn(table: table.name, column: column.name), suggesting: column.name) }
                    Button("Add an index on it…", systemImage: "bolt") { indexing = IndexRequest(columns: [column.name]) }
                    Button("Copy name", systemImage: "doc.on.doc") {
                        UIPasteboard.general.string = column.name
                        show("Copied \(column.name).")
                    }
                    Button("Delete column…", systemImage: "trash", role: .destructive) { confirming = .dropColumn(table: table.name, column: column.name) }
                }
            } label: {
                columnRow(column, menu: true)
            }
            .accessibilityIdentifier("schema-column-\(column.name)")
        } else {
            columnRow(column, menu: false)
        }
    }

    private func indexRow(_ index: SQLiteIndex, menu: Bool) -> some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 2) {
                Text("\(index.name)\(index.unique ? "  ·  unique" : "")\(index.origin == "pk" ? "  ·  primary key" : index.origin == "u" ? "  ·  from UNIQUE" : "")")
                    .font(.system(size: 12.5, weight: .semibold, design: .monospaced))
                    .foregroundStyle(AppTheme.primary)
                Text("(" + index.columns.joined(separator: ", ") + ")")
                    .font(.system(size: 12.5, design: .monospaced))
                    .foregroundStyle(AppTheme.secondary)
            }
            Spacer(minLength: 4)
            if menu { Image(systemName: "ellipsis").foregroundStyle(AppTheme.muted).padding(.top, 3) }
        }
        .contentShape(Rectangle())
        .multilineTextAlignment(.leading)
    }

    private var identityDescription: String {
        switch identity {
        case .rowid: "Rows are edited by their rowid."
        case let .primaryKey(columns): "Rows are edited by their primary key (\(columns.joined(separator: ", ")))."
        case let .none(reason): reason
        }
    }

    private func schemaTag(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 10.5, weight: .bold, design: .monospaced))
            .foregroundStyle(AppTheme.violet)
            .padding(.horizontal, 6).padding(.vertical, 3)
            .background(AppTheme.violet.opacity(0.12), in: RoundedRectangle(cornerRadius: 5))
    }

    private func columnRow(_ column: SQLiteColumn, menu: Bool) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 8) {
                Image(systemName: column.primaryKey > 0 ? "key.fill" : column.isGenerated ? "function" : "circle.fill")
                    .font(.system(size: column.primaryKey > 0 || column.isGenerated ? 11 : 5))
                    .foregroundStyle(column.primaryKey > 0 ? AppTheme.amber : AppTheme.muted)
                    .frame(width: 14)
                Text(column.name)
                    .font(.system(size: 14, weight: .semibold, design: .monospaced))
                    .foregroundStyle(AppTheme.primary)
                Spacer()
                Text(column.type.isEmpty ? "any" : column.type)
                    .font(.system(size: 12, design: .monospaced)).foregroundStyle(AppTheme.violet)
                if menu {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(AppTheme.muted)
                        .frame(width: 18)
                }
            }
            let details = [
                column.primaryKey > 0 ? (identity.keyExpressions.count > 1 || columns.filter { $0.primaryKey > 0 }.count > 1 ? "primary key, part \(column.primaryKey)" : "primary key") : nil,
                column.notNull ? "NOT NULL" : nil,
                column.defaultValue.map { "default \($0)" },
                column.isGenerated ? (column.hidden == 3 ? "generated, stored" : "generated, virtual") : nil,
                foreignKeys.first { $0.from.contains(column.name) }.map { "references \($0.table)" },
            ].compactMap { $0 }
            if !details.isEmpty {
                Text(details.joined(separator: "  ·  "))
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(AppTheme.muted)
                    .padding(.leading, 22)
            }
        }
        .padding(.vertical, 9)
        .padding(.horizontal, 12)
        .contentShape(Rectangle())
        .multilineTextAlignment(.leading)
    }

    // MARK: SQL

    private var sqlFiles: [String] {
        var found: [String] = []
        func walk(_ nodes: [FileNode]) {
            for node in nodes {
                if node.isDirectory { walk(node.children) } else if node.name.lowercased().hasSuffix(".sql") { found.append(node.path) }
            }
        }
        walk(model.tree)
        return found
    }

    /// The selected text, when there is a selection: Run runs only that.
    private var selectedSQL: String? {
        let text = query as NSString
        guard sqlSelection.length > 0, NSMaxRange(sqlSelection) <= text.length else { return nil }
        let picked = text.substring(with: sqlSelection)
        return picked.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : picked
    }

    private var showsResult: Bool { lastRun?.result.isQuery == true }

    private var sqlPane: some View {
        VStack(spacing: 0) {
            SyntaxCodeEditor(
                text: $query,
                cursorOffset: $sqlCursor,
                filePath: path + ".query.sql",
                isEditable: true,
                onSelectionChange: { sqlSelection = $0 },
                tracksTyping: false,
                wrapsLines: true,
                navigationTarget: nil,
                keyboardBridge: sqlKeys,
                onRequestCompletion: {},
                textViewIdentifier: "database-sql"
            )
            .environment(\.codeEditorChrome, CodeEditorChrome())
            .frame(minHeight: 120, maxHeight: showsResult ? 200 : .infinity)
            .overlay(alignment: .topLeading) {
                if query.isEmpty {
                    Text("SELECT * FROM \(selected.map { SQLiteDDL.name($0) } ?? "table") LIMIT 20;")
                        .font(.system(size: 14, design: .monospaced))
                        .foregroundStyle(AppTheme.muted)
                        .padding(.leading, 54).padding(.top, 16)
                        .allowsHitTesting(false)
                }
            }
            Rectangle().fill(AppTheme.border).frame(height: 1)
            if !tables.isEmpty { namesBar }
            HStack(spacing: 6) {
                Menu {
                    if history.isEmpty { Text("Nothing run yet") }
                    ForEach(history, id: \.self) { item in
                        Button(item.count > 80 ? String(item.prefix(80)) + "…" : item) { query = item }
                    }
                } label: {
                    Image(systemName: "clock.arrow.circlepath").frame(width: 40, height: 40).contentShape(Rectangle())
                }
                .accessibilityLabel("History")
                Menu {
                    let templates = SQLiteDDL.templates(table: selected, columns: columns, foreignKeys: foreignKeys, withoutRowID: table?.withoutRowID ?? false)
                    Section("Rows") {
                        ForEach(templates.prefix(7)) { template in
                            Button(template.title, systemImage: template.symbol) { insertTemplate(template.sql) }
                        }
                    }
                    Section("Structure") {
                        ForEach(templates.dropFirst(7)) { template in
                            Button(template.title, systemImage: template.symbol) { insertTemplate(template.sql) }
                        }
                    }
                } label: {
                    Image(systemName: "text.badge.plus").frame(width: 40, height: 40).contentShape(Rectangle())
                }
                .accessibilityLabel("Insert a statement")
                .accessibilityIdentifier("database-templates")
                Menu {
                    Button("Save as .sql…", systemImage: "square.and.arrow.down") {
                        sqlFileName = ((path as NSString).lastPathComponent as NSString).deletingPathExtension + ".sql"
                        savingSQL = true
                    }
                    .disabled(query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    if !sqlFiles.isEmpty {
                        Menu("Open from the project") {
                            ForEach(sqlFiles, id: \.self) { file in
                                Button(file) { openSQL(file) }
                            }
                        }
                    }
                    if lastRun?.result.isQuery == true, lastRun?.failure == nil {
                        Menu("Export result") {
                            ForEach(SQLiteDatabase.ExportFormat.allCases, id: \.self) { format in
                                Button("As \(format.rawValue)") { exportResult(format: format) }
                            }
                        }
                    }
                    Button("Clear", systemImage: "xmark.circle") { query = "" }
                        .disabled(query.isEmpty)
                } label: {
                    Image(systemName: "doc.text").frame(width: 40, height: 40).contentShape(Rectangle())
                }
                .accessibilityLabel("SQL files")
                Spacer()
                if running {
                    Button {
                        database?.interrupt()
                    } label: {
                        Label("Stop", systemImage: "stop.fill")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 14).frame(height: 34)
                            .background(AppTheme.coral, in: Capsule())
                    }
                    .buttonStyle(.app)
                    .accessibilityIdentifier("database-stop")
                } else {
                    Button {
                        runQuery()
                    } label: {
                        Label(selectedSQL == nil ? "Run" : "Run selection", systemImage: "play.fill")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(AppTheme.onRun)
                            .padding(.horizontal, 14).frame(height: 34)
                            .background(AppTheme.run, in: Capsule())
                    }
                    .buttonStyle(.app)
                    .disabled(query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || database == nil)
                    .accessibilityIdentifier("database-run")
                }
            }
            .padding(.horizontal, 8).padding(.vertical, 2)
            if let lastRun {
                Text(runSummary(lastRun))
                    .font(.system(size: 13, design: .monospaced))
                    .foregroundStyle(lastRun.failure == nil ? AppTheme.muted : AppTheme.coralInk)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 12).padding(.bottom, 8)
                    .textSelection(.enabled)
                    .accessibilityIdentifier("database-run-status")
            }
            Rectangle().fill(AppTheme.border).frame(height: 1)
            if let lastRun, lastRun.result.isQuery {
                SQLiteResultGrid(result: lastRun.result, onTap: nil)
            }
        }
    }

    /// Table and column names, a tap from the editor.
    private var namesBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(tables) { item in
                    nameChip(item.name, symbol: item.kind == "view" ? "eye" : "tablecells", tint: AppTheme.blue)
                }
                if !columns.isEmpty {
                    Rectangle().fill(AppTheme.border).frame(width: 1, height: 18).padding(.horizontal, 2)
                    ForEach(columns) { column in
                        nameChip(column.name, symbol: nil, tint: AppTheme.violet)
                    }
                }
            }
            .padding(.horizontal, 10)
        }
        .frame(height: 42)
        .accessibilityIdentifier("database-names")
    }

    private func nameChip(_ name: String, symbol: String?, tint: Color) -> some View {
        Button {
            sqlKeys.insertSymbol(SQLiteDDL.name(name))
        } label: {
            HStack(spacing: 4) {
                if let symbol { Image(systemName: symbol).font(.system(size: 11, weight: .semibold)).foregroundStyle(tint) }
                Text(name)
                    .font(.system(size: 13, weight: .medium, design: .monospaced))
                    .foregroundStyle(symbol == nil ? tint : AppTheme.primary)
                    .lineLimit(1)
            }
            .padding(.horizontal, 10)
            .frame(height: 30)
            .background(AppTheme.panel, in: Capsule())
            .overlay { Capsule().stroke(AppTheme.border) }
        }
        .buttonStyle(.app)
        .accessibilityLabel("Insert \(name)")
    }

    private func insertTemplate(_ sql: String) {
        let kept = query.replacingOccurrences(of: #"\s+$"#, with: "", options: .regularExpression)
        query = kept.isEmpty ? sql : kept + "\n\n" + sql
    }

    private func runSummary(_ run: SQLiteScriptOutcome) -> String {
        let time = run.elapsed < .milliseconds(1) ? "under 1 ms" : run.elapsed.formatted(.units(allowed: [.seconds, .milliseconds], width: .abbreviated, maximumUnitCount: 2))
        var parts: [String] = []
        if let failure = run.failure {
            if run.stopped {
                parts.append("Stopped in statement \(run.failedStatement ?? 1). SQLite undid that statement.")
            } else {
                parts.append((run.statements > 1 || (run.failedStatement ?? 1) > 1 ? "Statement \(run.failedStatement ?? 1) failed: " : "") + failure)
            }
            if (run.failedStatement ?? 1) > 1 { parts.append("The statements before it ran.") }
        } else if run.result.isQuery {
            let shown = run.result.rows.count
            if run.result.truncated {
                parts.append(run.result.returned.map { "\($0.formatted()) rows returned; the first \(shown) shown" } ?? "The first \(shown) rows shown; there are more")
            } else {
                parts.append("\(shown) row\(shown == 1 ? "" : "s")")
            }
            if run.result.changes > 0 { parts.append("\(run.result.changes) changed") }
        } else {
            parts.append("Done. \(run.result.changes) row\(run.result.changes == 1 ? "" : "s") changed")
        }
        if run.statements > 1 { parts.append("\(run.statements) statements") }
        parts.append(time)
        if run.inTransaction { parts.append("transaction open") }
        return parts.joined(separator: " · ")
    }

    // MARK: Loading

    private func open() {
        database?.close()
        reader?.close()
        database = nil
        reader = nil
        let url = model.fileURL(path)
        do {
            database = try SQLiteDatabase(url: url, readOnly: readOnly)
            reader = try? SQLiteDatabase(url: url, readOnly: true)
            openFailure = nil
            history = SQLHistory.load(model: model, path: path)
            reload()
        } catch {
            openFailure = error.localizedDescription
        }
    }

    private func reload() {
        guard let database else { return }
        Task {
            do {
                let (found, open) = try await database.perform { db in (try db.tables(), db.inTransaction) }
                tables = found
                inTransaction = open
                if selected == nil || !found.contains(where: { $0.name == selected }) {
                    selected = found.first(where: { $0.kind == "table" && !$0.name.hasPrefix("django_") && !$0.name.hasPrefix("auth_") })?.name ?? found.first?.name
                    offset = 0
                }
                failure = nil
                await loadTable()
            } catch {
                failure = error.localizedDescription
            }
        }
    }

    private func loadTable() async {
        guard let database, let table else {
            page = SQLitePage()
            columns = []
            total = 0
            return
        }
        let token = UUID()
        loadToken = token
        loading = true
        let name = table.name
        let filter = appliedFilter, sortColumn = sortColumn, ascending = ascending, offset = offset
        do {
            let loaded = try await database.perform { db in
                let columns = try db.columns(of: name)
                let identity = SQLiteRowIdentity.of(table, columns: columns)
                let keys = (try? db.foreignKeys(of: name)) ?? []
                let indexes = (try? db.indexes(of: name)) ?? []
                let request = SQLitePageRequest(table: table, identity: identity, columns: columns, filter: filter,
                                                sortColumn: sortColumn, ascending: ascending, offset: offset, limit: Self.pageSize)
                return (request, try db.page(request), keys, indexes, db.inTransaction)
            }
            guard token == loadToken else { return }
            columns = loaded.0.columns
            identity = loaded.0.identity
            page = loaded.1
            foreignKeys = loaded.2
            indexes = loaded.3
            inTransaction = loaded.4
            loading = false
            failure = nil
            total = nil
            // Counted apart from the page, so a large table opens at once. An open
            // transaction is only visible to its own connection.
            let counter = loaded.4 ? database : (reader ?? database)
            let request = loaded.0
            let counted = try? await counter.perform { try $0.count(request) }
            guard token == loadToken else { return }
            total = counted
            if let counted, offset > 0, offset >= counted {
                self.offset = max(0, (counted - 1) / Self.pageSize * Self.pageSize)
                await loadTable()
            }
        } catch {
            guard token == loadToken else { return }
            loading = false
            page = SQLitePage()
            failure = error.localizedDescription
        }
    }

    private func select(_ name: String) {
        selected = name
        filter = ""
        appliedFilter = ""
        sortColumn = nil
        ascending = true
        offset = 0
        Task { await loadTable() }
    }

    private func applyFilter() {
        appliedFilter = filter.trimmingCharacters(in: .whitespaces)
        offset = 0
        Task { await loadTable() }
    }

    private func go(to newOffset: Int) {
        offset = newOffset
        Task { await loadTable() }
    }

    private func sort(_ column: String) {
        if sortColumn == column {
            if ascending { ascending = false } else { sortColumn = nil; ascending = true }
        } else {
            sortColumn = column
            ascending = true
        }
        offset = 0
        Task { await loadTable() }
    }

    // MARK: SQL actions

    private func runQuery() {
        guard let database else { return }
        let sql = selectedSQL ?? query
        sqlKeys.dismissKeyboard()
        running = true
        Task {
            let outcome = (try? await database.perform { $0.runScript(sql, limit: Self.previewLimit) }) ?? SQLiteScriptOutcome(failure: "The database was closed.")
            running = false
            lastRun = outcome
            lastSQL = sql
            inTransaction = outcome.inTransaction
            history = SQLHistory.record(sql, model: model, path: path)
            model.reloadTree()
            reload()
        }
    }

    private func finishTransaction(commit: Bool) async {
        guard let database else { return }
        do {
            _ = try await database.perform { try $0.execute(commit ? "COMMIT" : "ROLLBACK") }
        } catch {
            notice = Notice(title: commit ? "Could not commit" : "Could not roll back", message: error.localizedDescription)
        }
        reload()
    }

    private func openSQL(_ file: String) {
        guard let data = try? Data(contentsOf: model.fileURL(file)), let text = String(data: data, encoding: .utf8) else {
            notice = Notice(title: "Could not open \(file)", message: "It is not UTF-8 text.")
            return
        }
        query = text
    }

    private func saveSQL() {
        var name = sqlFileName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, !name.contains("/") else { return }
        if !name.lowercased().hasSuffix(".sql") { name += ".sql" }
        let folder = (path as NSString).deletingLastPathComponent
        let relative = folder.isEmpty ? name : "\(folder)/\(name)"
        guard !FileManager.default.fileExists(atPath: model.fileURL(relative).path) else {
            notice = Notice(title: "\(relative) already exists", message: "Choose another name.")
            return
        }
        do {
            try query.write(to: model.fileURL(relative), atomically: true, encoding: .utf8)
            model.reloadTree()
            model.refreshGit()
        } catch {
            notice = Notice(title: "Could not save", message: error.localizedDescription)
        }
    }

    private func exportResult(format: SQLiteDatabase.ExportFormat) {
        let sql = lastSQL
        let name = (((path as NSString).lastPathComponent as NSString).deletingPathExtension) + "-result"
        export(name: name, fileExtension: format.fileExtension) { db, url in try db.export(sql, format: format, to: url) }
    }

    private func exportTable(_ name: String, format: SQLiteDatabase.ExportFormat) {
        export(name: name, fileExtension: format.fileExtension) { db, url in try db.export("SELECT * FROM main.\(SQLiteDatabase.quote(name))", format: format, to: url) }
    }

    /// The schema and rows as a script: one table's, or the whole database's.
    private func exportSQL(tables only: [String]?, name: String) {
        export(name: name, fileExtension: "sql") { db, url in try db.dumpSQL(tables: only, to: url) }
    }

    private func export(name: String, fileExtension: String, _ work: @escaping @Sendable (SQLiteDatabase, URL) throws -> Int) {
        guard let source = inTransaction ? database : (reader ?? database) else { return }
        busy = "Exporting…"
        Task {
            defer { busy = nil }
            do {
                let url = try await source.perform { db in
                    let folder = FileManager.default.temporaryDirectory.appending(path: "exports/\(UUID().uuidString)")
                    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                    let safe = name.replacingOccurrences(of: "/", with: "-")
                    let url = folder.appending(path: "\(safe).\(fileExtension)")
                    _ = try work(db, url)
                    return url
                }
                sharing = SharedFile(url: url)
            } catch {
                notice = Notice(title: "Could not export", message: error.localizedDescription)
            }
        }
    }

    private func exportSnapshot() {
        let url = model.fileURL(path)
        busy = "Making a snapshot…"
        Task {
            defer { busy = nil }
            do {
                sharing = SharedFile(url: try await DatabaseSnapshot.make(of: url))
            } catch {
                notice = Notice(title: "Could not make a snapshot", message: error.localizedDescription)
            }
        }
    }

    private func checkIntegrity() {
        guard let checker = reader ?? database else { return }
        busy = "Checking…"
        Task {
            defer { busy = nil }
            do {
                let lines = try await checker.perform { try $0.integrityCheck() }
                if lines == ["ok"] {
                    notice = Notice(title: "No problems found", message: "SQLite's integrity check read every page and index of \((path as NSString).lastPathComponent) and found nothing wrong.")
                } else {
                    notice = Notice(title: "Problems found", message: lines.prefix(20).joined(separator: "\n"))
                }
            } catch {
                notice = Notice(title: "Could not check", message: error.localizedDescription)
            }
        }
    }

    // MARK: Structure

    private func show(_ message: String) {
        toast = message
        Task {
            // Long enough to read: a longer message stays longer.
            try? await Task.sleep(for: .seconds(max(2.6, Double(message.count) / 22)))
            if toast == message { toast = nil }
        }
    }

    /// Every table's columns, for the reference pickers.
    private func loadSchemaColumns() async {
        guard let database else { return }
        let names = tables.filter { $0.kind == "table" }.map(\.name)
        schemaColumns = (try? await database.perform { db in
            Dictionary(names.compactMap { name in (try? db.columns(of: name)).map { (name, $0) } }, uniquingKeysWith: { first, _ in first })
        }) ?? [:]
    }

    private func openDesigner() {
        Task {
            await loadSchemaColumns()
            designing = true
        }
    }

    private func openAddColumn() {
        Task {
            await loadSchemaColumns()
            addingColumn = true
        }
    }

    private func addSampleTables() {
        Task {
            if let message = await runChange(SQLiteSamples.equipment, then: {
                selected = "equipment"
                show("Added locations, equipment and checkouts.")
            }) {
                notice = Notice(title: "Could not add the sample tables", message: message)
            }
        }
    }

    /// Runs structure changes as one unit, keeps them in History, and reloads.
    /// Returns what went wrong, or nil.
    @discardableResult
    private func runChange(_ sql: String, then done: () -> Void = {}) async -> String? {
        guard let database else { return "The database is closed." }
        do {
            try await database.perform { try $0.change(sql) }
            history = SQLHistory.record(sql, model: model, path: path)
            done()
            reload()
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    private func ask(_ request: NamePrompt, suggesting name: String) {
        promptText = name
        prompt = request
    }

    private func finish(_ request: NamePrompt, withRows: Bool) {
        let name = promptText.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return }
        Task {
            let failure: String?
            switch request {
            case let .renameTable(table):
                guard name != table else { return }
                failure = await runChange(SQLiteDDL.renameTable(table, to: name)) {
                    selected = name
                    show("Renamed to \(name).")
                }
            case let .renameColumn(table, column):
                guard name != column else { return }
                failure = await runChange(SQLiteDDL.renameColumn(table, column, to: name)) { show("Renamed to \(name).") }
            case let .duplicateTable(table):
                guard let database else { return }
                do {
                    try await database.perform { try $0.duplicateTable(table, as: name, withRows: withRows) }
                    selected = name
                    reload()
                    show("Made \(name).")
                    failure = nil
                } catch {
                    failure = error.localizedDescription
                }
            }
            if let failure { notice = Notice(title: request.title, message: failure) }
        }
    }

    private var confirmationTitle: String {
        switch confirming {
        case let .dropTable(table)?: "Delete \(table.name)?"
        case let .emptyTable(table)?: "Delete every row of \(table)?"
        case let .dropColumn(_, column)?: "Delete the column \(column)?"
        case let .dropIndex(index)?: "Delete the index \(index)?"
        case .deleteRow?: "Delete this row?"
        case nil: ""
        }
    }

    private func confirmationAction(_ item: Confirmation) -> String {
        switch item {
        case let .dropTable(table): table.kind == "view" ? "Delete view" : "Delete table and its rows"
        case .emptyTable: "Delete all rows"
        case .dropColumn: "Delete column and its values"
        case .dropIndex: "Delete index"
        case .deleteRow: "Delete row"
        }
    }

    private func confirmationMessage(_ item: Confirmation) -> String {
        let undo = inTransaction ? "A transaction is open, so Roll back can still undo it." : "This cannot be undone. Export a snapshot first to keep a copy."
        return switch item {
        case let .dropTable(table): table.kind == "view" ? "The view goes; the tables it reads from stay." : "The table, its rows, its indexes and its triggers go. \(undo)"
        case .emptyTable: "The table and its columns stay. \(undo)"
        case .dropColumn: "SQLite refuses if the column is part of a key, an index, a reference or a UNIQUE rule. \(undo)"
        case .dropIndex: "No data is lost: queries that used it only get slower."
        case .deleteRow: undo
        }
    }

    private func confirm(_ item: Confirmation) {
        Task {
            var failure: String?
            switch item {
            case let .dropTable(table):
                failure = await runChange(SQLiteDDL.drop(table)) {
                    selected = nil
                    show("Deleted \(table.name).")
                }
            case let .emptyTable(table):
                failure = await runChange(SQLiteDDL.empty(table)) { offset = 0; show("Deleted every row of \(table).") }
            case let .dropColumn(table, column):
                failure = await runChange(SQLiteDDL.dropColumn(table, column)) { show("Deleted \(column).") }
            case let .dropIndex(index):
                failure = await runChange(SQLiteDDL.dropIndex(index)) { show("Deleted \(index).") }
            case let .deleteRow(index):
                guard index < page.keys.count, let key = page.keys[index], let database, let name = selected else {
                    failure = identity.readOnlyReason ?? "This row cannot be deleted here."
                    break
                }
                let identity = identity
                do {
                    try await database.perform { try $0.delete(table: name, identity: identity, key: key) }
                    reload()
                    show("Row deleted.")
                } catch {
                    failure = error.localizedDescription
                }
            }
            if let failure { notice = Notice(title: "Could not do that", message: failure) }
        }
    }

    private func duplicateRow(_ index: Int) {
        guard index < page.keys.count, let key = page.keys[index], let database, let table else {
            notice = Notice(title: "Could not duplicate", message: identity.readOnlyReason ?? "This row's key cannot be read back.")
            return
        }
        let columns = columns, identity = identity
        Task {
            do {
                try await database.perform { try $0.duplicateRow(table: table, columns: columns, identity: identity, key: key) }
                reload()
                show("Row duplicated.")
            } catch {
                notice = Notice(title: "Could not duplicate", message: error.localizedDescription)
            }
        }
    }

    // MARK: Editing

    private func startEditing(_ index: Int) {
        guard index < page.result.rows.count else { return }
        let row = page.result.rows[index]
        var values: [String: SQLiteValue] = [:]
        for (column, value) in zip(page.result.columns, row) where values[column] == nil {
            values[column] = value
        }
        let key = index < page.keys.count ? page.keys[index] : nil
        editing = RowEdit.update(columns: columns, values: values, key: key)
    }

    private func save(_ edit: RowEdit) async -> String? {
        guard let database, let table = selected else { return "No table" }
        let identity = identity
        do {
            let values = try edit.values(columns: columns)
            switch edit.operation {
            case .insert:
                try await database.perform { try $0.insert(table: table, values: values) }
            case let .update(key):
                guard let key else { return identity.readOnlyReason ?? "This row cannot be changed here." }
                try await database.perform { try $0.update(table: table, identity: identity, key: key, values: values) }
            }
            reload()
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    private func delete(_ edit: RowEdit) async -> String? {
        guard let database, let table = selected, case let .update(key?) = edit.operation else { return "This row cannot be deleted here" }
        let identity = identity
        do {
            try await database.perform { try $0.delete(table: table, identity: identity, key: key) }
            reload()
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    private func exportBlob(_ edit: RowEdit, _ column: String) async -> Result<URL, Error> {
        guard let database, let table = selected, case let .update(key?) = edit.operation else {
            return .failure(SQLiteFailure(message: "This value cannot be read back here."))
        }
        let identity = identity
        do {
            let url = try await database.perform { db in
                let data = try db.blob(table: table, column: column, identity: identity, key: key)
                let folder = FileManager.default.temporaryDirectory.appending(path: "blobs/\(UUID().uuidString)")
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                let url = folder.appending(path: "\(table)-\(column).\(BlobKind.fileExtension(data))".replacingOccurrences(of: "/", with: "-"))
                try data.write(to: url)
                return url
            }
            return .success(url)
        } catch {
            return .failure(error)
        }
    }

    private func shellQuoted(_ text: String) -> String {
        text.contains(where: { " '\"$\\".contains($0) }) ? "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'" : text
    }
}

/// The SQL a database ran lately, kept in the project's .pythilo folder.
enum SQLHistory {
    private static func url(_ model: WorkspaceModel) -> URL {
        model.project.url.appending(path: ".pythilo/sql-history.json")
    }

    @MainActor
    static func load(model: WorkspaceModel, path: String) -> [String] {
        guard let data = try? Data(contentsOf: url(model)),
              let all = try? JSONDecoder().decode([String: [String]].self, from: data) else { return [] }
        return all[path] ?? []
    }

    @MainActor
    static func record(_ sql: String, model: WorkspaceModel, path: String) -> [String] {
        let text = sql.trimmingCharacters(in: .whitespacesAndNewlines)
        var all = (try? Data(contentsOf: url(model))).flatMap { try? JSONDecoder().decode([String: [String]].self, from: $0) } ?? [:]
        var items = all[path] ?? []
        guard !text.isEmpty else { return items }
        items.removeAll { $0 == text }
        items.insert(text, at: 0)
        items = Array(items.prefix(30))
        all[path] = items
        try? FileManager.default.createDirectory(at: url(model).deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(all).write(to: url(model))
        return items
    }
}

/// Guesses a file extension for a blob from its first bytes.
enum BlobKind {
    static func fileExtension(_ data: Data) -> String {
        let start = [UInt8](data.prefix(12))
        func begins(_ bytes: [UInt8]) -> Bool { start.count >= bytes.count && Array(start.prefix(bytes.count)) == bytes }
        if begins([0x89, 0x50, 0x4E, 0x47]) { return "png" }
        if begins([0xFF, 0xD8, 0xFF]) { return "jpg" }
        if begins([0x47, 0x49, 0x46, 0x38]) { return "gif" }
        if begins([0x25, 0x50, 0x44, 0x46]) { return "pdf" }
        if begins([0x50, 0x4B, 0x03, 0x04]) { return "zip" }
        if start.count >= 12, Array(start[4..<8]) == [0x66, 0x74, 0x79, 0x70] { return "heic" }
        if begins(Array("SQLite format 3".utf8)) { return "sqlite" }
        return "bin"
    }
}

/// Rows and columns, scrolled both ways, with numbers to the right and NULL
/// told apart from an empty string. Tapping a header sorts by that column.
struct SQLiteResultGrid: View {
    let result: SQLiteResult
    var sortColumn: String?
    var ascending = true
    var onSort: ((String) -> Void)?
    let onTap: ((Int) -> Void)?
    var onDuplicate: ((Int) -> Void)?
    var onDelete: ((Int) -> Void)?

    private var widths: [CGFloat] {
        result.columns.indices.map { index in
            let longest = max(result.columns[index].count + (onSort == nil ? 0 : 2), result.rows.prefix(200).map { min($0[index].display.count, 40) }.max() ?? 0)
            return min(max(CGFloat(longest) * 8.4 + 20, 56), 360)
        }
    }

    var body: some View {
        if result.columns.isEmpty {
            Spacer()
        } else if result.rows.isEmpty {
            VStack { headerRow; Text("No rows").foregroundStyle(AppTheme.muted).padding(20); Spacer() }
        } else {
            ScrollView([.horizontal, .vertical]) {
                LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                    Section(header: headerRow) {
                        ForEach(result.rows.indices, id: \.self) { index in
                            row(index)
                        }
                    }
                }
            }
            .defaultScrollAnchor(.topLeading)
            .accessibilityIdentifier("database-grid")
        }
    }

    private func numeric(_ column: Int) -> Bool {
        let values = result.rows.prefix(200).map { $0[column] }.filter { $0 != .null }
        return !values.isEmpty && values.allSatisfy(\.isNumber)
    }

    private var headerRow: some View {
        HStack(spacing: 0) {
            ForEach(result.columns.indices, id: \.self) { index in
                let name = result.columns[index]
                let label = HStack(spacing: 3) {
                    Text(name)
                        .font(.system(size: 12.5, weight: .bold, design: .monospaced))
                        .lineLimit(1)
                    if sortColumn == name {
                        Image(systemName: ascending ? "arrow.up" : "arrow.down").font(.system(size: 10, weight: .bold))
                    }
                }
                .frame(width: widths[index], alignment: numeric(index) ? .trailing : .leading)
                .padding(.horizontal, 8)
                .frame(height: 34)
                .contentShape(Rectangle())
                if let onSort {
                    Button { onSort(name) } label: { label }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Sort by \(name)")
                } else {
                    label
                }
            }
        }
        .frame(height: 34)
        .background(AppTheme.rail)
        .overlay(alignment: .bottom) { Rectangle().fill(AppTheme.border).frame(height: 1) }
    }

    private func row(_ index: Int) -> some View {
        HStack(spacing: 0) {
            ForEach(result.columns.indices, id: \.self) { column in
                let value = result.rows[index][column]
                Text(value.display.replacingOccurrences(of: "\n", with: " ").replacingOccurrences(of: "\u{0}", with: "␀"))
                    .font(.system(size: 13, design: .monospaced))
                    .italic(value == .null || value.isBlob)
                    .foregroundStyle(value == .null || value.isBlob ? AppTheme.muted : value.isNumber ? AppTheme.blue : AppTheme.primary)
                    .lineLimit(1)
                    .frame(width: widths[column], alignment: value.isNumber ? .trailing : .leading)
                    .padding(.horizontal, 8)
            }
        }
        .frame(height: 34)
        .background(index.isMultiple(of: 2) ? AppTheme.editor : AppTheme.panel)
        .contentShape(Rectangle())
        .onTapGesture { onTap?(index) }
        .contextMenu {
            if onDuplicate != nil || onDelete != nil {
                if let onTap { Button("Edit", systemImage: "pencil") { onTap(index) } }
                if let onDuplicate { Button("Duplicate", systemImage: "plus.square.on.square") { onDuplicate(index) } }
                if let onDelete { Button("Delete", systemImage: "trash", role: .destructive) { onDelete(index) } }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(onTap == nil ? [] : .isButton)
    }
}
