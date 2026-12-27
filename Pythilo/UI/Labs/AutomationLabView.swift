import SwiftUI

struct AutomationEntryLabel: View {
    var match: AutomationExample? = nil

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: match?.icon ?? "square.stack.3d.up.fill")
                .font(.system(size: 19, weight: .semibold))
                .foregroundStyle(AppTheme.violet)
                .frame(width: 42, height: 42)
                .background(AppTheme.violet.opacity(0.13), in: RoundedRectangle(cornerRadius: 11))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text("iOS automation").font(.headline).foregroundStyle(AppTheme.primary)
                Text(match?.title ?? "\(AutomationExample.all.count) projects with Shortcuts, photos, QR codes, reminders and more.")
                    .font(.subheadline).foregroundStyle(AppTheme.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .contentShape(Rectangle())
    }
}

/// Labs and New project share the selection, preview and project creation UI.
/// Only Create project writes an example to the user's Documents folder.
struct AutomationLabView: View {
    let store: ProjectStore
    let projectName: String
    let onCreated: (Project) -> Void
    @State private var category: AutomationCategory
    @State private var selected: AutomationExample
    @AppStorage("automationFavoriteIDs") private var saved = ""
    @State private var browsing = false
    @State private var running = false
    @State private var failure: String?
    @FocusState private var editing: Bool

    init(store: ProjectStore = .shared, projectName: String = "", initial: AutomationExample = .cleanText,
         onCreated: @escaping (Project) -> Void) {
        self.store = store
        self.projectName = projectName.trimmingCharacters(in: .whitespacesAndNewlines)
        self.onCreated = onCreated
        _selected = State(initialValue: initial)
        _category = State(initialValue: initial == .cleanText ? .picks : AutomationCategory.category(for: initial))
    }

    // Only stable template IDs are saved, never the example inputs or results.
    private var favorites: Binding<Set<String>> {
        Binding(get: { Set(saved.split(separator: ",").map(String.init)) },
                set: { saved = $0.sorted().joined(separator: ",") })
    }

    var body: some View {
        ScrollViewReader { scroll in
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    categoryPicker
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 140), spacing: 8)], spacing: 8) {
                        ForEach(category.projects) { example in choice(example) }
                    }
                    .disabled(running)
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 8) {
                            Text(selected.title).font(.title3.bold())
                            Spacer()
                            AutomationStar(example: selected, favorites: favorites).padding(.trailing, -8)
                        }
                        Text(selected.summary).foregroundStyle(AppTheme.secondary)
                        if let preview = selected.preview {
                            AutomationPreviewView(example: selected, preview: preview, running: $running,
                                                  failure: $failure, editing: $editing) {
                                withAnimation { scroll.scrollTo("preview-button", anchor: .top) }
                            }
                            .id(selected.id)
                        }
                    }
                    .padding(.horizontal, 16).padding(.top, 8).padding(.bottom, 16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .panelCard(cornerRadius: 16)
                    instructions
                }
                .padding(16)
                .frame(maxWidth: 720)
                .frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
            .sheet(isPresented: $browsing) {
                AutomationBrowser(favorites: favorites) { example in
                    category = .category(for: example)
                    selected = example
                    scroll.scrollTo("categories", anchor: .top)
                }
            }
        }
        .background(AppTheme.background)
        .navigationTitle("iOS automation")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    editing = false
                    browsing = true
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "magnifyingglass")
                        Text("All \(AutomationExample.all.count)").font(.subheadline.weight(.semibold))
                    }
                }
                .accessibilityLabel("Browse all \(AutomationExample.all.count) projects")
                .accessibilityIdentifier("automation-browse")
                .disabled(running)
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if !editing { createButton }
        }
        .alert("Could not do that", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(failure ?? "") }
    }

    private var categoryPicker: some View {
        ScrollViewReader { scroll in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(AutomationCategory.allCases) { group in
                        let active = group == category
                        Button {
                            guard !active, let example = group.projects.first else { return }
                            editing = false
                            selected = example
                            category = group
                        } label: {
                            Text(group.rawValue)
                                .font(.subheadline.weight(.semibold))
                                .padding(.horizontal, 14).frame(minHeight: 38)
                                .foregroundStyle(active ? AppTheme.onBlue : AppTheme.secondary)
                                .background(active ? AppTheme.blue : AppTheme.panel, in: Capsule())
                                .overlay { Capsule().stroke(active ? .clear : AppTheme.border, lineWidth: 1) }
                        }
                        .buttonStyle(.app)
                        .accessibilityAddTraits(active ? .isSelected : [])
                        .accessibilityIdentifier("automation-category-\(group.id)")
                        .id(group)
                    }
                }
            }
            .scrollClipDisabled()
            .onChange(of: category, initial: true) {
                scroll.scrollTo(category, anchor: .center)
            }
            .disabled(running)
        }
        .id("categories")
    }

    @ViewBuilder private var instructions: some View {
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
        .id("source-\(selected.id)")
    }

    private func choice(_ example: AutomationExample) -> some View {
        let active = selected == example
        return Button {
            guard !active else { return }
            editing = false
            selected = example
        } label: {
            HStack(spacing: 8) {
                Image(systemName: example.icon).frame(width: 20)
                    .foregroundStyle(active ? AppTheme.onBlue : category.tint)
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
}
