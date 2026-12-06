import Foundation
import Observation

struct LessonCheck: Codable, Hashable, Sendable {
    let name: String
    let code: String
}

struct Lesson: Codable, Identifiable, Hashable, Sendable {
    let id: String
    let title: String
    let level: String?
    let minutes: Int?
    let body: String
    let task: String
    let starter: String
    let solution: String
    let checks: [LessonCheck]
    let hints: [String]
    let explanation: String
    /// Raised when the task changes enough that a solution to the earlier version may
    /// fail. Absent means 1; see `currentRevision`.
    let revision: Int?
}

struct Course: Codable, Identifiable, Hashable, Sendable {
    let id: String
    let title: String
    let summary: String
    let kind: String
    /// Beginner, Intermediate or Advanced. Interview practice has a level per task instead.
    let level: String?
    /// Ids of the courses whose content this one assumes. Empty: no programming experience needed.
    let prerequisites: [String]?
    let lessons: [Lesson]
}

struct CheckResult: Decodable, Identifiable, Hashable, Sendable {
    let name: String
    let ok: Bool
    let message: String
    var id: String { name }
}

struct LessonReport: Decodable, Sendable {
    let id: String
    let results: [CheckResult]
    let error: String?
}

/// Lightweight course previews, downloaded lessons and progress kept on this device.
@MainActor
@Observable
final class CourseLibrary {
    static let shared = CourseLibrary()

    private(set) var courses: [Course] = []
    private(set) var completed: Set<String>
    /// The revision each passed lesson was passed at, where one was recorded.
    private(set) var passedRevisions: [String: Int]
    private(set) var lastLessonID: String?

    private let defaults = UserDefaults.standard

    init() {
        completed = Set(defaults.stringArray(forKey: "pythilo.completedLessons") ?? [])
        passedRevisions = LessonCompletions(defaults: defaults).revisions
        lastLessonID = defaults.string(forKey: "pythilo.lastLesson")
        reload()
    }

    func reload() {
        courses = DownloadCatalog.bundled.courses.map { preview in
            guard let folder = ContentStore.shared.location("course-\(preview.id)"),
                  let data = try? Data(contentsOf: folder.appending(path: "course.json")),
                  let course = try? JSONDecoder().decode(Course.self, from: data), course.id == preview.id else { return preview }
            return course
        }
    }

    var paths: [Course] { courses.filter { $0.kind == "path" } }
    var interview: Course? { courses.first { $0.kind == "interview" } }

    func completedCount(_ course: Course) -> Int {
        course.lessons.filter { completed.contains($0.id) }.count
    }

    func markCompleted(_ lesson: Lesson) {
        let completions = LessonCompletions(defaults: defaults)
        completions.record(lesson)
        completed = completions.lessons
        passedRevisions = completions.revisions
    }

    func exportLearn() throws -> Data {
        let store = LessonDraftStore.standard
        let completions = LessonCompletions(defaults: defaults)
        let entries = try courses.flatMap { course in
            try course.lessons.compactMap { lesson -> LearnTransfer.Entry? in
                let passed = completions.passedRevision(lesson.id)
                let drafts = try store.transferDrafts(lesson.id)
                guard passed != nil || !drafts.isEmpty else { return nil }
                return .init(course: course.id, lesson: lesson.id, passed: passed, drafts: drafts)
            }
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
        let data = try encoder.encode(LearnTransfer(format: "pythilo.learn", version: 1, lessons: entries))
        guard data.count <= LearnTransfer.maximumBytes else { throw LearnTransfer.Invalid.file }
        return data
    }

    @discardableResult
    func mergeLearn(_ transfer: LearnTransfer, apply: Bool) throws -> LearnTransfer.Preview {
        let store = LessonDraftStore.standard
        let completions = LessonCompletions(defaults: defaults)
        let known = Set(courses.flatMap { course in course.lessons.map { "\(course.id)/\($0.id)" } })
        var plan = LearnTransfer.Preview()
        var passes: [String: Int] = [:]
        var hashes: [String: Set<String>] = [:]
        for entry in transfer.lessons {
            guard known.contains("\(entry.course)/\(entry.lesson)") else { plan.unavailable += 1; continue }
            if let passed = entry.passed, passed > (completions.passedRevision(entry.lesson) ?? 0) {
                passes[entry.lesson] = max(passed, passes[entry.lesson] ?? 0)
            }
            if hashes[entry.lesson] == nil {
                hashes[entry.lesson] = Set(try store.transferDrafts(entry.lesson).map { "\($0.revision):\($0.sha256)" })
            }
            for draft in entry.drafts {
                let identity = "\(draft.revision):\(draft.sha256)"
                guard hashes[entry.lesson, default: []].insert(identity).inserted else { continue }
                if apply { try store.keep(draft.code, lessonID: entry.lesson, revision: draft.revision) }
                plan.drafts += 1
            }
        }
        plan.passes = passes.count
        if apply {
            for (lesson, revision) in passes { completions.record(lesson, revision: revision) }
            completed = completions.lessons
            passedRevisions = completions.revisions
        }
        return plan
    }

    /// Passed, but at an earlier revision of the lesson's task. It still counts as done.
    func passedEarlierVersion(_ lesson: Lesson) -> Bool {
        completed.contains(lesson.id) && (passedRevisions[lesson.id] ?? 1) < lesson.currentRevision
    }

    func markOpened(_ lesson: Lesson) {
        lastLessonID = lesson.id
        defaults.set(lesson.id, forKey: "pythilo.lastLesson")
    }

    var lastLesson: (Course, Lesson)? {
        guard let lastLessonID else { return nil }
        for course in courses {
            if let lesson = course.lessons.first(where: { $0.id == lastLessonID }) { return (course, lesson) }
        }
        return nil
    }

    /// Your own edits to a lesson's code, kept apart from the course, so a course
    /// update never overwrites them.
    /// `LessonDraftStore` keeps it with the revision it was written for.
    static func draftURL(_ lesson: Lesson) -> URL {
        LessonDraftStore.standard.draftURL(lesson.id)
    }
}
