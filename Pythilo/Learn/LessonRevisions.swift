import Foundation

extension Lesson {
    /// The version of the lesson's task. A lesson without a `revision` field is revision 1.
    var currentRevision: Int { max(revision ?? 1, 1) }
}

/// Code a learner wrote for a lesson, kept beside the draft: from an earlier revision of
/// the lesson, or replaced in the editor by code brought back from one.
struct KeptDraft: Identifiable, Hashable, Sendable {
    let url: URL
    /// The revision of the lesson's task the code was written for.
    let revision: Int
    let code: String
    let saved: Date?
    var id: URL { url }
}

/// Learners' code for lessons, one folder per lesson under `root`:
///
/// - `solution.py`: the draft, the code in the editor.
/// - `solution.revision`: the revision of the task the draft was written for, as a
///   number. Drafts written before revisions existed have none: revision 1.
/// - `solution.r<revision>.py`: code kept from an earlier revision, moved there when the
///   lesson's task changed. A second copy for the same revision is
///   `solution.r<revision>.<n>.py`; kept code is never overwritten.
///
/// A draft written for an earlier revision is never checked against the new task and
/// never overwritten: opening or saving moves it aside first, and that move is safe to
/// repeat.
struct LessonDraftStore: Sendable {
    let root: URL

    static var standard: LessonDraftStore {
        LessonDraftStore(root: FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appending(path: "LessonDrafts"))
    }

    enum Migration: Hashable, Sendable {
        /// Nothing to move: no draft, or one written for this revision.
        case none
        /// The draft was written for an earlier revision and is now kept here.
        case moved(KeptDraft)
        /// The draft could not be moved. It stays where it is, and saving is refused.
        case failed(KeptDraft)
    }

    private var files: FileManager { .default }
    private func folder(_ lessonID: String) -> URL { root.appending(path: lessonID) }
    private func revisionURL(_ lessonID: String) -> URL { folder(lessonID).appending(path: "solution.revision") }

    /// The draft's file. Creates the lesson's folder.
    func draftURL(_ lessonID: String) -> URL {
        try? files.createDirectory(at: folder(lessonID), withIntermediateDirectories: true)
        return folder(lessonID).appending(path: "solution.py")
    }

    /// The revision the draft was written for: 1 when none is recorded.
    func recordedRevision(_ lessonID: String) -> Int { storedRevision(lessonID) ?? 1 }

    private func storedRevision(_ lessonID: String) -> Int? {
        guard let text = try? String(contentsOf: revisionURL(lessonID), encoding: .utf8),
              let value = Int(text.trimmingCharacters(in: .whitespacesAndNewlines)), value >= 1 else { return nil }
        return value
    }

    /// Moves a draft written for an earlier revision of the lesson aside. Safe to repeat.
    @discardableResult
    func migrate(_ lesson: Lesson) -> Migration {
        let current = lesson.currentRevision, recorded = recordedRevision(lesson.id)
        let draft = draftURL(lesson.id)
        guard recorded < current, let code = try? String(contentsOf: draft, encoding: .utf8) else { return .none }
        // Nothing of the learner's in it: empty, or already the new starting code.
        if code.isEmpty || code == lesson.starter {
            record(current, for: lesson.id)
            return .none
        }
        let kept: KeptDraft
        if let same = keptDrafts(lesson.id).first(where: { $0.revision == recorded && $0.code == code }) {
            // Kept already by a move that stopped before it finished.
            do { try files.removeItem(at: draft) } catch { return .failed(KeptDraft(url: draft, revision: recorded, code: code, saved: nil)) }
            kept = same
        } else {
            let target = freeKeptURL(lesson.id, revision: recorded)
            do { try files.moveItem(at: draft, to: target) } catch { return .failed(KeptDraft(url: draft, revision: recorded, code: code, saved: nil)) }
            kept = KeptDraft(url: target, revision: recorded, code: code, saved: Self.modified(target))
        }
        record(current, for: lesson.id)
        return .moved(kept)
    }

    /// The draft for the lesson's current revision, after moving one for an earlier
    /// revision aside. Nil code: start from the lesson's starter.
    func open(_ lesson: Lesson) -> (code: String?, migration: Migration) {
        let migration = migrate(lesson)
        if case .failed = migration { return (nil, migration) }
        let code = try? String(contentsOf: draftURL(lesson.id), encoding: .utf8)
        return (code?.isEmpty == false ? code : nil, migration)
    }

