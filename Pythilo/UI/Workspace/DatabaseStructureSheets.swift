import SwiftUI

// MARK: Table designer

/// Designs a new table column by column and shows the CREATE TABLE it runs.
struct TableDesignerSheet: View {
    let tables: [SQLiteTable]
    /// Every table's columns, for references.
    let schema: [String: [SQLiteColumn]]
    let onCreate: (_ sql: String, _ name: String) async -> String?
    let onOpenInSQL: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var columns: [SQLiteColumnDraft] = [.key(), SQLiteColumnDraft(name: "name", type: "TEXT", notNull: true)]
    @State private var path: [UUID] = []
    @State private var failure: String?
    @State private var working = false

    private var sql: String {
        SQLiteDDL.createTable(name.trimmingCharacters(in: .whitespaces).isEmpty ? "new_table" : name.trimmingCharacters(in: .whitespaces), columns: columns)
    }

    private var problem: String? {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty { return "Give the table a name." }
        if trimmed.lowercased().hasPrefix("sqlite_") { return "Names that start with sqlite_ are kept for SQLite itself." }
        if tables.contains(where: { $0.name.lowercased() == trimmed.lowercased() }) { return "There is already a table or view named \(trimmed)." }
        if columns.isEmpty { return "Add at least one column." }
        var seen = Set<String>()
        for (index, column) in columns.enumerated() {
            let columnName = column.name.trimmingCharacters(in: .whitespaces)
            if columnName.isEmpty { return "Column \(index + 1) has no name." }
            if !seen.insert(columnName.lowercased()).inserted { return "Two columns are named \(columnName)." }
        }
        return nil
    }

    var body: some View {
        NavigationStack(path: $path) {
            Form {
                Section {
                    TextField("books", text: $name)
                        .font(.system(size: 16, design: .monospaced))
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .accessibilityIdentifier("table-name")
                } header: {
                    Text("Table name")
                } footer: {
                    Text("Letters, digits and _ read best: such a name needs no quotes in SQL or in Python.")
                }
                Section {
                    ForEach(columns) { column in
                        NavigationLink(value: column.id) { ColumnSummary(column: column, key: columns.filter(\.primaryKey).count) }
                            .accessibilityIdentifier("designer-column-\(column.name)")
                    }
                    .onDelete { columns.remove(atOffsets: $0) }
                    .onMove { columns.move(fromOffsets: $0, toOffset: $1) }
                    Button {
                        let column = SQLiteColumnDraft()
                        columns.append(column)
                        path.append(column.id)
                    } label: {
                        Label("Add column", systemImage: "plus.circle.fill")
                    }
                    .accessibilityIdentifier("designer-add-column")
                    Menu {
                        Section("Common columns") {
                            ForEach(SQLiteColumnDraft.common, id: \.title) { item in
                                Button(item.title) { addCommon(item.column) }
                            }
                        }
                        let parents = tables.filter { $0.kind == "table" }
                        if !parents.isEmpty {
                            Section("Points to a row of") {
                                ForEach(parents) { parent in
                                    Button(parent.name) { addReference(to: parent.name) }
                                }
                            }
                        }
                    } label: {
                        Label("Add a common column", systemImage: "square.grid.2x2")
                    }
                    .accessibilityIdentifier("designer-common")
                } header: {
                    HStack {
                        Text("Columns")
                        Spacer()
                        EditButton().font(.system(size: 13, weight: .semibold)).textCase(nil)
                    }
                } footer: {
                    Text("Tap a column for its type, key, default and reference. Swipe to remove one; Edit to reorder.")
                }
                if let message = failure ?? problem {
                    Section {
                        Label(message, systemImage: "exclamationmark.triangle")
                            .font(.system(size: 13.5))
                            .foregroundStyle(failure == nil ? AppTheme.secondary : AppTheme.coralInk)
                            .accessibilityIdentifier("designer-problem")
                    }
                }
                Section {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HighlightedCode(source: sql, path: "table.sql", fontSize: 12.5)
                            .fixedSize()
                            .padding(.vertical, 4)
                    }
                    Button("Open in the SQL tab", systemImage: "chevron.left.forwardslash.chevron.right") {
                        onOpenInSQL(sql)
                        dismiss()
                    }
                } header: {
                    Text("SQL")
                } footer: {
                    Text("Create runs this statement. Open it in the SQL tab to change it by hand.")
                }
            }
            .disabled(working)
            .navigationTitle("New table")
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(for: UUID.self) { id in
                if let index = columns.firstIndex(where: { $0.id == id }) {
                    ColumnEditorPage(
                        column: $columns[index],
                        position: index + 1,
                        allowsKey: true,
                        compositeKey: columns.filter(\.primaryKey).count > 1,
                        tables: tables,
                        schema: schema,
                        onRemove: {
                            path.removeAll()
                            columns.removeAll { $0.id == id }
                        }
                    )
                }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Create") {
                        working = true
                        let tableName = name.trimmingCharacters(in: .whitespaces)
                        let statement = sql
                        Task {
                            if let message = await onCreate(statement, tableName) { failure = message } else { dismiss() }
                            working = false
                        }
                    }
                    .disabled(problem != nil)
                    .accessibilityIdentifier("table-create")
                }
            }
            .onChange(of: columns) { failure = nil }
            .onChange(of: name) { failure = nil }
        }
    }

    private func addCommon(_ template: SQLiteColumnDraft) {
        var column = template
        column.id = UUID()
        var candidate = column.name
        var number = 2
        while columns.contains(where: { $0.name.lowercased() == candidate.lowercased() }) {
            candidate = "\(column.name)_\(number)"
            number += 1
        }
        column.name = candidate
        columns.append(column)
    }

    private func addReference(to parent: String) {
        let key = schema[parent]?.first { $0.primaryKey == 1 }
        var column = SQLiteColumnDraft(name: ColumnEditorPage.referenceName(parent), type: key?.type.isEmpty == false ? key!.type.uppercased() : "INTEGER")
        column.references = parent
        addCommon(column)
    }
}

