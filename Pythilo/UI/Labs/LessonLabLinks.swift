import SwiftUI

/// A lesson and a Lab that practise the same idea. Every link lives in
/// pythilo_runtime/labcode/lesson-links.json, which the website reads too, and a Lab's
/// own `lessons` list names the same pairs. The contract says whether the lesson's code
/// can run in the Lab: as it is (`same`), with an adapter added after it that the learner
/// can read (`adapter`), or not at all, because the Lab asks for different code (`related`).
struct LessonLabLink: Decodable, Hashable, Identifiable, Sendable {
    enum Contract: String, Decodable, Sendable { case same, adapter, related }

    /// One side of a link whose contracts differ, in words a learner can compare.
    struct Side: Decodable, Hashable, Sendable {
        let call: String
        let inputs: String
        let result: String
        let errors: String
        let data: String
        let runtime: String

        /// (label, text) in the order they are shown.
        var rows: [(String, String)] {
            [("Function", call), ("Input", inputs), ("Result", result), ("Errors", errors), ("Data", data), ("How it runs", runtime)]
        }
    }

    let id: String
    let lesson: String
    let lab: String
    let variant: String?
    let contract: Contract
    let lessonSide: Side?
    let labSide: Side?
    let adapter: [String]?

    /// Whether the lesson's code can be opened in the Lab.
    var carriesCode: Bool { contract != .related && variant != nil }
}

enum LessonLabLinks {
    private struct Index: Decodable, Sendable {
        let header: [String]
        let links: [LessonLabLink]
    }

    private static let index: Index = {
        let url = Bundle.main.bundleURL.appending(path: "app/pythilo_runtime/labcode/lesson-links.json")
        guard let data = try? Data(contentsOf: url), let index = try? JSONDecoder().decode(Index.self, from: data) else {
            return Index(header: [], links: [])
        }
        return index
    }()

    static var all: [LessonLabLink] { index.links }
    static func link(id: String) -> LessonLabLink? { all.first { $0.id == id } }
    static func link(lesson: String, lab: String) -> LessonLabLink? { all.first { $0.lesson == lesson && $0.lab == lab } }

    /// Lab code made from a lesson's code: the header naming the lesson, the code as the
    /// learner wrote it and, where the contracts differ, the adapter after it. The website
    /// and scripts/verify-lab-links.py make exactly the same text.
    static func labCode(for link: LessonLabLink, lessonTitle: String, code: String) -> String {
        compose(header: index.header, link: link, lessonTitle: lessonTitle, code: code)
    }

    static func compose(header: [String], link: LessonLabLink, lessonTitle: String, code: String) -> String {
        var body = code
        while let last = body.last, last.isWhitespace { body.removeLast() }
        var text = header.joined(separator: "\n").replacingOccurrences(of: "{lesson}", with: lessonTitle)
        text += "\n\n" + body + "\n"
        if link.contract == .adapter, let adapter = link.adapter {
            text += "\n\n" + adapter.joined(separator: "\n") + "\n"
        }
        return text
    }

    /// Whether the code saved in a Lab is the learner's own work, which a lesson's code
    /// must never replace without asking: not the starter, not the code arriving now and
    /// not code the Lab received from a lesson earlier and kept as it was.
    static func learnerChanged(saved: String, starter: String, incoming: String, received: String?) -> Bool {
        saved != starter && saved != incoming && saved != received
    }
}

/// A lesson's code on its way into a Lab. It travels in the String route that both
/// navigation stacks already send to LabDestination: the Lab's id, the link's id and the
/// code, joined by a record separator. A plain Lab id opens the Lab as before.
struct LabHandoff: Hashable, Sendable {
    let link: LessonLabLink
    let code: String

    private static let separator = "\u{1E}"

    var route: String { [link.lab, link.id, code].joined(separator: Self.separator) }