    /// Saves the code as the draft for the lesson's current revision. Refuses, and returns
    /// false, while a draft for an earlier revision cannot be moved aside.
    @discardableResult
    func save(_ code: String, for lesson: Lesson) -> Bool {
        if case .failed = migrate(lesson) { return false }
        // The revision first: a draft is never left marked with an earlier one.
        if storedRevision(lesson.id) != lesson.currentRevision {
            guard record(lesson.currentRevision, for: lesson.id) else { return false }
        }
        do {
            try code.write(to: draftURL(lesson.id), atomically: true, encoding: .utf8)
            return true
        } catch {
            return false
        }
    }

    /// Keeps code beside the draft as code written for `revision`. Code kept already is
    /// not kept twice, and nothing kept is overwritten.
    @discardableResult
    func keep(_ code: String, lessonID: String, revision: Int) throws -> KeptDraft {
        if let same = keptDrafts(lessonID).first(where: { $0.revision == revision && $0.code == code }) { return same }
        let target = freeKeptURL(lessonID, revision: revision)
        try code.write(to: target, atomically: true, encoding: .utf8)
        return KeptDraft(url: target, revision: revision, code: code, saved: Self.modified(target))
    }

    /// Everything kept for the lesson, oldest revision first.
    func keptDrafts(_ lessonID: String) -> [KeptDraft] {
        let names = (try? files.contentsOfDirectory(atPath: folder(lessonID).path)) ?? []
        return names.compactMap { name -> (KeptDraft, Int)? in
            guard let parsed = Self.keptName(name) else { return nil }
            let url = folder(lessonID).appending(path: name)
            guard let code = try? String(contentsOf: url, encoding: .utf8) else { return nil }
            return (KeptDraft(url: url, revision: parsed.revision, code: code, saved: Self.modified(url)), parsed.copy)
        }
        .sorted { ($0.0.revision, $0.1) < ($1.0.revision, $1.1) }
        .map(\.0)
    }

    /// `solution.r2.py` is (2, 1); `solution.r2.3.py` is (2, 3).
    static func keptName(_ name: String) -> (revision: Int, copy: Int)? {
        guard name.hasPrefix("solution.r"), name.hasSuffix(".py") else { return nil }
        let parts = name.dropFirst("solution.r".count).dropLast(".py".count).split(separator: ".", omittingEmptySubsequences: false)
        guard let revision = parts.first.flatMap({ Int($0) }), revision >= 1 else { return nil }
        if parts.count == 1 { return (revision, 1) }
        guard parts.count == 2, let copy = Int(parts[1]), copy >= 2 else { return nil }
        return (revision, copy)
    }

    @discardableResult
    private func record(_ revision: Int, for lessonID: String) -> Bool {
        _ = draftURL(lessonID)
        return (try? "\(revision)\n".write(to: revisionURL(lessonID), atomically: true, encoding: .utf8)) != nil
    }

    private func freeKeptURL(_ lessonID: String, revision: Int) -> URL {
        _ = draftURL(lessonID)
        var url = folder(lessonID).appending(path: "solution.r\(revision).py"), copy = 2
        while files.fileExists(atPath: url.path) {
            url = folder(lessonID).appending(path: "solution.r\(revision).\(copy).py")
            copy += 1
        }
        return url
    }

    private static func modified(_ url: URL) -> Date? {
        try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
    }
}

/// Lessons passed on this device and the revision of each lesson's task it was passed at.
///
/// `pythilo.completedLessons` lists the lessons passed, as it always has. Nothing ever
/// leaves it: a lesson passed at an earlier revision still counts. `pythilo.completedRevisions`
/// maps a lesson id to the revision it was last passed at. A lesson passed before
/// revisions were recorded has no entry there: revision 1.
struct LessonCompletions {
    static let lessonsKey = "pythilo.completedLessons"
    static let revisionsKey = "pythilo.completedRevisions"

    let defaults: UserDefaults

    var lessons: Set<String> { Set(defaults.stringArray(forKey: Self.lessonsKey) ?? []) }
    var revisions: [String: Int] { (defaults.dictionary(forKey: Self.revisionsKey) ?? [:]).compactMapValues { $0 as? Int } }

    /// The revision a lesson was passed at; nil when it was never passed.
    func passedRevision(_ lessonID: String) -> Int? {
        lessons.contains(lessonID) ? revisions[lessonID] ?? 1 : nil
    }

    func passedEarlierVersion(_ lesson: Lesson) -> Bool {
        passedRevision(lesson.id).map { $0 < lesson.currentRevision } ?? false
    }

    /// Records a pass at the lesson's current revision. The revision recorded never goes down.
    func record(_ lesson: Lesson) {
        var lessons = lessons
        lessons.insert(lesson.id)
        defaults.set(Array(lessons), forKey: Self.lessonsKey)
        var revisions = revisions
        revisions[lesson.id] = max(revisions[lesson.id] ?? 1, lesson.currentRevision)
        defaults.set(revisions, forKey: Self.revisionsKey)
    }
}