/// One line per column in the designer: its name, type and rules.
private struct ColumnSummary: View {
    let column: SQLiteColumnDraft
    let key: Int

    private var details: String {
        var parts = [column.type.isEmpty ? "any type" : column.type]
        if column.primaryKey { parts.append(key > 1 ? "part of the key" : "primary key") }
        if column.autoIncrement, column.primaryKey { parts.append("autoincrement") }
        if column.notNull, !column.primaryKey { parts.append("required") }
        if column.unique, !column.primaryKey { parts.append("unique") }
        switch column.defaultKind {
        case .none: break
        case .value: parts.append("default \(SQLiteDDL.literal(column.defaultText, type: column.type))")
        case .null: parts.append("default NULL")
        case .now: parts.append("default now")
        case .today: parts.append("default today")
        case .expression: parts.append("default \(column.defaultText)")
        }
        if let table = column.references { parts.append("→ \(table)") }
        return parts.joined(separator: " · ")
    }

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: column.primaryKey ? "key.fill" : column.references != nil ? "arrow.up.right.circle" : "circle.fill")
                .font(.system(size: column.primaryKey || column.references != nil ? 13 : 6))
                .foregroundStyle(column.primaryKey ? AppTheme.amber : column.references != nil ? AppTheme.blue : AppTheme.muted)
                .frame(width: 18)
            VStack(alignment: .leading, spacing: 2) {
                Text(column.name.isEmpty ? "unnamed" : column.name)
                    .font(.system(size: 15, weight: .semibold, design: .monospaced))
                    .foregroundStyle(column.name.isEmpty ? AppTheme.muted : AppTheme.primary)
                Text(details)
                    .font(.system(size: 12.5))
                    .foregroundStyle(AppTheme.muted)
            }
        }
        .padding(.vertical, 2)
    }
}

