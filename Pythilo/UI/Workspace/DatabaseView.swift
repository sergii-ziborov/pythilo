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
    @State private var selection: TextSelection?
    @State private var running = false
    @State private var lastRun: SQLiteScriptOutcome?
    @State private var lastSQL = ""
    @State private var history: [String] = []
    @State private var inTransaction = false

    @State private var editing: RowEdit?
    @State private var sharing: SharedFile?
    @State private var showingPython = false
    @State private var showingCSV = false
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
                    Text("Create one in the SQL tab, import a CSV file, or run python manage.py migrate in a Django project.")
                } actions: {
                    Button("Write SQL") { mode = .sql }
                    if !readOnly { Button("Import CSV") { showingCSV = true } }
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
        .sheet(isPresented: $showingCSV) {
            if let database {
                CSVImportSheet(model: model, database: database, tables: tables.filter { $0.kind == "table" }) { imported in
                    if let imported { selected = imported }
                    offset = 0
                    reload()
                }
            }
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
                .disabled(tables.isEmpty)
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
            Button("Use from Python", systemImage: "chevron.left.forwardslash.chevron.right") { showingPython = true }
            Button("Import CSV…", systemImage: "tablecells.badge.ellipsis") { showingCSV = true }
                .disabled(readOnly || database == nil)
            if let table = selected {
                Menu("Export \(table)") {
                    ForEach(SQLiteDatabase.ExportFormat.allCases, id: \.self) { format in
                        Button("As \(format.rawValue)") { exportTable(table, format: format) }
                    }
                }
            }
            Button("Export snapshot…", systemImage: "square.and.arrow.up") {
                if inTransaction { confirmingSnapshot = true } else { exportSnapshot() }
            }
            Button("Check integrity", systemImage: "checkmark.shield") { checkIntegrity() }
            Divider()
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
                    Button {
                        editing = RowEdit.insert(columns: columns)
                    } label: { Label("Add row", systemImage: "plus") }
                        .labelStyle(.iconOnly)
                        .frame(width: 36, height: 36)
                        .accessibilityIdentifier("database-add-row")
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
                onTap: { index in startEditing(index) }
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
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(columns) { column in
                            columnRow(column)
                            Rectangle().fill(AppTheme.border).frame(height: 1)
                        }
                    }
                    .background(AppTheme.panel, in: RoundedRectangle(cornerRadius: 10))
                    .overlay { RoundedRectangle(cornerRadius: 10).stroke(AppTheme.border) }
                    if !foreignKeys.isEmpty {
                        Text("Foreign keys").sectionLabel()
                        ForEach(foreignKeys) { key in
                            Text("(\(key.from.joined(separator: ", "))) → \(key.table)(\(key.to.map { $0.isEmpty ? "primary key" : $0 }.joined(separator: ", ")))  on delete \(key.onDelete.lowercased()), on update \(key.onUpdate.lowercased())")
                                .font(.system(size: 12.5, design: .monospaced))
                                .textSelection(.enabled)
                        }
                    }
                    if !indexes.isEmpty {
                        Text("Indexes").sectionLabel()
                        ForEach(indexes) { index in
                            VStack(alignment: .leading, spacing: 2) {
                                Text("\(index.name)\(index.unique ? "  ·  unique" : "")\(index.origin == "pk" ? "  ·  primary key" : index.origin == "u" ? "  ·  from UNIQUE" : "")")
                                    .font(.system(size: 12.5, weight: .semibold, design: .monospaced))
                                Text("(" + index.columns.joined(separator: ", ") + ")")
                                    .font(.system(size: 12.5, design: .monospaced))
                                    .foregroundStyle(AppTheme.secondary)
                            }
                        }
                    }
                    Text("CREATE statement").sectionLabel()
                    Text(table.sql)
                        .font(.system(size: 12.5, design: .monospaced))
                        .textSelection(.enabled)
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(AppTheme.panel, in: RoundedRectangle(cornerRadius: 10))
                }
            }
            .padding(12)
        }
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

    private func columnRow(_ column: SQLiteColumn) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 8) {
                Image(systemName: column.primaryKey > 0 ? "key.fill" : column.isGenerated ? "function" : "circle.fill")
                    .font(.system(size: column.primaryKey > 0 || column.isGenerated ? 11 : 5))
                    .foregroundStyle(column.primaryKey > 0 ? AppTheme.amber : AppTheme.muted)
                    .frame(width: 14)
                Text(column.name).font(.system(size: 14, weight: .semibold, design: .monospaced))
                Spacer()
                Text(column.type.isEmpty ? "any" : column.type)
                    .font(.system(size: 12, design: .monospaced)).foregroundStyle(AppTheme.violet)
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
        guard let selection, case let .selection(range) = selection.indices, !range.isEmpty,
              range.lowerBound >= query.startIndex, range.upperBound <= query.endIndex else { return nil }
        let text = String(query[range])
        return text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : text
    }

    private var sqlPane: some View {
        VStack(spacing: 0) {
            TextEditor(text: $query, selection: $selection)
                .font(.system(size: 14, design: .monospaced))
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .scrollContentBackground(.hidden)
                .frame(minHeight: 90, maxHeight: 160)
                .padding(8)
                .background(AppTheme.panel)
                .overlay(alignment: .topLeading) {
                    if query.isEmpty {
                        Text("SELECT * FROM \(selected.map(SQLiteDatabase.quote) ?? "table") LIMIT 20;")
                            .font(.system(size: 14, design: .monospaced))
                            .foregroundStyle(AppTheme.muted)
                            .padding(.horizontal, 13).padding(.vertical, 16)
                            .allowsHitTesting(false)
                    }
                }
                .accessibilityIdentifier("database-sql")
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
            .padding(.horizontal, 8).padding(.vertical, 4)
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
            } else {
                Spacer()
            }
        }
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
        export(name: name, format: format) { db, url in try db.export(sql, format: format, to: url) }
    }

    private func exportTable(_ name: String, format: SQLiteDatabase.ExportFormat) {
        export(name: name, format: format) { db, url in try db.export("SELECT * FROM main.\(SQLiteDatabase.quote(name))", format: format, to: url) }
    }

    private func export(name: String, format: SQLiteDatabase.ExportFormat, _ work: @escaping @Sendable (SQLiteDatabase, URL) throws -> Int) {
        guard let source = inTransaction ? database : (reader ?? database) else { return }
        busy = "Exporting…"
        Task {
            defer { busy = nil }
            do {
                let url = try await source.perform { db in
                    let folder = FileManager.default.temporaryDirectory.appending(path: "exports/\(UUID().uuidString)")
                    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                    let safe = name.replacingOccurrences(of: "/", with: "-")
                    let url = folder.appending(path: "\(safe).\(format.fileExtension)")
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
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(onTap == nil ? [] : .isButton)
    }
}
