import SwiftUI

extension AutomationCategory {
    var tint: Color {
        switch self {
        case .picks, .photos: AppTheme.violet
        case .daily, .text: AppTheme.blue
        case .files, .device: AppTheme.mint
        }
    }
}

struct AutomationBrowser: View {
    enum Filter: String, CaseIterable { case all = "All", previews = "Preview", favorites = "Favorites" }

    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var filter = Filter.all
    @Binding var favorites: Set<String>
    let choose: (AutomationExample) -> Void

    private func includes(_ example: AutomationExample) -> Bool {
        switch filter {
        case .all: true
        case .previews: example.preview != nil
        case .favorites: favorites.contains(example.id)
        }
    }

    var body: some View {
        let results = AutomationCategory.sections.compactMap { category -> (AutomationCategory, [AutomationExample])? in
            let examples = category.projects.filter { includes($0) && $0.matches(query) }
            return examples.isEmpty ? nil : (category, examples)
        }
        NavigationStack {
            List {
                Section {
                    Picker("Projects", selection: $filter) {
                        ForEach(Filter.allCases, id: \.self) { item in
                            let count = switch item {
                            case .all: AutomationExample.all.count
                            case .previews: AutomationExample.all.filter { $0.preview != nil }.count
                            case .favorites: favorites.count
                            }
                            Text("\(item.rawValue) \(count)").tag(item)
                                .accessibilityLabel(item.rawValue)
                        }
                    }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("automation-filter")
                }
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
                if results.isEmpty {
                    if filter == .favorites && favorites.isEmpty {
                        ContentUnavailableView("No favorites yet", systemImage: "star",
                            description: Text("Tap the star on a project to find it here."))
                    } else {
                        ContentUnavailableView.search(text: query)
                    }
                }
                ForEach(results, id: \.0) { category, examples in
                    Section(category.rawValue) {
                        ForEach(examples) { example in row(example, category: category) }
                    }
                }
            }
            .contentMargins(.top, 8, for: .scrollContent)
            .listSectionSpacing(16)
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("\(AutomationExample.all.count) projects")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always),
                        prompt: "Search projects and modules")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
            }
        }
    }

    private func row(_ example: AutomationExample, category: AutomationCategory) -> some View {
        HStack(spacing: 4) {
            Button {
                choose(example)
                dismiss()
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: example.icon)
                        .foregroundStyle(category.tint)
                        .frame(width: 38, height: 38)
                        .background(category.tint.opacity(0.11), in: RoundedRectangle(cornerRadius: 10))
                    VStack(alignment: .leading, spacing: 4) {
                        Text(example.title).font(.headline).foregroundStyle(AppTheme.primary)
                        Text(example.summary).font(.footnote).foregroundStyle(AppTheme.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        if example.preview != nil {
                            HStack(spacing: 5) {
                                Image(systemName: "play.circle")
                                Text("Preview available")
                            }.font(.caption.weight(.medium)).foregroundStyle(AppTheme.mint)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.vertical, 4)
                .multilineTextAlignment(.leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("browse-\(example.id)")
            AutomationStar(example: example, favorites: $favorites)
        }
        .listRowInsets(EdgeInsets(top: 8, leading: 14, bottom: 8, trailing: 6))
    }
}

struct AutomationStar: View {
    let example: AutomationExample
    @Binding var favorites: Set<String>

    var body: some View {
        let saved = favorites.contains(example.id)
        Button {
            if saved { favorites.remove(example.id) } else { favorites.insert(example.id) }
        } label: {
            Image(systemName: saved ? "star.fill" : "star")
                .foregroundStyle(saved ? AppTheme.amber : AppTheme.muted)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("favorite-\(example.id)")
        .accessibilityLabel(saved ? "Remove \(example.title) from favorites" : "Add \(example.title) to favorites")
        .accessibilityAddTraits(saved ? .isSelected : [])
    }
}