/// Every setting of one column, on its own page.
struct ColumnEditorPage: View {
    @Binding var column: SQLiteColumnDraft
    let position: Int
    let allowsKey: Bool
    let compositeKey: Bool
    let tables: [SQLiteTable]
    let schema: [String: [SQLiteColumn]]
    var onRemove: (() -> Void)?

    static func referenceName(_ table: String) -> String {
        var stem = table.lowercased()
        if stem.hasSuffix("ies") { stem = String(stem.dropLast(3)) + "y" } else if stem.hasSuffix("s"), !stem.hasSuffix("ss") { stem.removeLast() }
        return stem.replacingOccurrences(of: #"[^a-z0-9_]"#, with: "_", options: .regularExpression) + "_id"
    }

    var body: some View {
        Form {
            ColumnFields(column: $column, allowsKey: allowsKey, compositeKey: compositeKey, tables: tables, schema: schema)
            if let onRemove {
                Section {
                    Button("Remove column", systemImage: "trash", role: .destructive, action: onRemove)
                }
            }
        }
        .navigationTitle(column.name.isEmpty ? "Column \(position)" : column.name)
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// The sections that describe a column, shared by the designer, Add column
/// and the editor of a column that exists.
struct ColumnFields: View {
    @Binding var column: SQLiteColumnDraft
    let allowsKey: Bool
    let compositeKey: Bool
    let tables: [SQLiteTable]
    let schema: [String: [SQLiteColumn]]
    /// Set for a column that exists: its key, uniqueness and reference are
    /// shown elsewhere and stay as they are.
    var existing: Existing?

    struct Existing {
        let original: SQLiteColumnDraft
        let strict: Bool
        let generated: Bool
    }

    private var types: [(name: String, meaning: String)] {
        var list = existing?.strict == true ? SQLiteColumnDraft.strictTypes : SQLiteColumnDraft.types
        if let type = existing?.original.type, !list.contains(where: { $0.name == type }) {
            list.insert((type, SQLiteColumnDraft.meaning(of: type)), at: 0)
        }
        return list
    }

    private var defaults: [SQLiteColumnDraft.Default] {
        existing?.original.defaultKind == .expression ? SQLiteColumnDraft.Default.offered + [.expression] : SQLiteColumnDraft.Default.offered
    }

    private var meaning: String {
        types.first { $0.name == column.type }?.meaning ?? SQLiteColumnDraft.meaning(of: column.type)
    }

    private var typeFooter: String {
        guard let existing else {
            return "\(meaning). SQLite keeps each value's own type, so the declared type is a strong hint that converts what it can, such as the text 42 to the number 42."
        }
        if existing.strict {
            return "\(meaning). In a STRICT table every value already stored has to fit the new type, or nothing changes."
        }
        let affinity = SQLiteColumn(name: "", type: column.type, notNull: false, defaultValue: nil, primaryKey: 0, hidden: 0).affinity
        return switch affinity {
        case .text: "\(meaning). Numbers already stored become text, such as 42 to '42'."
        case .blob: "\(meaning). Values already stored stay exactly as they are."
        default: "\(meaning). Values already stored become numbers where they can, such as the text '42' to 42; the rest stay as they are."
        }
    }

    var body: some View {
        Section("Name") {
            TextField("column_name", text: $column.name)
                .font(.system(size: 16, design: .monospaced))
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .accessibilityIdentifier("column-name")
        }
        Section {
            Picker("Type", selection: $column.type) {
                ForEach(types, id: \.name) { type in
                    Text(type.name.isEmpty ? "Any" : type.name).tag(type.name)
                }
            }
            .accessibilityIdentifier("column-type")
        } footer: {
            Text(typeFooter)
        }
        if existing != nil {
            Section {
                Toggle("Required (NOT NULL)", isOn: $column.notNull)
                    .accessibilityIdentifier("column-not-null")
            } header: {
                Text("Rules")
            } footer: {
                Text("Required refuses NULL. Rows that have no value yet get the default, so a required column needs one if any row is empty.")
            }
        } else {
            rules
        }
        if existing?.generated != true { defaultSection }
        if existing == nil { referenceSection }
    }

    @ViewBuilder
    private var rules: some View {
        Section {
            if allowsKey {
                Toggle("Primary key", isOn: $column.primaryKey)
                    .accessibilityIdentifier("column-primary-key")
                if column.primaryKey, column.type == "INTEGER", !compositeKey {
                    Toggle("Never reuse numbers (AUTOINCREMENT)", isOn: $column.autoIncrement)
                }
            }
            Toggle("Required (NOT NULL)", isOn: $column.notNull)
                .accessibilityIdentifier("column-not-null")
            Toggle("Unique", isOn: $column.unique)
                .disabled(column.primaryKey)
                .accessibilityIdentifier("column-unique")
        } header: {
            Text("Rules")
        } footer: {
            Text(column.primaryKey && column.type == "INTEGER" && !compositeKey
                 ? "An INTEGER PRIMARY KEY numbers new rows by itself: leave it out of an INSERT and SQLite picks the next number."
                 : "A primary key picks out each row. Required refuses NULL; Unique refuses a second row with the same value.")
        }
    }

    private var defaultSection: some View {
        Section {
            Picker("Default", selection: $column.defaultKind) {
                ForEach(defaults, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .accessibilityIdentifier("column-default")
            if column.defaultKind == .value || column.defaultKind == .expression {
                TextField(column.defaultKind == .value ? "Default value" : "(expression)", text: $column.defaultText)
                    .font(.system(size: 15, design: .monospaced))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .accessibilityIdentifier("column-default-value")
            }
        } header: {
            Text("Default")
        } footer: {
            Text("What a new row gets when it does not give this column a value.")
        }
    }

    @ViewBuilder
    private var referenceSection: some View {
        let parents = tables.filter { $0.kind == "table" }
        if !parents.isEmpty {
            Section {
                Picker("Points to", selection: Binding(get: { column.references ?? "" }, set: { choose($0.isEmpty ? nil : $0) })) {
                    Text("Nothing").tag("")
                    ForEach(parents) { Text($0.name).tag($0.name) }
                }
                .accessibilityIdentifier("column-references")
                if let parent = column.references {
                    Picker("Column there", selection: $column.referencesColumn) {
                        Text("Its primary key").tag("")
                        ForEach(schema[parent] ?? []) { Text($0.name).tag($0.name) }
                    }
                    Picker("When that row is deleted", selection: $column.onDelete) {
                        ForEach(SQLiteColumnDraft.OnDelete.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                }
            } header: {
                Text("Reference")
            } footer: {
                Text(column.references == nil
                     ? "A reference, or foreign key, holds the key of a row in another table, such as a book's author."
                     : column.onDelete.explanation + " SQLite checks references when foreign keys are on, as they are here.")
            }
        }
    }

    private func choose(_ parent: String?) {
        column.references = parent
        column.referencesColumn = ""
        guard let parent else { return }
        if column.name.trimmingCharacters(in: .whitespaces).isEmpty { column.name = ColumnEditorPage.referenceName(parent) }
        if let key = schema[parent]?.first(where: { $0.primaryKey == 1 }), !key.type.isEmpty {
            column.type = SQLiteColumnDraft.types.contains { $0.name == key.type.uppercased() } ? key.type.uppercased() : column.type
        }
    }
}

// MARK: Add column

struct AddColumnSheet: View {
    let table: String
    let existing: [SQLiteColumn]
    let tables: [SQLiteTable]
    let schema: [String: [SQLiteColumn]]
    let onAdd: (String) async -> String?
    @Environment(\.dismiss) private var dismiss
    @State private var column = SQLiteColumnDraft(name: "", type: "TEXT")
    @State private var failure: String?
    @State private var working = false

    private var sql: String {
        var named = column
        if named.name.trimmingCharacters(in: .whitespaces).isEmpty { named.name = "new_column" }
        return SQLiteDDL.addColumn(table, named)
    }

    private var problem: String? { SQLiteDDL.addColumnProblem(column, existing: existing) }

    var body: some View {
        NavigationStack {
            Form {
                ColumnFields(column: $column, allowsKey: false, compositeKey: false, tables: tables.filter { $0.name != table }, schema: schema)
                if let message = failure ?? problem {
                    Section {
                        Label(message, systemImage: "exclamationmark.triangle")
                            .font(.system(size: 13.5))
                            .foregroundStyle(failure == nil ? AppTheme.secondary : AppTheme.coralInk)
                    }
                }
                Section {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HighlightedCode(source: sql, path: "column.sql", fontSize: 12.5).fixedSize().padding(.vertical, 4)
                    }
                } header: {
                    Text("SQL")
                } footer: {
                    Text("The new column goes last. Rows already in \(table) get its default, or NULL.")
                }
            }
            .disabled(working)
            .navigationTitle("Add column to \(table)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add") {
                        working = true
                        let statement = sql
                        Task {
                            if let message = await onAdd(statement) { failure = message } else { dismiss() }
                            working = false
                        }
                    }
                    .disabled(problem != nil)
                    .accessibilityIdentifier("column-add")
                }
            }
            .onChange(of: column) { failure = nil }
        }
    }
}

// MARK: Edit column

/// Changes a column that exists: its name, type, NOT NULL and default. Each
/// change is tried first and rolled back, so the sheet can say what would
/// happen to the values before anything is kept.
struct EditColumnSheet: View {
    let database: SQLiteDatabase
    let table: SQLiteTable
    let column: SQLiteColumn
    let onDone: (SQLiteDatabase.ColumnChange, String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var draft: SQLiteColumnDraft
    @State private var outcome: SQLiteDatabase.ColumnChange?
    @State private var failure: String?
    @State private var checking = false
    @State private var working = false
    private let original: SQLiteColumnDraft

    init(database: SQLiteDatabase, table: SQLiteTable, column: SQLiteColumn, onDone: @escaping (SQLiteDatabase.ColumnChange, String) -> Void) {
        self.database = database
        self.table = table
        self.column = column
        self.onDone = onDone
        let original = SQLiteColumnDraft(existing: column)
        self.original = original
        _draft = State(initialValue: original)
    }

    private var unchanged: Bool { draft.sameAs(original) }

    var body: some View {
        NavigationStack {
            Form {
                ColumnFields(
                    column: $draft, allowsKey: false, compositeKey: false, tables: [], schema: [:],
                    existing: ColumnFields.Existing(original: original, strict: table.strict, generated: column.isGenerated)
                )
                Section {
                    if unchanged {
                        Text("Change the type, a rule or the default to see what happens to the rows first.")
                            .font(.system(size: 13.5))
                            .foregroundStyle(AppTheme.muted)
                    } else if let failure {
                        note(failure, symbol: "exclamationmark.triangle", tint: AppTheme.coralInk, id: "column-change-problem")
                    } else if let outcome, !checking {
                        note(outcome.summary, symbol: "checkmark.circle", tint: AppTheme.secondary, id: "column-change-summary")
                        // The first is in the summary already.
                        ForEach(outcome.examples.dropFirst(), id: \.self) { example in
                            Text(example)
                                .font(.system(size: 13, design: .monospaced))
                                .foregroundStyle(AppTheme.primary)
                        }
                    } else {
                        HStack(spacing: 8) {
                            ProgressView()
                            Text("Trying the change on a copy…").font(.system(size: 13.5)).foregroundStyle(AppTheme.muted)
                        }
                    }
                } header: {
                    Text("What happens")
                } footer: {
                    if outcome?.rebuilt == true, failure == nil, !unchanged {
                        Text("SQLite cannot change a column in place, so \(table.name) is rebuilt: a new table with this column changed, every row copied into it, then its indexes and triggers made again. Other tables, views and Python code that use it keep working.")
                    }
                }
                if let outcome, failure == nil, !unchanged, !outcome.script.isEmpty {
                    Section("SQL") {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HighlightedCode(source: outcome.script, path: "column.sql", fontSize: 12.5).fixedSize().padding(.vertical, 4)
                        }
                    }
                }
            }
            .disabled(working)
            .navigationTitle("Edit \(column.name)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                        .disabled(unchanged || checking || outcome == nil || failure != nil || working)
                        .accessibilityIdentifier("column-save")
                }
            }
            .task(id: draft) { await check() }
        }
        .presentationDetents([.large])
    }

    private func note(_ text: String, symbol: String, tint: Color, id: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: symbol).accessibilityHidden(true)
            Text(text).accessibilityIdentifier(id)
        }
        .font(.system(size: 13.5))
        .foregroundStyle(tint)
    }

    private func check() async {
        guard !unchanged else {
            outcome = nil
            failure = nil
            checking = false
            return
        }
        checking = true
        try? await Task.sleep(for: .milliseconds(250))
        guard !Task.isCancelled else { return }
        let table = table, name = column.name, original = original, draft = draft
        do {
            let result = try await database.perform { try $0.changeColumn(table: table, column: name, from: original, to: draft, keep: false) }
            guard !Task.isCancelled else { return }
            outcome = result
            failure = nil
        } catch {
            guard !Task.isCancelled else { return }
            outcome = nil
            failure = error.localizedDescription
        }
        checking = false
    }

    private func save() {
        working = true
        let table = table, name = column.name, original = original, draft = draft
        let preview = outcome
        Task {
            do {
                let result = try await database.perform { try $0.changeColumn(table: table, column: name, from: original, to: draft, keep: true, preview: preview) }
                onDone(result, draft.name.trimmingCharacters(in: .whitespaces))
                dismiss()
            } catch {
                let message = error.localizedDescription
                await check()
                if outcome == nil { failure = failure ?? message }
            }
            working = false
        }
    }
}

// MARK: Index

struct IndexSheet: View {
    let table: String
    let columns: [SQLiteColumn]
    let existing: [SQLiteIndex]
    let onCreate: (String) async -> String?
    @Environment(\.dismiss) private var dismiss
    @State var chosen: [String]
    @State private var unique = false
    @State private var name = ""
    @State private var failure: String?
    @State private var working = false