    /// The Lab a route opens, and the lesson code that came with it, if any.
    static func parse(_ route: String) -> (lab: String, handoff: LabHandoff?) {
        let parts = route.components(separatedBy: separator)
        guard parts.count >= 3, let link = LessonLabLinks.link(id: parts[1]), link.lab == parts[0], link.carriesCode else {
            return (parts[0], nil)
        }
        return (parts[0], LabHandoff(link: link, code: parts.dropFirst(2).joined(separator: separator)))
    }
}

/// "Try my code in the Lab", under a lesson's "Practice in Lab" link when the lesson's code
/// can run in that Lab. Where the Lab asks for a different function, it says so up front.
struct LessonLabTryLink: View {
    let lab: LabInfo
    let lesson: Lesson
    let code: String

    var body: some View {
        if let link = LessonLabLinks.link(lesson: lesson.id, lab: lab.id), link.carriesCode {
            NavigationLink(value: LabHandoff(link: link, code: code).route) {
                VStack(alignment: .leading, spacing: 2) {
                    Label("Try my code in the Lab", systemImage: "arrow.right.doc.on.clipboard")
                        .font(.system(size: 14, weight: .semibold))
                    if link.contract == .adapter, let theirs = link.labSide, let mine = link.lessonSide {
                        Text("The Lab calls \(theirs.call). An adapter you can read calls your \(mine.call).")
                            .font(.system(size: 12.5))
                            .foregroundStyle(AppTheme.muted)
                            .multilineTextAlignment(.leading)
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.app)
            .accessibilityIdentifier("lesson-lab-try-\(lab.id)")
        }
    }
}

/// A lesson's code that reached a Lab, and what the learner chose to do with it.
struct LabArrival: Equatable {
    enum State { case waiting, placed, kept }
    let link: LessonLabLink
    let lessonTitle: String
    /// The Lab code made from the lesson's code.
    let code: String
    /// The Lab holds code the learner changed, so placing the lesson's code replaces it.
    let replaces: Bool
    var state: State
}

/// At the top of a Lab opened with "Try my code in the Lab": where the code came from,
/// what the adapter does, and the way back to the lesson.
struct LabArrivalCard: View {
    let arrival: LabArrival
    let showContract: () -> Void
    let back: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("From the lesson: \(arrival.lessonTitle)", systemImage: "book")
                .font(.system(size: 14.5, weight: .semibold))
                .foregroundStyle(AppTheme.primary)
            Text(status)
                .font(.system(size: 13.5))
                .foregroundStyle(AppTheme.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 16) {
                Button(action: back) { Label("Back to the lesson", systemImage: "chevron.left") }
                    .accessibilityIdentifier("lab-handoff-back")
                if arrival.state == .waiting || arrival.link.contract == .adapter {
                    Button(arrival.state == .waiting ? "Choose" : "Show the differences", action: showContract)
                        .accessibilityIdentifier("lab-handoff-differences")
                }
                Spacer(minLength: 0)
            }
            .font(.system(size: 13.5, weight: .semibold))
            .foregroundStyle(AppTheme.blue)
            .buttonStyle(.app)
            .frame(minHeight: 36)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .panelCard()
        // A container of its own, so its buttons keep their own identifiers.
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("lab-handoff")
    }

    private var status: String {
        switch arrival.state {
        case .waiting:
            return arrival.replaces
                ? "Your lesson code is waiting. You changed the code in this Lab, so choose whether it replaces yours."
                : "Your lesson code is waiting. Read how this Lab differs from the lesson, then choose."
        case .kept:
            return "You kept your Lab code. Your lesson code was not brought in."
        case .placed:
            if arrival.link.contract == .adapter, let theirs = arrival.link.labSide, let mine = arrival.link.lessonSide {
                return "Your lesson code is in the editor, unchanged, with an adapter after it: the Lab calls \(theirs.call), which calls your \(mine.call)."
            }
            return "Your lesson code is in the editor. This Lab asks for the same function, so it runs here as it is."
        }
    }
}

/// How the lesson and the Lab differ, the adapter that bridges them, and, while the
/// lesson's code waits, the choice of whether it goes into the Lab.
struct LabContractSheet: View {
    let arrival: LabArrival
    let place: () -> Void
    let keep: () -> Void
    let close: () -> Void

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text(summary)
                        .font(.system(size: 14.5))
                        .foregroundStyle(AppTheme.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if let mine = arrival.link.lessonSide, let theirs = arrival.link.labSide {
                        differences(mine: mine, theirs: theirs)
                    }
                    if let adapter = arrival.link.adapter, arrival.link.contract == .adapter {
                        Text("THE ADAPTER, ADDED AFTER YOUR CODE").sectionLabel()
                        ScrollView(.horizontal, showsIndicators: false) {
                            HighlightedCode(source: adapter.joined(separator: "\n"), path: "adapter.py")
                                .padding(12)
                        }
                        .background(AppTheme.editor, in: RoundedRectangle(cornerRadius: 12))
                        .overlay { RoundedRectangle(cornerRadius: 12).stroke(AppTheme.border, lineWidth: 1) }
                    }
                    if arrival.state == .waiting { choices }
                }
                .padding(16)
            }
            .background(AppTheme.background)
            .navigationTitle(arrival.link.contract == .adapter ? "Lesson and Lab differ" : "Your lesson code")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if arrival.state != .waiting {
                    ToolbarItem(placement: .confirmationAction) { Button("Close", action: close) }
                }
            }
        }
        .interactiveDismissDisabled(arrival.state == .waiting)
        .accessibilityIdentifier("lab-contract")
    }

    private var summary: String {
        if arrival.link.contract == .adapter {
            return "\u{201C}\(arrival.lessonTitle)\u{201D} and this Lab ask for different functions. Your code comes into the Lab unchanged, and the adapter below is added after it, so the Lab can call your code. Both stay in the editor, where you can read and change them."
        }
        return "This Lab asks for the same function as \u{201C}\(arrival.lessonTitle)\u{201D}, so your code runs here as it is."
    }

    private func differences(mine: LessonLabLink.Side, theirs: LessonLabLink.Side) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(zip(mine.rows, theirs.rows).enumerated()), id: \.offset) { index, pair in
                VStack(alignment: .leading, spacing: 6) {
                    Text(pair.0.0.uppercased()).sectionLabel()
                    side("Lesson", pair.0.1)
                    side("This Lab", pair.1.1)
                }
                .padding(12)
                if index < mine.rows.count - 1 { Divider() }
            }
        }
        .panelCard()
    }

    private func side(_ name: String, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(name)
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(AppTheme.muted)
                .frame(width: 64, alignment: .leading)
            Text(text)
                .font(.system(size: 14))
                .foregroundStyle(AppTheme.primary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var choices: some View {
        VStack(alignment: .leading, spacing: 10) {
            if arrival.replaces {
                Text("You changed the code in this Lab. Replace it with your lesson code, or keep yours? Your lesson code stays in the lesson either way.")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(AppTheme.amber)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Button(action: place) {
                Text(arrival.replaces ? "Replace my Lab code" : "Put it in the Lab")
                    .font(.system(size: 15.5, weight: .bold))
                    .foregroundStyle(arrival.replaces ? .white : AppTheme.onRun)
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .background(arrival.replaces ? AppTheme.coral : AppTheme.run, in: RoundedRectangle(cornerRadius: 12))
            }
            .buttonStyle(.app)
            .accessibilityIdentifier("lab-handoff-place")
            Button(action: keep) {
                Text(arrival.replaces ? "Keep my Lab code" : "Not now")
                    .font(.system(size: 15.5, weight: .semibold))
                    .foregroundStyle(AppTheme.primary)
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .background(AppTheme.raised, in: RoundedRectangle(cornerRadius: 12))
            }
            .buttonStyle(.app)
            .accessibilityIdentifier("lab-handoff-keep")
        }
        .padding(.top, 4)
    }
}
