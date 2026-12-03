import SwiftUI
import UIKit

/// Above the editor when a lesson's task changed: the learner's earlier code is kept,
/// and a pass of the earlier version still counts.
struct LessonChangeNotice: View {
    /// The lesson changed since the learner last worked on it and their code was kept.
    let keptEarlier: Bool
    /// The learner passed an earlier version of the lesson.
    let passedEarlier: Bool
    let checkTitle: String
    let onViewEarlier: () -> Void
    let onCheck: () -> Void
    let onHide: () -> Void

    private var message: String {
        switch (keptEarlier, passedEarlier) {
        case (true, true): "This lesson changed since you last worked on it. Your earlier code is kept, and your pass of the earlier version still counts."
        case (true, false): "This lesson changed since you last worked on it. Your earlier code is kept."
        default: "You passed an earlier version of this lesson, and that still counts. Check your code against this version to pass it too."
        }
    }

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "clock.arrow.circlepath")
                .foregroundStyle(AppTheme.amber)
                .padding(.top, 2)
            VStack(alignment: .leading, spacing: 0) {
                Text(message)
                    .font(.system(size: 14))
                    .fixedSize(horizontal: false, vertical: true)
                Group {
                    if keptEarlier {
                        Button("View earlier code", action: onViewEarlier)
                            .accessibilityIdentifier("lesson-view-earlier-code")
                    } else {
                        Button(checkTitle, action: onCheck)
                            .accessibilityIdentifier("lesson-notice-check")
                    }
                }
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(AppTheme.blue)
                .buttonStyle(.app)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button(action: onHide) {
                Image(systemName: "xmark").font(.system(size: 12, weight: .bold)).foregroundStyle(AppTheme.muted)
                    .frame(width: 28, height: 28)
            }
            .buttonStyle(.app)
            .accessibilityLabel("Hide")
        }
        .padding(.horizontal, 14)
        .padding(.top, 8)
        .background(AppTheme.warnPanel)
        .accessibilityIdentifier("lesson-change-notice")
    }
}

/// Marks check results that ran on code changed since in the editor.
struct StaleResultsNote: View {
    let checkTitle: String
    let onCheck: () -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 8) {
            Image(systemName: "pencil.circle").foregroundStyle(AppTheme.amber)
            Text("Your code changed since this check. These results are for the earlier code.")
                .font(.system(size: 14))
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button(checkTitle, action: onCheck)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(AppTheme.blue)
                .buttonStyle(.app)
                .accessibilityIdentifier("lesson-stale-check")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 2)
        .background(AppTheme.warnPanel, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .accessibilityIdentifier("lesson-results-stale")
    }
}

/// The learner's kept code for a lesson: to read, copy, or put back in the editor.
struct EarlierCodeSheet: View {
    let drafts: [KeptDraft]
    let currentRevision: Int
    let editorCode: String
    let starter: String
    /// Puts the code in the editor, after keeping what the editor holds. False when that could not be kept.
    let onPutBack: (KeptDraft) -> Bool

    @Environment(\.dismiss) private var dismiss
    @State private var copied: URL?
    @State private var confirming: KeptDraft?
    @State private var failure: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    Text("Kept on this device. Copy it, or put it back in the editor to work on it.")
                        .font(.system(size: 14))
                        .foregroundStyle(AppTheme.secondary)
                    if let failure {
                        Text(failure).font(.system(size: 13)).foregroundStyle(AppTheme.coralInk)
                    }
                    ForEach(drafts) { draft in item(draft) }
                }
                .padding(16)
            }
            .background(AppTheme.background)
            .navigationTitle("Earlier code")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .confirmationDialog(
                "Put this code back in the editor?",
                isPresented: Binding(get: { confirming != nil }, set: { if !$0 { confirming = nil } }),
                titleVisibility: .visible,
                presenting: confirming
            ) { draft in
                Button("Put back in the editor") {
                    if onPutBack(draft) { dismiss() } else { failure = "The code in the editor could not be kept, so nothing was replaced." }
                }
                Button("Cancel", role: .cancel) {}
            } message: { draft in
                Text(replacesOwnCode(draft)
                     ? "Check runs it against the lesson as it is now. The code in the editor now is kept here, so you can come back to it."
                     : "Check runs it against the lesson as it is now.")
            }
        }
        .accessibilityIdentifier("lesson-earlier-sheet")
    }

    private func item(_ draft: KeptDraft) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(draft.revision < currentRevision ? "Written for an earlier version of this lesson" : "Replaced in the editor")
                    .font(.system(size: 15, weight: .bold))
                if let saved = draft.saved {
                    Text("Last saved \(saved.formatted(date: .abbreviated, time: .shortened))")
                        .font(.system(size: 13))
                        .foregroundStyle(AppTheme.muted)
                }
            }
            ScrollView(.horizontal) {
                Text(draft.code)
                    .font(.system(size: 13, design: .monospaced))
                    .textSelection(.enabled)
                    .padding(12)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .panelCard(cornerRadius: 12)
            HStack(spacing: 10) {
                Button(copied == draft.url ? "Copied" : "Copy") {
                    UIPasteboard.general.string = draft.code
                    copied = draft.url
                }
                .buttonStyle(.bordered)
                Button("Put back in the editor") { confirming = draft }
                    .buttonStyle(.borderedProminent)
                    .disabled(draft.code == editorCode)
                    .accessibilityIdentifier("lesson-put-back")
            }
        }
    }

    /// The editor holds code of the learner's own that putting this back would replace.
    private func replacesOwnCode(_ draft: KeptDraft) -> Bool {
        !editorCode.isEmpty && editorCode != starter && editorCode != draft.code
    }
}