    private var indexName: String {
        let typed = name.trimmingCharacters(in: .whitespaces)
        return typed.isEmpty ? SQLiteDDL.indexName(table, chosen.isEmpty ? ["column"] : chosen, unique: unique) : typed
    }

    private var sql: String {
        SQLiteDDL.createIndex(table, columns: chosen.isEmpty ? ["column"] : chosen, unique: unique, named: indexName)
    }

    private var problem: String? {
        if chosen.isEmpty { return "Choose at least one column." }
        if existing.contains(where: { $0.name.lowercased() == indexName.lowercased() }) { return "There is already an index named \(indexName)." }
        return nil
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    ForEach(columns) { column in
                        Button {
                            if let index = chosen.firstIndex(of: column.name) { chosen.remove(at: index) } else { chosen.append(column.name) }
                        } label: {
                            HStack {
                                Text(column.name).font(.system(size: 15, design: .monospaced)).foregroundStyle(AppTheme.primary)
                                Spacer()
                                if let index = chosen.firstIndex(of: column.name) {
                                    Text("\(index + 1)")
                                        .font(.system(size: 12, weight: .bold))
                                        .foregroundStyle(.white)
                                        .frame(width: 22, height: 22)
                                        .background(AppTheme.blue, in: Circle())
                                }
                            }
                        }
                        .accessibilityIdentifier("index-column-\(column.name)")
                    }
                } header: {
                    Text("Columns, in order")
                } footer: {
                    Text("An index makes WHERE, ORDER BY and JOIN on these columns fast, at the cost of a little space and slower writes. An index on (a, b) also helps a search on a alone.")
                }
                Section {
                    Toggle("Unique", isOn: $unique)
                } footer: {
                    Text("A unique index also refuses a second row with the same values in these columns.")
                }
                Section("Name") {
                    TextField(SQLiteDDL.indexName(table, chosen.isEmpty ? ["column"] : chosen, unique: unique), text: $name)
                        .font(.system(size: 15, design: .monospaced))
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
                if let message = failure ?? problem {
                    Section {
                        Label(message, systemImage: "exclamationmark.triangle")
                            .font(.system(size: 13.5))
                            .foregroundStyle(failure == nil ? AppTheme.secondary : AppTheme.coralInk)
                    }
                }
                Section("SQL") {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HighlightedCode(source: sql, path: "index.sql", fontSize: 12.5).fixedSize().padding(.vertical, 4)
                    }
                }
            }
            .disabled(working)
            .navigationTitle("New index on \(table)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Create") {
                        working = true
                        let statement = sql
                        Task {
                            if let message = await onCreate(statement) { failure = message } else { dismiss() }
                            working = false
                        }
                    }
                    .disabled(problem != nil)
                    .accessibilityIdentifier("index-create")
                }
            }
        }
        .presentationDetents([.large])
    }
}

// MARK: Sample rows

/// Adds made-up rows to try queries on, with a preview of what they look like.
struct SampleRowsSheet: View {
    let database: SQLiteDatabase
    let table: SQLiteTable
    let onDone: (SQLiteDatabase.CSVImportResult) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var count = 20
    @State private var seed = UInt64.random(in: 1...UInt64.max)
    @State private var preview: SQLiteResult?
    @State private var failure: String?
    @State private var working = false

    private static let counts = [10, 20, 50, 100, 1000]

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Rows", selection: $count) {
                        ForEach(Self.counts, id: \.self) { Text($0.formatted()).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("sample-count")
                } header: {
                    Text("How many rows")
                } footer: {
                    Text("Each column gets made-up values that fit its name and type: names, emails, dates, prices. A column with a default keeps it, and a column that points to another table takes keys that exist there.")
                }
                Section {
                    if let preview {
                        SQLiteResultGrid(result: preview, onTap: nil)
                            .frame(height: 230)
                            .listRowInsets(EdgeInsets())
                            .listRowBackground(AppTheme.editor)
                    } else if failure == nil {
                        ProgressView().frame(maxWidth: .infinity, minHeight: 120)
                    }
                } header: {
                    HStack {
                        Text("The first rows")
                        Spacer()
                        Button("Shuffle", systemImage: "shuffle") { seed = UInt64.random(in: 1...UInt64.max) }
                            .font(.system(size: 13, weight: .semibold))
                            .textCase(nil)
                    }
                }
                if let failure {
                    Section {
                        Text(failure).font(.system(size: 13, design: .monospaced)).foregroundStyle(AppTheme.coralInk)
                            .accessibilityIdentifier("sample-failure")
                    }
                }
            }
            .disabled(working)
            .navigationTitle("Sample rows for \(table.name)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add \(count.formatted())") { add() }
                        .disabled(preview == nil)
                        .accessibilityIdentifier("sample-add")
                }
            }
            .task(id: seed) { await loadPreview() }
        }
        .presentationDetents([.large])
    }

    private func loadPreview() async {
        let table = table, seed = seed
        do {
            let plan = try await database.perform { try $0.sampleRows(table: table, count: 5, seed: seed) }
            preview = SQLiteResult(columns: plan.columns, rows: plan.rows)
            failure = nil
        } catch {
            preview = nil
            failure = error.localizedDescription
        }
    }

    private func add() {
        let table = table, seed = seed, count = count
        working = true
        Task {
            defer { working = false }
            do {
                let result = try await database.perform { db in
                    let plan = try db.sampleRows(table: table, count: count, seed: seed)
                    return try db.insertRows(table: table.name, columns: plan.columns, rows: plan.rows, skippingConflicts: true)
                }
                onDone(result)
                dismiss()
            } catch {
                failure = error.localizedDescription
            }
        }
    }
}
