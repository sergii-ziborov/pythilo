import SwiftUI
import UniformTypeIdentifiers

/// Courses grouped the way people choose them. Order inside a track is the order to take them.
enum LearnTrack: String, CaseIterable, Identifiable {
    case python, web, ml, ai, projects, more

    var id: String { rawValue }

    var title: String {
        switch self {
        case .python: "Python"
        case .web: "Web, data & APIs"
        case .ml: "Machine learning"
        case .ai: "AI & transformers"
        case .projects: "Algorithms & projects"
        case .more: "More"
        }
    }

    var shortTitle: String {
        switch self {
        case .python: "Python"
        case .web: "Web & data"
        case .ml: "ML"
        case .ai: "AI"
        case .projects: "Algorithms"
        case .more: "More"
        }
    }

    var systemImage: String {
        switch self {
        case .python: "chevron.left.forwardslash.chevron.right"
        case .web: "globe"
        case .ml: "brain"
        case .ai: "sparkles"
        case .projects: "puzzlepiece.extension"
        case .more: "ellipsis.circle"
        }
    }

    var tint: Color {
        switch self {
        case .python: AppTheme.blue
        case .web: AppTheme.mint
        case .ml: AppTheme.violet
        case .ai: AppTheme.coral
        case .projects: AppTheme.amber
        case .more: AppTheme.secondary
        }
    }

    private static let courses: [LearnTrack: [String]] = [
        .python: ["first-steps", "foundations", "deeper", "clean-code", "testing", "tools", "architecture", "async", "python-runtime", "python-systems"],
        .web: ["web", "data", "applied-numpy", "sqlite", "pydantic", "fastapi-httpx", "data-formats", "data-practice", "testing-practice", "reliable-python"],
        .ml: ["math", "ml", "ml-practice", "ml-evaluation", "ml-statistics", "ml-production", "ml-systems", "deep-learning-practice", "pytorch-training", "computer-vision", "robust-ml-engineering"],
        .ai: ["llm", "ai", "ai-building-blocks", "ai-production", "ai-systems", "transformer-engineering", "finetuning-projects", "alignment-engineering"],
        .projects: ["algorithms", "algorithm-patterns", "senior-projects"],
    ]

    static func track(of course: Course) -> LearnTrack {
        courses.first { $0.value.contains(course.id) }?.key ?? .more
    }

    func courses(in paths: [Course]) -> [Course] {
        guard let ids = Self.courses[self] else {
            return paths.filter { Self.track(of: $0) == .more }
        }
        return ids.compactMap { id in paths.first { $0.id == id } }
    }
}

struct LearnView: View {
    @AppStorage("pythilo.appearance") private var baseAppearance = AppAppearance.system
    let onOpenProject: (Project) -> Void
    @State private var library = CourseLibrary.shared
    @State private var path = NavigationPath()
    @State private var track: LearnTrack?
    @State private var query = ""
    @State private var hidden = HiddenContent.shared
    @State private var showHidden = false
    @State private var removing: RemovalTarget?

    private var tracks: [LearnTrack] {
        LearnTrack.allCases.filter { !$0.courses(in: library.paths).isEmpty }
    }

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    HolidayLearningHeader(baseIsAutomatic: baseAppearance == .system)
                    if library.courses.isEmpty {
                        ContentUnavailableView("Courses are missing from this build", systemImage: "book.closed")
                    }
                    if !query.isEmpty {
                        searchResults
                    } else {
                        // Before anything is started there is no single right first lesson: offer both ways in.
                        if !library.hasStarted {
                            StartChoices()
                        } else if let (course, lesson) = library.nextLesson, !hidden.courses.contains(course.id) {
                            NavigationLink(value: LessonRoute(course: course, lesson: lesson)) {
                                ContinueCard(course: course, lesson: lesson)
                            }
                            .buttonStyle(.app)
                            .accessibilityIdentifier("learn-continue")
                        }
                        ProgressStrip()
                        NavigationLink {
                            LearnTransferView()
                        } label: {
                            Label("Transfer learning progress", systemImage: "arrow.left.arrow.right")
                                .font(.system(size: 15, weight: .semibold))
                        }
                        if let interview = library.interview, showHidden || !hidden.courses.contains(interview.id) {
                            NavigationLink(value: interview) { PracticeCard(course: interview) }
                                .buttonStyle(.app)
                                .opacity(hidden.courses.contains(interview.id) ? 0.55 : 1)
                                .accessibilityIdentifier("learn-practice")
                                .contentActions(packID: "course-\(interview.id)", title: interview.title, noun: "practice",
                                                isReady: ContentStore.shared.ready("course-\(interview.id)"),
                                                isHidden: hidden.courses.contains(interview.id), remove: $removing) { hidden.toggleCourse(interview.id) }
                        }
                        VStack(alignment: .leading, spacing: 12) {
                            Text("COURSES").sectionLabel()
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 8) {
                                    trackChip(nil)
                                    ForEach(tracks) { trackChip($0) }
                                }
                                .padding(.vertical, 2)
                            }
                            .scrollClipDisabled()
                        }
                        ForEach(track.map { [$0] } ?? tracks) { item in
                            trackSection(item)
                        }
                        HiddenFooter(count: hiddenCount, noun: hiddenCount == 1 ? "course" : "courses", showing: $showHidden,
                                     identifier: "learn-show-hidden")
                        Text("Touch and hold a course to download, remove or hide it.")
                            .font(.system(size: 13)).foregroundStyle(AppTheme.muted)
                            .padding(.horizontal, 4)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 4)
                .padding(.bottom, 32)
                .frame(maxWidth: 760)
                .frame(maxWidth: .infinity)
            }
            .background(AppTheme.background)
            .overlay { HolidaySeasonOverlay(baseIsAutomatic: baseAppearance == .system) }
            .navigationTitle("Learn")
            .removalConfirmation($removing)
            .toolbar { DownloadsLink() }
            .searchable(text: $query, prompt: "Search lessons and courses")
            .navigationDestination(for: Course.self) { CourseView(course: $0) }
            .navigationDestination(for: String.self) { id in
                LabDestination(id: id)
            }
            .navigationDestination(for: LessonRoute.self) { route in
                LessonView(course: route.course, lesson: route.lesson, onOpenProject: onOpenProject) { next in
                    path.removeLast()
                    path.append(LessonRoute(course: route.course, lesson: next))
                }
            }
            #if DEBUG
            .task(openFromLaunchArguments)
            #endif
        }
    }

    private var hiddenCount: Int {
        (library.courses.filter { hidden.courses.contains($0.id) }).count
    }

    /// The track's courses in order, hidden ones left out unless the person asked to see them.
    private func listed(_ item: LearnTrack) -> [Course] {
        item.courses(in: library.paths).filter { showHidden || !hidden.courses.contains($0.id) }
    }

    private func trackChip(_ item: LearnTrack?) -> some View {
        let active = track == item
        let tint = item?.tint ?? AppTheme.blue
        let count = item.map { listed($0).count } ?? tracks.reduce(0) { $0 + listed($1).count }
        let title = "\(item?.shortTitle ?? "All") · \(count)"
        return Button { withAnimation(.snappy(duration: 0.2)) { track = item } } label: {
            HStack(spacing: 6) {
                Image(systemName: item?.systemImage ?? "square.grid.2x2").font(.system(size: 11.5, weight: .bold))
                Text(title).font(.system(size: 13.5, weight: .semibold)).monospacedDigit()
            }
            .padding(.horizontal, 12)
            .frame(minHeight: 36)
            .foregroundStyle(active ? AppTheme.onBlue : AppTheme.secondary)
            .background(active ? tint : AppTheme.panel, in: Capsule())
            .overlay { if !active { Capsule().stroke(AppTheme.border, lineWidth: 1) } }
        }
        .buttonStyle(.app)
        .accessibilityLabel(title)
        .accessibilityAddTraits(active ? .isSelected : [])
        .accessibilityIdentifier("learn-track-\(item?.rawValue ?? "all")")
    }

    @ViewBuilder
    private func trackSection(_ item: LearnTrack) -> some View {
        let courses = listed(item)
        if !courses.isEmpty { trackBody(item, courses: courses) }
    }

    private func trackBody(_ item: LearnTrack, courses: [Course]) -> some View {
        let visible = courses.filter { !hidden.courses.contains($0.id) }
        let lessons = courses.reduce(0) { $0 + $1.lessons.count }
        let done = courses.reduce(0) { $0 + library.completedCount($1) }
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: item.systemImage)
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(item.tint)
                    .frame(width: 30, height: 30)
                    .background(item.tint.opacity(0.14), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text(item.title).font(.system(size: 19, weight: .bold))
                        .accessibilityAddTraits(.isHeader)
                    Text("\(courses.count) courses · \(lessons) lessons\(done > 0 ? " · \(done) done" : "")")
                        .font(.system(size: 13)).foregroundStyle(AppTheme.muted)
                }
                Spacer(minLength: 0)
            }
            if !visible.isEmpty {
                CompactSelectionControl(
                    packIDs: visible.map { "course-\($0.id)" },
                    title: "Download all",
                    downloadID: "download-track-\(item.rawValue)",
                    readyText: "Every course in \(item.title) is on this device.")
            }
            VStack(spacing: 0) {
                ForEach(Array(courses.enumerated()), id: \.element.id) { index, course in
                    let isHidden = hidden.courses.contains(course.id)
                    NavigationLink(value: course) {
                        PathRow(course: course, number: index + 1, isLast: index == courses.count - 1, tint: item.tint, isHidden: isHidden)
                    }
                    .buttonStyle(.app)
                    .contentActions(packID: "course-\(course.id)", title: course.title, noun: "course", isReady: ContentStore.shared.ready("course-\(course.id)"), isHidden: isHidden, remove: $removing) {
                        withAnimation(.snappy(duration: 0.2)) { hidden.toggleCourse(course.id) }
                    }
                }
            }
            .padding(14)
            .panelCard(cornerRadius: 18)
        }
        .padding(.top, 4)
    }

    /// Lessons and courses whose titles match, across the whole library.
    @ViewBuilder
    private var searchResults: some View {
        let courses = library.courses.filter { "\($0.title) \($0.summary)".localizedCaseInsensitiveContains(query) }
        let lessons = library.courses.flatMap { course in
            course.lessons.filter { $0.title.localizedCaseInsensitiveContains(query) }.map { (course, $0) }
        }
        if courses.isEmpty && lessons.isEmpty {
            ContentUnavailableView.search(text: query)
        }
        if !courses.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("COURSES · \(courses.count)").sectionLabel()
                ForEach(courses) { course in
                    NavigationLink(value: course) {
                        SearchRow(title: course.title, detail: "\(course.lessons.count) \(course.kind == "interview" ? "tasks" : "lessons")",
                                  systemImage: course.kind == "interview" ? "stopwatch" : LearnTrack.track(of: course).systemImage,
                                  tint: course.kind == "interview" ? AppTheme.violet : LearnTrack.track(of: course).tint)
                    }
                    .buttonStyle(.app)
                }
            }
        }
        if !lessons.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("LESSONS · \(lessons.count)").sectionLabel()
                ForEach(lessons.prefix(60), id: \.1.id) { course, lesson in
                    NavigationLink(value: LessonRoute(course: course, lesson: lesson)) {
                        SearchRow(title: lesson.title, detail: course.title,
                                  systemImage: library.completed.contains(lesson.id) ? "checkmark.circle.fill" : "book",
                                  tint: library.completed.contains(lesson.id) ? AppTheme.mint : AppTheme.blue)
                    }
                    .buttonStyle(.app)
                    .accessibilityIdentifier("search-lesson-\(lesson.id)")
                }
                if lessons.count > 60 {
                    Text("Showing 60 of \(lessons.count). Type more to narrow it down.")
                        .font(.system(size: 13)).foregroundStyle(AppTheme.muted)
                }
            }
        }
    }

    #if DEBUG
    /// For screenshots: -openCourse foundations, -openLesson values-and-names.
    private func openFromLaunchArguments() {
        let defaults = UserDefaults.standard
        if let id = defaults.string(forKey: "openCourse"), let course = library.courses.first(where: { $0.id == id }) {
            path.append(course)
        }
        if let id = defaults.string(forKey: "openLesson") {
            for course in library.courses {
                if let lesson = course.lessons.first(where: { $0.id == id }) { path.append(LessonRoute(course: course, lesson: lesson)) }
            }
        }
    }
    #endif
}

private struct SearchRow: View {
    let title: String
    let detail: String
    let systemImage: String
    let tint: Color

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: systemImage)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 36, height: 36)
                .background(tint.opacity(0.13), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 15.5, weight: .semibold)).foregroundStyle(AppTheme.primary)
                    .multilineTextAlignment(.leading)
                Text(detail).font(.system(size: 13)).foregroundStyle(AppTheme.muted).lineLimit(1)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(AppTheme.muted)
        }
        .padding(12)
        .panelCard(cornerRadius: 14)
        .contentShape(Rectangle())
    }
}

/// How far along you are, across every course.
private struct ProgressStrip: View {
    @State private var library = CourseLibrary.shared

    var body: some View {
        let paths = library.paths
        let lessons = paths.reduce(0) { $0 + $1.lessons.count }
        let done = paths.reduce(0) { $0 + library.completedCount($1) }
        let finished = paths.filter { !$0.lessons.isEmpty && library.completedCount($0) == $0.lessons.count }.count
        let solved = library.interview.map { library.completedCount($0) } ?? 0
        let tasks = library.interview?.lessons.count ?? 0
        HStack(spacing: 8) {
            fact("\(done)", "of \(lessons) lessons", systemImage: "book.fill", tint: AppTheme.blue)
            fact("\(finished)", "of \(paths.count) courses", systemImage: "flag.checkered", tint: AppTheme.mint)
            if tasks > 0 { fact("\(solved)", "of \(tasks) tasks", systemImage: "stopwatch.fill", tint: AppTheme.violet) }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("learn-progress")
    }

    private func fact(_ value: String, _ label: String, systemImage: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 5) {
                Image(systemName: systemImage).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(tint)
                Text(value).font(.system(size: 18, weight: .bold, design: .rounded)).monospacedDigit()
            }
            Text(label).font(.system(size: 12)).foregroundStyle(AppTheme.muted).lineLimit(1).minimumScaleFactor(0.85)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .panelCard(cornerRadius: 14)
    }
}

struct LessonRoute: Hashable {
    let course: Course
    let lesson: Lesson
}

extension CourseLibrary {
    /// Whether any lesson was opened or passed. Until then Learn offers both ways in.
    var hasStarted: Bool { lastLessonID != nil || !completed.isEmpty }

    /// Where to pick up: the lesson you left unfinished, or the one after it.
    var nextLesson: (Course, Lesson)? {
        if let (course, lesson) = lastLesson {
            if !completed.contains(lesson.id) { return (course, lesson) }
            if let next = course.lessons.first(where: { !completed.contains($0.id) }) { return (course, next) }
        }
        for course in paths {
            if let next = course.lessons.first(where: { !completed.contains($0.id) }) { return (course, next) }
        }
        return nil
    }

    func next(after lesson: Lesson, in course: Course) -> Lesson? {
        guard let index = course.lessons.firstIndex(of: lesson), index + 1 < course.lessons.count else { return nil }
        return course.lessons[index + 1]
    }

    func minutes(_ course: Course) -> Int {
        course.lessons.reduce(0) { $0 + ($1.minutes ?? 25) }
    }
}

/// "3 h 20 min" rather than "200 min".
private func duration(_ minutes: Int) -> String {
    minutes < 60 ? "\(minutes) min" : minutes % 60 == 0 ? "\(minutes / 60) h" : "\(minutes / 60) h \(minutes % 60) min"
}

private struct ProgressBar: View {
    let value: Double
    var tint: Color = AppTheme.blue
    var track: Color = AppTheme.raised

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Capsule().fill(track)
                Capsule().fill(tint).frame(width: max(value > 0 ? 6 : 0, geometry.size.width * min(1, value)))
            }
        }
        .frame(height: 6)
    }
}

private struct ProgressRing: View {
    let value: Double
    var size: CGFloat = 36
    var tint: Color = AppTheme.blue

    var body: some View {
        ZStack {
            Circle().stroke(AppTheme.raised, lineWidth: 4)
            Circle()
                .trim(from: 0, to: min(1, value))
                .stroke(value >= 1 ? AppTheme.mint : tint, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .frame(width: size, height: size)
    }
}

private struct ContinueCard: View {
    let course: Course
    let lesson: Lesson
    @State private var library = CourseLibrary.shared

    var body: some View {
        let done = library.completedCount(course)
        let index = (course.lessons.firstIndex(of: lesson) ?? 0) + 1
        let started = library.lastLessonID != nil
        VStack(alignment: .leading, spacing: 0) {
            Text(started ? "CONTINUE" : "START HERE")
                .font(.system(size: 12, weight: .bold)).kerning(0.7)
                .foregroundStyle(AppTheme.selectionInk)
            Text(lesson.title)
                .font(.system(size: 24, weight: .bold))
                .multilineTextAlignment(.leading)
                .padding(.top, 6)
            Text("\(course.title) · lesson \(index) of \(course.lessons.count) · \(lesson.minutes ?? 25) min")
                .font(.system(size: 14))
                .foregroundStyle(AppTheme.secondary)
                .padding(.top, 4)
            HStack(spacing: 12) {
                ProgressBar(value: Double(done) / Double(max(1, course.lessons.count)), track: AppTheme.panel)
                Text("\(done)/\(course.lessons.count)")
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .foregroundStyle(AppTheme.selectionInk)
            }
            .padding(.top, 16)
            HStack(spacing: 6) {
                Text(started ? "Continue lesson" : "Start lesson")
                Image(systemName: "arrow.right")
            }
            .font(.system(size: 16, weight: .semibold))
            .foregroundStyle(AppTheme.onBlue)
            .frame(maxWidth: .infinity, minHeight: 48)
            .background(AppTheme.blue, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .padding(.top, 16)
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AppTheme.selection, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }
}

/// One course on the path: a node on a line, with its progress.
private struct PathRow: View {
    let course: Course
    let number: Int
    let isLast: Bool
    var tint: Color = AppTheme.blue
    var isHidden = false
    @State private var library = CourseLibrary.shared
    @State private var store = ContentStore.shared

    var body: some View {
        let offline = store.ready("course-\(course.id)")
        let done = library.completedCount(course)
        let total = course.lessons.count
        let finished = done == total && total > 0
        let current = !finished && (done > 0 || (library.hasStarted && library.nextLesson?.0.id == course.id))
        HStack(alignment: .top, spacing: 14) {
            VStack(spacing: 0) {
                ZStack {
                    ProgressRing(value: Double(done) / Double(max(1, total)), size: 38, tint: tint)
                    if finished {
                        Image(systemName: "checkmark").font(.system(size: 14, weight: .heavy)).foregroundStyle(AppTheme.mint)
                    } else {
                        Text("\(number)").font(.system(size: 14, weight: .heavy, design: .rounded))
                            .foregroundStyle(current ? tint : AppTheme.secondary)
                    }
                }
                if !isLast {
                    Rectangle().fill(finished ? AppTheme.mint.opacity(0.5) : AppTheme.border).frame(width: 2).frame(maxHeight: .infinity)
                }
            }
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline) {
                    Text(course.title).font(.system(size: 16.5, weight: .semibold)).multilineTextAlignment(.leading)
                    Spacer(minLength: 8)
                    Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(AppTheme.muted)
                }
                Text(course.summary)
                    .font(.system(size: 13.5))
                    .foregroundStyle(AppTheme.secondary)
                    .multilineTextAlignment(.leading)
                    .lineLimit(2)
                HStack(spacing: 6) {
                    if current, !finished {
                        Text(done > 0 ? "In progress" : "Up next")
                            .font(.system(size: 11.5, weight: .bold))
                            .foregroundStyle(AppTheme.onBlue)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(tint, in: Capsule())
                    }
                    Text(finished ? "Done · \(total) lessons" : "\(course.level.map { "\($0) · " } ?? "")\(total) lessons · \(duration(library.minutes(course)))\(done > 0 ? " · \(done) done" : "")")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(finished ? AppTheme.mint : current ? tint : AppTheme.muted)
                    if offline {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(AppTheme.mint)
                            .accessibilityLabel("Downloaded")
                    }
                    if isHidden { HiddenTag() }
                }
                .padding(.top, 1)
            }
            .padding(.top, 1)
            .padding(.bottom, isLast ? 0 : 18)
        }
        .contentShape(Rectangle())
        .opacity(isHidden ? 0.55 : 1)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("course-\(course.id)")
    }
}

private struct PracticeCard: View {
    let course: Course
    @State private var library = CourseLibrary.shared

    var body: some View {
        let done = library.completedCount(course)
        let levels = ["Easy", "Medium", "Hard"].map { level in (level, course.lessons.filter { $0.level == level }.count) }.filter { $0.1 > 0 }
        HStack(spacing: 14) {
            Image(systemName: "stopwatch")
                .font(.system(size: 19, weight: .semibold))
                .foregroundStyle(AppTheme.violet)
                .frame(width: 46, height: 46)
                .background(AppTheme.violet.opacity(0.14), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
            VStack(alignment: .leading, spacing: 4) {
                Text(course.title).font(.system(size: 16.5, weight: .semibold))
                Text("\(done) of \(course.lessons.count) solved · timed, with real tests")
                    .font(.system(size: 13)).foregroundStyle(AppTheme.muted)
                if !levels.isEmpty {
                    HStack(spacing: 6) {
                        ForEach(levels, id: \.0) { level, count in
                            Text("\(count) \(level.lowercased())")
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(level == "Easy" ? AppTheme.mint : level == "Medium" ? AppTheme.amber : AppTheme.coralInk)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background((level == "Easy" ? AppTheme.mint : level == "Medium" ? AppTheme.amber : AppTheme.coral).opacity(0.12), in: Capsule())
                        }
                    }
                }
            }
            Spacer(minLength: 8)
            Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold)).foregroundStyle(AppTheme.muted)
        }
        .padding(14)
        .background {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(LinearGradient(colors: [AppTheme.violet.opacity(0.10), AppTheme.panel], startPoint: .topLeading, endPoint: .bottomTrailing))
        }
        .overlay { RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(AppTheme.violet.opacity(0.2), lineWidth: 1) }
    }
}

// MARK: - Where to start

/// The two ways into Learn. Each opens its course, which shows its level, what it
/// assumes and where it runs before the first lesson.
enum LearnEntrance: String, CaseIterable, Identifiable {
    case new, experienced

    var id: String { rawValue }

    /// The course this way in leads to.
    var courseID: String {
        switch self {
        case .new: "first-steps"
        case .experienced: "foundations"
        }
    }

    var title: String {
        switch self {
        case .new: "I'm new to programming"
        case .experienced: "I already program and I'm learning Python"
        }
    }

    var systemImage: String {
        switch self {
        case .new: "figure.walk"
        case .experienced: "chevron.left.forwardslash.chevron.right"
        }
    }

    var tint: Color {
        switch self {
        case .new: AppTheme.mint
        case .experienced: AppTheme.blue
        }
    }
}

private struct EntranceChoice: Identifiable {
    let entrance: LearnEntrance
    let course: Course
    var id: String { entrance.id }
}

/// Shown until a first lesson is opened: both ways in, side by side in importance.
private struct StartChoices: View {
    @State private var library = CourseLibrary.shared

    var body: some View {
        let choices = LearnEntrance.allCases.compactMap { entrance in
            library.courses.first { $0.id == entrance.courseID }.map { EntranceChoice(entrance: entrance, course: $0) }
        }
        if !choices.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text("WHERE TO START").sectionLabel()
                ForEach(choices) { choice in
                    NavigationLink(value: choice.course) {
                        EntranceCard(entrance: choice.entrance, course: choice.course)
                    }
                    .buttonStyle(.app)
                    .accessibilityIdentifier("learn-entrance-\(choice.entrance.rawValue)")
                }
            }
        }
    }
}

private struct EntranceCard: View {
    let entrance: LearnEntrance
    let course: Course
    @State private var library = CourseLibrary.shared
    @State private var store = ContentStore.shared

    var body: some View {
        let facts = [course.level, "\(course.lessons.count) lessons", duration(library.minutes(course))].compactMap { $0 }
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: entrance.systemImage)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(entrance.tint)
                .frame(width: 42, height: 42)
                .background(entrance.tint.opacity(0.14), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(entrance.title)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(AppTheme.primary)
                    .multilineTextAlignment(.leading)
                Text("\(course.title) · \(facts.joined(separator: " · "))")
                    .font(.system(size: 13.5, weight: .medium))
                    .foregroundStyle(AppTheme.secondary)
                    .multilineTextAlignment(.leading)
                Group {
                    if let assumes = course.assumptions(in: library) { Text(assumes) }
                    Text(course.whereItRuns(in: store))
                }
                .font(.system(size: 13))
                .foregroundStyle(AppTheme.muted)
                .multilineTextAlignment(.leading)
            }
            Spacer(minLength: 8)
            Image(systemName: "chevron.right")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(AppTheme.muted)
                .padding(.top, 4)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .panelCard(cornerRadius: 18)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// Who a course is for and what it needs, shown above its lessons: the level and
/// prerequisites from the course file, and what its download brings.
private struct CourseAbout: View {
    let course: Course
    @State private var library = CourseLibrary.shared
    @State private var store = ContentStore.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let level = course.level { fact(level, systemImage: "chart.bar") }
            if let assumes = course.assumptions(in: library) { fact(assumes, systemImage: "books.vertical") }
            fact(course.whereItRuns(in: store), systemImage: "iphone")
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("course-about")
    }

    private func fact(_ text: String, systemImage: String) -> some View {
        Label {
            Text(text).fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: systemImage).foregroundStyle(AppTheme.muted)
        }
        .font(.system(size: 13.5))
        .foregroundStyle(AppTheme.secondary)
    }
}

extension Course {
    /// What the course assumes you know, from its prerequisites. Nil when the course does not say.
    @MainActor func assumptions(in library: CourseLibrary) -> String? {
        guard let prerequisites else { return nil }
        if prerequisites.isEmpty { return "No programming experience needed" }
        let titles = prerequisites.map { id in library.courses.first { $0.id == id }?.title ?? id }
        return "Assumes what \(spokenList(titles)) \(titles.count == 1 ? "covers" : "cover")"
    }

    /// Where its code runs in the app, and the packages and data its download brings.
    @MainActor func whereItRuns(in store: ContentStore) -> String {
        let needs = store.catalog.closure("course-\(id)").filter { $0.kind != "course" }.map(\.title)
        return needs.isEmpty ? "Runs on this device. No extra packages needed"
            : "Runs on this device. Also downloads \(spokenList(needs))"
    }
}

/// "A", "A and B", "A, B and C".
private func spokenList(_ items: [String]) -> String {
    guard let last = items.last, items.count > 1 else { return items.first ?? "" }
    return items.dropLast().joined(separator: ", ") + " and " + last
}

// MARK: - Course

struct CourseView: View {
    let course: Course
    @State private var library = CourseLibrary.shared
    @State private var hidden = HiddenContent.shared
    @State private var removing: RemovalTarget?

    private var isInterview: Bool { course.kind == "interview" }

    var body: some View {
        let course = library.courses.first(where: { $0.id == self.course.id }) ?? self.course
        let done = library.completedCount(course)
        let next = course.lessons.first { !library.completed.contains($0.id) }
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                ContentDownloadCard(packID: "course-\(course.id)").padding(.bottom, 16)
                VStack(alignment: .leading, spacing: 0) {
                    Text(course.summary)
                        .font(.system(size: 15.5))
                        .foregroundStyle(AppTheme.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    CourseAbout(course: course).padding(.top, 14)
                    HStack(spacing: 16) {
                        stat("\(course.lessons.count)", isInterview ? "tasks" : "lessons")
                        stat(duration(library.minutes(course)), "in total")
                        stat("\(done)", isInterview ? "solved" : "done")
                    }
                    .padding(.top, 16)
                    ProgressBar(value: Double(done) / Double(max(1, course.lessons.count)), tint: done == course.lessons.count ? AppTheme.mint : AppTheme.blue)
                        .padding(.top, 14)
                    if let next {
                        NavigationLink(value: LessonRoute(course: course, lesson: next)) {
                            HStack(spacing: 6) {
                                Text(done == 0 ? "Start: \(next.title)" : "Continue: \(next.title)").lineLimit(1)
                                Image(systemName: "arrow.right")
                            }
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(AppTheme.onBlue)
                            .padding(.horizontal, 16)
                            .frame(maxWidth: .infinity, minHeight: 48)
                            .background(AppTheme.blue, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                        .buttonStyle(.app)
                        .padding(.top, 16)
                    }
                }
                .padding(18)
                .panelCard(cornerRadius: 20)

                Text(isInterview ? "TASKS" : "LESSONS").sectionLabel().padding(.top, 26).padding(.bottom, 10)
                VStack(spacing: 0) {
                    ForEach(Array(course.lessons.enumerated()), id: \.element.id) { index, lesson in
                        NavigationLink(value: LessonRoute(course: course, lesson: lesson)) {
                            LessonRow(
                                lesson: lesson,
                                number: index + 1,
                                state: library.completed.contains(lesson.id) ? .done : lesson.id == next?.id ? .current : .upcoming,
                                isInterview: isInterview,
                                isLast: index == course.lessons.count - 1
                            )
                        }
                        .buttonStyle(.app)
                        .accessibilityIdentifier("lesson-\(lesson.id)")
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 32)
            .frame(maxWidth: 760)
            .frame(maxWidth: .infinity)
        }
        .background(AppTheme.background)
        .navigationTitle(course.title)
        .navigationBarTitleDisplayMode(.large)
        .toolbar(.hidden, for: .tabBar)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    ContentActionItems(packID: "course-\(course.id)", noun: isInterview ? "practice" : "course",
                                       isReady: ContentStore.shared.ready("course-\(course.id)"),
                                       isHidden: hidden.courses.contains(course.id),
                                       toggleHidden: { hidden.toggleCourse(course.id) },
                                       requestRemoval: { removing = RemovalTarget(packID: "course-\(course.id)", title: course.title) })
                } label: {
                    Label("Course options", systemImage: "ellipsis.circle")
                }
                .accessibilityIdentifier("course-menu")
            }
        }
        .removalConfirmation($removing)
    }

    private func stat(_ value: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(value).font(.system(size: 19, weight: .bold, design: .rounded))
            Text(label).font(.system(size: 12.5)).foregroundStyle(AppTheme.muted)
        }
    }
}

private struct LessonRow: View {
    enum State { case done, current, upcoming }

    let lesson: Lesson
    let number: Int
    let state: State
    let isInterview: Bool
    let isLast: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            VStack(spacing: 0) {
                ZStack {
                    switch state {
                    case .done:
                        Circle().fill(AppTheme.mint)
                        Image(systemName: "checkmark").font(.system(size: 13, weight: .heavy)).foregroundStyle(AppTheme.panel)
                    case .current:
                        Circle().fill(AppTheme.blue)
                        Text("\(number)").font(.system(size: 14, weight: .heavy, design: .rounded)).foregroundStyle(AppTheme.onBlue)
                    case .upcoming:
                        Circle().stroke(AppTheme.border, lineWidth: 2)
                        Text("\(number)").font(.system(size: 14, weight: .bold, design: .rounded)).foregroundStyle(AppTheme.muted)
                    }
                }
                .frame(width: 32, height: 32)
                .padding(.top, state == .current ? 14 : 10)
                if !isLast {
                    Rectangle().fill(state == .done ? AppTheme.mint.opacity(0.5) : AppTheme.border).frame(width: 2).frame(maxHeight: .infinity)
                }
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(lesson.title)
                    .font(.system(size: 16.5, weight: state == .current ? .bold : .semibold))
                    .foregroundStyle(state == .upcoming ? AppTheme.secondary : AppTheme.primary)
                    .multilineTextAlignment(.leading)
                HStack(spacing: 6) {
                    ForEach(details, id: \.self) { detail in
                        Text(detail)
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(AppTheme.muted)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(AppTheme.raised, in: Capsule())
                    }
                }
                if state == .current {
                    Text("Up next")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(AppTheme.selectionInk)
                        .padding(.top, 2)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(state == .current ? 14 : 10)
            .background {
                if state == .current {
                    RoundedRectangle(cornerRadius: 14, style: .continuous).fill(AppTheme.selection)
                }
            }
            .padding(.bottom, isLast ? 0 : 6)
            Image(systemName: "chevron.right")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(AppTheme.muted)
                .padding(.top, state == .current ? 22 : 18)
        }
        .contentShape(Rectangle())
    }

    private var details: [String] {
        var parts: [String] = []
        if isInterview, let level = lesson.level { parts.append(level) }
        parts.append("\(lesson.minutes ?? 25) min")
        if lesson.body.isEmpty {
            parts.append("Download course to open")
            return parts
        }
        if !isInterview {
            let count = LessonOutline.sections(of: lesson).count
            parts.append("\(count) \(count == 1 ? "part" : "parts")")
        }
        parts.append("\(lesson.checks.count) checks")
        return parts
    }
}

// MARK: - Lesson

/// A lesson's text split at its `##` headings, so it can be read one part at a time.
enum LessonOutline {
    struct Section: Identifiable, Hashable {
        let id: Int
        let title: String
        let markdown: String
    }

    static func sections(of lesson: Lesson) -> [Section] {
        var sections: [Section] = []
        var title = "Idea"
        var lines: [String] = []
        var inFence = false

        func flush() {
            let text = lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty { sections.append(Section(id: sections.count, title: title, markdown: text)) }
            lines = []
        }

        for raw in lesson.body.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = String(raw)
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") { inFence.toggle() }
            if !inFence, trimmed.hasPrefix("# ") { continue }
            if !inFence, trimmed.hasPrefix("## ") {
                flush()
                title = String(trimmed.dropFirst(3))
                continue
            }
            lines.append(line)
        }
        flush()
        return sections
    }
}

private enum LessonMode: String, CaseIterable {
    case read = "Lesson"
    case code = "Code"
}

/// A lesson or an interview task. On a phone, reading and coding take turns on the
/// whole screen; Run and Check sit at the bottom, under the thumb. On a wide screen
/// they stand side by side.
struct LessonView: View {
    let course: Course
    let lesson: Lesson
    let onOpenProject: (Project) -> Void
    var onNext: ((Lesson) -> Void)?
    @State private var library = CourseLibrary.shared

    var body: some View {
        DownloadGate(packID: "course-\(course.id)") {
            if let resolved = library.courses.first(where: { $0.id == course.id }),
               let current = resolved.lessons.first(where: { $0.id == lesson.id }) {
                InstalledLessonView(course: resolved, lesson: current, onOpenProject: onOpenProject, onNext: onNext)
                    // A course update that changes the task opens the lesson afresh, moving earlier code aside.
                    .id(current.currentRevision)
            }
        }.navigationTitle(lesson.title)
    }
}

private struct InstalledLessonView: View {
    let course: Course
    let lesson: Lesson
    let onOpenProject: (Project) -> Void
    var onNext: ((Lesson) -> Void)?

    @State private var mode: LessonMode = .read
    @State private var code = ""
    @State private var cursor = 0
    @State private var results: [CheckResult] = []
    @State private var reportError: String?
    @State private var hintsShown = 0
    @State private var showSolution = false
    @State private var showTask = true
    @State private var reportKind: ReportKind?
    @State private var visibleSections: Set<Int> = []
    @State private var library = CourseLibrary.shared
    @State private var failure: String?
    @State private var started = Date()
    @State private var bridge = EditorKeyboardBridge()
    /// The code the results shown ran on.
    @State private var checkedCode: String?
    /// Code kept from earlier versions of the lesson.
    @State private var keptDrafts: [KeptDraft] = []
    @State private var showsKeptNotice = false
    @State private var hidesChangeNotice = false
    @State private var showsEarlierCode = false
    @State private var shareLesson = false
    @State private var lessonHost = MCPHost.shared
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.dismiss) private var dismiss

    private let session = RunSession.shared
    private var drafts: LessonDraftStore { .standard }
    private var isInterview: Bool { course.kind == "interview" }
    private var isDone: Bool { library.completed.contains(lesson.id) }
    private var nextLesson: Lesson? { onNext == nil ? nil : library.next(after: lesson, in: course) }
    private var isLastLesson: Bool { library.next(after: lesson, in: course) == nil }
    private var sections: [LessonOutline.Section] { LessonOutline.sections(of: lesson) }
    private var passed: Int { results.filter(\.ok).count }
    private var allPassed: Bool { !results.isEmpty && passed == results.count }
    /// The results shown ran on code since changed in the editor.
    private var resultsAreStale: Bool { (!results.isEmpty || reportError != nil) && checkedCode != nil && checkedCode != code }
    private var passedEarlier: Bool { library.passedEarlierVersion(lesson) }
    private var checkAgainTitle: String { isInterview ? "Test again" : "Check again" }
    private var isWide: Bool { sizeClass == .regular }
    private var index: Int { (course.lessons.firstIndex(of: lesson) ?? 0) + 1 }

    enum ReportKind: String, Identifiable {
        case run, check
        var id: String { rawValue }
    }

    var body: some View {
        Group {
            if isWide {
                HStack(spacing: 0) {
                    VStack(spacing: 0) {
                        sectionStrip
                        reader
                    }
                    .frame(maxWidth: .infinity)
                    Rectangle().fill(AppTheme.border).frame(width: 1)
                    VStack(spacing: 0) {
                        coder
                        actionBar(showsModes: false)
                    }
                    .frame(maxWidth: .infinity)
                }
            } else {
                VStack(spacing: 0) {
                    if mode == .read {
                        sectionStrip
                        reader
                    } else {
                        coder
                    }
                    actionBar(showsModes: true)
                }
            }
        }
        .background(AppTheme.background)
        .navigationTitle(isInterview ? (lesson.level.map { "\($0) task" } ?? "Interview") : "Lesson \(index) of \(course.lessons.count)")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .tabBar)
        .toolbar {
            ToolbarItem(placement: .secondaryAction) {
                Button("Share lesson with an MCP client", systemImage: "point.3.connected.trianglepath.dotted") {
                    shareLesson = true
                }
            }
            if isInterview {
                ToolbarItem(placement: .primaryAction) {
                    Text(timerInterval: started...started.addingTimeInterval(TimeInterval((lesson.minutes ?? 25) * 60)), countsDown: true)
                        .font(.system(size: 16, weight: .bold, design: .monospaced))
                        .foregroundStyle(AppTheme.amber)
                }
            }
        }
        .sheet(item: $reportKind) { kind in
            reportSheet(kind: kind)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
                .presentationBackgroundInteraction(.enabled(upThrough: .medium))
        }
        .sheet(isPresented: $showsEarlierCode) {
            EarlierCodeSheet(drafts: keptDrafts, currentRevision: lesson.currentRevision, editorCode: code, starter: lesson.starter, onPutBack: putBack)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $shareLesson) {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text("Connect a lesson").font(.title2.bold())
                    Text("The local connection uses unencrypted HTTP. Use a trusted network. The client can read this lesson and draft for up to 30 minutes while the lesson is open.")
                        .foregroundStyle(AppTheme.secondary)
                    if lessonHost.isRunning, lessonHost.lessonAccess?.id == lesson.id {
                        MCPActiveCard(host: lessonHost)
                    } else {
                        Button(lessonHost.isRunning ? "Switch sharing to this lesson" : "Start read-only sharing", action: startLessonSharing)
                            .buttonStyle(.borderedProminent)
                    }
                    if let failure = lessonHost.failure { Text(failure).foregroundStyle(AppTheme.coralInk) }
                }
                .padding()
            }
            .background(AppTheme.background)
        }
        .onAppear(perform: load)
        .onDisappear {
            saveDraft()
            if lessonHost.lessonAccess?.id == lesson.id { lessonHost.stop() }
        }
        .onChange(of: code) { saveDraft() }
    }

    // MARK: Reading

    private var currentSection: Int { visibleSections.min() ?? 0 }

    /// The parts of the lesson, always on screen above the text, never scrolled away.
    private var sectionStrip: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(sections) { section in
                        chip(section.title, number: section.id + 1, active: currentSection == section.id && !visibleSections.contains(Self.taskID)) {
                            NotificationCenter.default.post(name: .lessonJump, object: section.id)
                        }
                        .id(section.id)
                    }
                    chip(isInterview ? "Task" : "Your task", number: nil, active: visibleSections.contains(Self.taskID)) {
                        NotificationCenter.default.post(name: .lessonJump, object: Self.taskID)
                    }
                    .id(Self.taskID)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
            }
            .onChange(of: currentSection) { withAnimation { proxy.scrollTo(currentSection, anchor: .center) } }
        }
        .background(AppTheme.background)
        .overlay(alignment: .bottom) { Rectangle().fill(AppTheme.border).frame(height: 1) }
    }

    private func chip(_ title: String, number: Int?, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let number {
                    Text("\(number)").font(.system(size: 12, weight: .heavy, design: .rounded))
                        .foregroundStyle(active ? AppTheme.onBlue : AppTheme.muted)
                } else {
                    Image(systemName: "checklist").font(.system(size: 12, weight: .bold))
                        .foregroundStyle(active ? AppTheme.onBlue : AppTheme.amber)
                }
                Text(title).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                    .foregroundStyle(active ? AppTheme.onBlue : AppTheme.primary)
            }
            .padding(.horizontal, 12)
            .frame(height: 34)
            .background(active ? AppTheme.blue : AppTheme.panel, in: Capsule())
            .overlay { if !active { Capsule().stroke(AppTheme.border, lineWidth: 1) } }
        }
        .buttonStyle(.app)
    }

    private static let taskID = 10_000

    private var reader: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Text(isInterview ? course.title.uppercased() : "\(course.title.uppercased()) · \(lesson.minutes ?? 25) MIN")
                        .sectionLabel()
                    Text(lesson.title)
                        .font(.system(size: 30, weight: .bold))
                        .padding(.top, 6)
                        .padding(.bottom, 8)
                    ForEach(LabCatalog.all.filter { ($0.lessons ?? []).contains(lesson.id) }) { lab in
                        NavigationLink(value: lab.id) {
                            Label("Practice in Lab: \(lab.title)", systemImage: "flask")
                                .font(.system(size: 14, weight: .semibold))
                                .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.app)
                        .accessibilityIdentifier("lesson-lab-\(lab.id)")
                        LessonLabTryLink(lab: lab, lesson: lesson, code: code)
                    }
                    ForEach(sections) { section in
                        VStack(alignment: .leading, spacing: 10) {
                            if section.id > 0 || sections.count > 1 {
                                HStack(spacing: 10) {
                                    Text("\(section.id + 1)")
                                        .font(.system(size: 13, weight: .heavy, design: .rounded))
                                        .foregroundStyle(AppTheme.selectionInk)
                                        .frame(width: 26, height: 26)
                                        .background(AppTheme.selection, in: Circle())
                                    Text(section.title).font(.system(size: 20, weight: .bold))
                                }
                            }
                            MarkdownBlocks(markdown: section.markdown, onRun: runExample)
                        }
                        .padding(.top, 22)
                        .id(section.id)
                        .onScrollVisibilityChange(threshold: 0.2) { visible in
                            if visible { visibleSections.insert(section.id) } else { visibleSections.remove(section.id) }
                        }
                    }
                    taskCard
                        .padding(.top, 28)
                        .id(Self.taskID)
                        .onScrollVisibilityChange(threshold: 0.5) { visible in
                            if visible { visibleSections.insert(Self.taskID) } else { visibleSections.remove(Self.taskID) }
                        }
                }
                .padding(.horizontal, 20)
                .padding(.top, 14)
                .padding(.bottom, 32)
                .frame(maxWidth: 720, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
            .onReceive(NotificationCenter.default.publisher(for: .lessonJump)) { note in
                guard let target = note.object as? Int else { return }
                withAnimation { proxy.scrollTo(target, anchor: .top) }
            }
        }
    }

    private var taskCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "checklist").foregroundStyle(AppTheme.amber)
                Text(isInterview ? "Task" : "Your task").font(.system(size: 18, weight: .bold))
                Spacer()
                if passedEarlier {
                    Label("Passed an earlier version", systemImage: "checkmark.circle")
                        .font(.system(size: 13.5, weight: .semibold)).foregroundStyle(AppTheme.amber)
                        .accessibilityIdentifier("lesson-passed-earlier")
                } else if library.completed.contains(lesson.id) {
                    Label("Done", systemImage: "checkmark.circle.fill")
                        .font(.system(size: 13.5, weight: .semibold)).foregroundStyle(AppTheme.mint)
                }
            }
            Text(MarkdownRenderer.inlineText(lesson.task)).font(.system(size: 15.5))
            VStack(alignment: .leading, spacing: 7) {
                ForEach(lesson.checks, id: \.self) { check in
                    let result = results.first { $0.name == check.name }
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Image(systemName: result == nil ? "circle" : result!.ok ? "checkmark.circle.fill" : "xmark.circle.fill")
                            .font(.system(size: 13))
                            .foregroundStyle(result == nil || resultsAreStale ? AppTheme.muted : result!.ok ? AppTheme.mint : AppTheme.coral)
                        Text(check.name).font(.system(size: 14)).foregroundStyle(AppTheme.secondary)
                    }
                }
            }
            if resultsAreStale {
                StaleResultsNote(checkTitle: checkAgainTitle, onCheck: check)
            }
            if !keptDrafts.isEmpty {
                Button { showsEarlierCode = true } label: {
                    Label("Your earlier code", systemImage: "clock.arrow.circlepath")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(AppTheme.blue)
                }
                .buttonStyle(.app)
                .accessibilityIdentifier("lesson-earlier-code")
            }
            if !isWide {
                Button {
                    withAnimation(.snappy) { mode = .code }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "chevron.left.forwardslash.chevron.right")
                        Text("Write the code")
                    }
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(AppTheme.onBlue)
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .background(AppTheme.blue, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.app)
                .accessibilityIdentifier("lesson-start-coding")
            }
        }
        .padding(16)
        .panelCard(cornerRadius: 18)
    }

    // MARK: Coding

    private var coder: some View {
        VStack(spacing: 0) {
            taskStrip
            if !hidesChangeNotice, showsKeptNotice || passedEarlier {
                LessonChangeNotice(
                    keptEarlier: showsKeptNotice, passedEarlier: passedEarlier, checkTitle: checkAgainTitle,
                    onViewEarlier: { showsEarlierCode = true }, onCheck: check, onHide: { hidesChangeNotice = true }
                )
            }
            if hintsShown > 0, let hint = lesson.hints.prefix(hintsShown).last {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "lightbulb.fill").foregroundStyle(AppTheme.amber)
                    Text("Hint \(hintsShown) of \(lesson.hints.count). \(hint)")
                        .font(.system(size: 14))
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Button { hintsShown = 0 } label: {
                        Image(systemName: "xmark").font(.system(size: 12, weight: .bold)).foregroundStyle(AppTheme.muted)
                            .frame(width: 28, height: 28)
                    }
                    .buttonStyle(.app)
                    .accessibilityLabel("Hide hint")
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(AppTheme.warnPanel)
            }
            SyntaxCodeEditor(
                text: $code,
                cursorOffset: $cursor,
                filePath: "solution.py",
                isEditable: !session.isBusy,
                tracksTyping: false,
                wrapsLines: true,
                navigationTarget: nil,
                keyboardBridge: bridge,
                onRequestCompletion: {}
            )
        }
    }

    /// The task, one tap away while coding. Collapsed, it is a single line.
    private var taskStrip: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                withAnimation(.snappy) { showTask.toggle() }
            } label: {
                HStack(spacing: 8) {
                    FileIconView(name: "solution.py")
                    Text(showTask ? "Task" : lesson.title)
                        .font(.system(size: 14.5, weight: .semibold))
                        .lineLimit(1)
                    Spacer()
                    if !results.isEmpty {
                        Text("\(passed)/\(results.count)")
                            .font(.system(size: 13, weight: .bold, design: .rounded))
                            .foregroundStyle(resultsAreStale ? AppTheme.muted : allPassed ? AppTheme.mint : AppTheme.coral)
                            .accessibilityLabel(resultsAreStale ? "\(passed) of \(results.count) checks passed on earlier code" : "\(passed) of \(results.count) checks passed")
                    }
                    Image(systemName: showTask ? "chevron.up" : "chevron.down")
                        .font(.system(size: 12, weight: .bold)).foregroundStyle(AppTheme.muted)
                }
                .frame(minHeight: 40)
                .contentShape(Rectangle())
            }
            .buttonStyle(.app)
            .accessibilityIdentifier("lesson-task-toggle")
            if showTask {
                Text(MarkdownRenderer.inlineText(lesson.task))
                    .font(.system(size: 14.5))
                    .foregroundStyle(AppTheme.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.bottom, 8)
            }
        }
        .padding(.horizontal, 14)
        .background(AppTheme.rail)
        .overlay(alignment: .bottom) { Rectangle().fill(AppTheme.border).frame(height: 1) }
    }

    // MARK: Actions

    /// Everything you press sits here, at the bottom, beside the code.
    private func actionBar(showsModes: Bool) -> some View {
        HStack(spacing: 10) {
            if showsModes {
                Picker("Mode", selection: $mode.animation(.snappy)) {
                    ForEach(LessonMode.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: mode == .code ? 140 : .infinity)
                .layoutPriority(-1)
                .accessibilityIdentifier("lesson-mode")
            }
            if mode == .code || !showsModes {
                Spacer(minLength: 0)
                if session.isBusy {
                    Button(action: session.stop) {
                        Label("Stop", systemImage: "stop.fill")
                            .font(.system(size: 15, weight: .bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 18)
                            .frame(minHeight: 46)
                            .background(AppTheme.coral, in: Capsule())
                    }
                    .buttonStyle(.app)
                } else {
                    hintButton
                    Button(action: run) {
                        Image(systemName: "play.fill")
                            .font(.system(size: 16, weight: .bold))
                            .foregroundStyle(AppTheme.primary)
                            .frame(width: 46, height: 46)
                            .background(AppTheme.raised, in: Circle())
                    }
                    .buttonStyle(.app)
                    .accessibilityLabel("Run")
                    .accessibilityIdentifier("lesson-run")
                    if isDone, nextLesson != nil || isLastLesson {
                        // Done: checking again stays one tap away, but moving on leads.
                        Button(action: check) {
                            Image(systemName: "checkmark")
                                .font(.system(size: 16, weight: .bold))
                                .foregroundStyle(AppTheme.mint)
                                .frame(width: 46, height: 46)
                                .background(AppTheme.mint.opacity(0.14), in: Circle())
                        }
                        .buttonStyle(.app)
                        .accessibilityLabel(isInterview ? "Test again" : "Check again")
                        .accessibilityIdentifier("lesson-check")
                        advanceButton(compact: true)
                    } else {
                        Button(action: check) {
                            Label(isInterview ? "Test" : "Check", systemImage: "checkmark")
                                .font(.system(size: 16, weight: .bold))
                                .foregroundStyle(AppTheme.onRun)
                                .lineLimit(1)
                                .fixedSize()
                                .padding(.horizontal, 18)
                                .frame(minHeight: 46)
                                .background(AppTheme.run, in: Capsule())
                        }
                        .buttonStyle(.app)
                        .accessibilityIdentifier("lesson-check")
                    }
                }
            } else if isDone, nextLesson != nil || isLastLesson {
                advanceButton(compact: true)
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 10)
        .padding(.bottom, 8)
        .background(AppTheme.panel)
        .overlay(alignment: .top) { Rectangle().fill(AppTheme.border).frame(height: 1) }
    }

    /// Moves on once the lesson is done: the next lesson, or back to the course after the last.
    @ViewBuilder
    private func advanceButton(compact: Bool) -> some View {
        if let next = nextLesson, let onNext {
            Button {
                reportKind = nil
                onNext(next)
            } label: {
                HStack(spacing: 6) {
                    Text(compact ? (isInterview ? "Next task" : "Next lesson") : "Next: \(next.title)").lineLimit(1)
                    Image(systemName: "arrow.right")
                }
                .font(.system(size: 16, weight: .bold))
                .foregroundStyle(AppTheme.onBlue)
                .padding(.horizontal, 18)
                .frame(maxWidth: compact ? nil : .infinity, minHeight: compact ? 46 : 52)
                .background(AppTheme.blue, in: compact ? AnyShape(Capsule()) : AnyShape(RoundedRectangle(cornerRadius: 14, style: .continuous)))
                .fixedSize(horizontal: compact, vertical: false)
            }
            .buttonStyle(.app)
            .accessibilityIdentifier(compact ? "lesson-next-bar" : "lesson-next")
        } else if isLastLesson {
            Button {
                reportKind = nil
                dismiss()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "flag.checkered")
                    Text(compact ? "Finish" : "Course complete · back to the course").lineLimit(1)
                }
                .font(.system(size: 16, weight: .bold))
                .foregroundStyle(AppTheme.onBlue)
                .padding(.horizontal, 18)
                .frame(maxWidth: compact ? nil : .infinity, minHeight: compact ? 46 : 52)
                .background(AppTheme.mint, in: compact ? AnyShape(Capsule()) : AnyShape(RoundedRectangle(cornerRadius: 14, style: .continuous)))
                .fixedSize(horizontal: compact, vertical: false)
            }
            .buttonStyle(.app)
            .accessibilityIdentifier(compact ? "lesson-finish-bar" : "lesson-finish")
        }
    }

    @ViewBuilder
    private var hintButton: some View {
        if hintsShown < lesson.hints.count {
            Button { hintsShown += 1 } label: {
                Image(systemName: "lightbulb")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(AppTheme.amber)
                    .frame(width: 46, height: 46)
                    .background(AppTheme.raised, in: Circle())
            }
            .buttonStyle(.app)
            .accessibilityLabel("Hint \(hintsShown + 1) of \(lesson.hints.count)")
        } else if !showSolution, !lesson.hints.isEmpty {
            Menu {
                Button("Show the solution", systemImage: "eye") { showSolution = true; code = lesson.solution }
            } label: {
                Image(systemName: "lightbulb.fill")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(AppTheme.amber)
                    .frame(width: 46, height: 46)
                    .background(AppTheme.raised, in: Circle())
            }
            .accessibilityLabel("Solution")
        }
    }

    // MARK: Report

    private func reportSheet(kind: ReportKind) -> some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if kind == .check {
                        checkSummary
                    }
                    outputBlock(kind: kind)
                    if let failure { Text(failure).font(.system(size: 13)).foregroundStyle(AppTheme.coralInk) }
                }
                .padding(16)
            }
            .background(AppTheme.background)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                // Pinned, so it is on screen at every sheet height and never under the explanation.
                if kind == .check, allPassed, !session.isBusy, nextLesson != nil || isLastLesson {
                    advanceButton(compact: false)
                        .padding(.horizontal, 16)
                        .padding(.top, 10)
                        .padding(.bottom, 8)
                        .background(AppTheme.panel)
                        .overlay(alignment: .top) { Rectangle().fill(AppTheme.border).frame(height: 1) }
                }
            }
            .navigationTitle(reportTitle(kind: kind))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { reportKind = nil } }
            }
        }
        .accessibilityIdentifier("lesson-report")
    }

    private func reportTitle(kind: ReportKind) -> String {
        if session.isBusy { return kind == .check ? "Checking…" : "Running…" }
        if kind == .run { return "Output" }
        if reportError != nil { return "Could not check" }
        return allPassed ? "All checks passed" : "\(passed) of \(results.count) checks passed"
    }

    @ViewBuilder
    private var checkSummary: some View {
        if resultsAreStale, !session.isBusy {
            StaleResultsNote(checkTitle: checkAgainTitle, onCheck: check)
        }
        if let reportError {
            Text(reportError).font(.system(size: 13.5, design: .monospaced)).foregroundStyle(AppTheme.coralInk)
        }
        if allPassed {
            HStack(spacing: 12) {
                Image(systemName: "checkmark.seal.fill")
                    .font(.system(size: 28, weight: .semibold))
                    .foregroundStyle(AppTheme.mint)
                VStack(alignment: .leading, spacing: 2) {
                    Text(isInterview ? "Task solved" : "Lesson complete").font(.system(size: 18, weight: .bold))
                    Text(nextLesson.map { "Up next: \($0.title)" } ?? (isLastLesson ? "That was the last one in \(course.title)." : "Saved to your progress."))
                        .font(.system(size: 14))
                        .foregroundStyle(AppTheme.secondary)
                        .lineLimit(2)
                }
                Spacer(minLength: 0)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(AppTheme.mint.opacity(0.12), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("lesson-complete")
        }
        VStack(spacing: 0) {
            ForEach(Array(results.enumerated()), id: \.element.id) { index, result in
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: result.ok ? "checkmark.circle.fill" : "xmark.circle.fill")
                        .font(.system(size: 17))
                        .foregroundStyle(result.ok ? AppTheme.mint : AppTheme.coral)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(result.name).font(.system(size: 15, weight: .semibold))
                        if !result.ok, !result.message.isEmpty {
                            Text(result.message)
                                .font(.system(size: 13, design: .monospaced))
                                .foregroundStyle(AppTheme.coralInk)
                                .textSelection(.enabled)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .padding(12)
                if index < results.count - 1 { Divider().padding(.leading, 39) }
            }
        }
        .panelCard()
        .opacity(resultsAreStale ? 0.6 : 1)
        if allPassed {
            VStack(alignment: .leading, spacing: 6) {
                Text("Why this works").font(.system(size: 15, weight: .bold))
                MarkdownBlocks(markdown: lesson.explanation)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(AppTheme.panel, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(AppTheme.border, lineWidth: 1) }
        }
        if !results.isEmpty {
            Button(action: keepAsProject) {
                Text(allPassed ? "Keep as a project" : "Debug in a project")
                    .font(.system(size: 15, weight: .semibold))
                    .frame(maxWidth: .infinity, minHeight: 46)
                    .background(AppTheme.raised, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .buttonStyle(.app)
        }
    }

    @ViewBuilder
    private func outputBlock(kind: ReportKind) -> some View {
        let text = Self.outputText(session.output)
        if !text.isEmpty || kind == .run {
            VStack(alignment: .leading, spacing: 6) {
                Text("OUTPUT").sectionLabel()
                Text(text.isEmpty ? (session.isBusy ? "…" : "Nothing was printed.") : text)
                    .font(.system(size: 13.5, design: .monospaced))
                    .foregroundStyle(text.isEmpty ? AppTheme.muted : AppTheme.primary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
                    .padding(12)
                    .background(AppTheme.panel, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
        }
    }

    private static func outputText(_ chunks: [OutputChunk]) -> String {
        let text = chunks.filter { $0.kind != .system }.map(\.text).joined()
        return text.count > 8_000 ? "…" + String(text.suffix(8_000)) : text
    }

    // MARK: Work

    private func load() {
        library.markOpened(lesson)
        // Code written for an earlier version of the task is moved aside, never checked against this one.
        let opened = drafts.open(lesson)
        code = opened.code ?? lesson.starter
        keptDrafts = drafts.keptDrafts(lesson.id)
        var changedNow = false
        switch opened.migration {
        case .none: break
        case .moved: changedNow = true
        case .failed(let draft): keptDrafts.insert(draft, at: 0); changedNow = true
        }
        // Until the learner starts on the new version. The task card keeps a way to the code after that.
        showsKeptNotice = changedNow || (code == lesson.starter && keptDrafts.contains { $0.revision < lesson.currentRevision })
        session.onCustom = nil
        if isInterview, !isWide { mode = .code }
        #if DEBUG
        // For screenshots: -lessonMode code, -lessonCheck YES.
        if UserDefaults.standard.string(forKey: "lessonMode") == "code" { mode = .code }
        if UserDefaults.standard.bool(forKey: "lessonCheck") {
            Task { try? await Task.sleep(for: .seconds(2)); check() }
        }
        #endif
    }

    private func startLessonSharing() {
        lessonHost.start(lesson: MCPLessonAccess(id: lesson.id, title: lesson.title, context: {
            [
                "course": ["id": course.id, "title": course.title, "prerequisites": course.prerequisites ?? []],
                "lesson": ["id": lesson.id, "title": lesson.title, "task_revision": lesson.currentRevision, "task": lesson.task],
                "concepts": sections.map(\.title), "starter": lesson.starter, "code": code,
                "revision": MCPTools.textRevision(code), "hints_shown": hintsShown,
                "hint_preference": hintsShown == 0 ? "Ask guiding questions" : "Give a hint up to the learner’s current level",
                "last_check": [
                    "revision": checkedCode.map { MCPTools.textRevision($0) } as Any? ?? NSNull(),
                    "error": reportError as Any? ?? NSNull(),
                    "results": results.map { ["name": $0.name, "passed": $0.ok] },
                ],
            ]
        }, edit: { replacement, expected in
            guard MCPTools.textRevision(code) == expected else { throw MCPFailure("The editor changed. Read learn_context again.") }
            guard drafts.save(replacement, for: lesson) else { throw MCPFailure("The lesson draft could not be saved.") }
            code = replacement
            return MCPTools.textRevision(replacement)
        }, check: { expected in
            guard MCPTools.textRevision(code) == expected else { throw MCPFailure("The editor changed. Read learn_context again.") }
            guard !session.isBusy, storeDraft() else { throw MCPFailure("Python is busy or the draft could not be saved.") }
            shareLesson = false
            check()
        }))
    }

    private func saveDraft() { _ = storeDraft() }

    /// False when the code could not be saved, so the draft file does not hold it.
    private func storeDraft() -> Bool {
        return drafts.save(code, for: lesson)
    }

    /// Puts kept code back in the editor. Code of the learner's own there is kept first.
    private func putBack(_ draft: KeptDraft) -> Bool {
        if code != lesson.starter, code != draft.code {
            guard (try? drafts.keep(code, lessonID: lesson.id, revision: lesson.currentRevision)) != nil else { return false }
        }
        code = draft.code
        keptDrafts = drafts.keptDrafts(lesson.id)
        showsKeptNotice = false
        return true
    }

    private func run() {
        guard !session.isBusy else { return }
        bridge.dismissKeyboard()
        guard storeDraft() else {
            results = []
            checkedCode = code
            reportError = "Your code could not be saved, so it was not run."
            reportKind = .check
            return
        }
        let url = CourseLibrary.draftURL(lesson)
        submitScript(url, label: lesson.title)
    }

    /// Runs one of the lesson's own examples, as it is printed in the text.
    private func runExample(_ source: String) {
        let url = CourseLibrary.draftURL(lesson).deletingLastPathComponent().appending(path: "example.py")
        do {
            try source.write(to: url, atomically: true, encoding: .utf8)
        } catch {
            results = []
            checkedCode = nil
            reportError = "The example could not be saved."
            reportKind = .check
            return
        }
        submitScript(url, label: "Example")
    }

    private func submitScript(_ url: URL, label: String) {
        guard !session.isBusy else { return }
        session.onCustom = nil
        session.clearOutput()
        reportKind = .run
        session.submit(
            ["kind": "script", "path": url.path, "root": url.deletingLastPathComponent().path, "cwd": url.deletingLastPathComponent().path],
            label: label
        )
    }

    private func check() {
        guard !session.isBusy else { return }
        let saved = storeDraft(), checked = code
        bridge.dismissKeyboard()
        results = []
        reportError = nil
        checkedCode = nil
        session.clearOutput()
        reportKind = .check
        guard saved else {
            reportError = "Your code could not be saved, so it was not checked."
            checkedCode = checked
            return
        }
        let url = CourseLibrary.draftURL(lesson)
        session.onCustom = { [lesson] kind, data in
            guard kind == "lesson_result", let report = try? JSONDecoder().decode(LessonReport.self, from: data) else { return }
            results = report.results
            reportError = report.error
            checkedCode = checked
            if !report.results.isEmpty, report.results.allSatisfy(\.ok) {
                CourseLibrary.shared.markCompleted(lesson)
            }
        }
        session.submit(
            [
                "kind": "lesson_check",
                "path": url.path,
                "root": url.deletingLastPathComponent().path,
                "cwd": url.deletingLastPathComponent().path,
                "checks": lesson.checks.map { ["name": $0.name, "code": $0.code] },
            ],
            label: lesson.title
        )
    }

    private func keepAsProject() {
        if course.id == "finetuning-projects",
           let offset = course.lessons.firstIndex(where: { $0.id == lesson.id }),
           offset < ProjectTemplate.finetuning.count {
            let selected = ProjectTemplate.finetuning[offset]
            do {
                let project = try ProjectStore.shared.create(name: lesson.id, template: selected)
                let name = selected.id.replacingOccurrences(of: "finetune-", with: "")
                try code.write(to: project.url.appending(path: "finetune_projects/\(name).py"), atomically: true, encoding: .utf8)
                reportKind = nil; onOpenProject(project)
            } catch { failure = error.localizedDescription }
            return
        }
        // The checks run as Check runs them: solution.py once, its output in
        // _stdout, each check in its namespace, by the lesson checker itself.
        guard let checker = LessonExport.bundledChecker else {
            failure = "The lesson checker is missing from the app, so the checks cannot be copied."
            return
        }
        let template = ProjectTemplate(
            id: "lesson",
            title: lesson.title,
            summary: "",
            systemImage: "book",
            files: LessonExport.files(lesson: lesson, code: code, checker: checker)
        )
        do {
            reportKind = nil
            let project = try ProjectStore.shared.create(name: lesson.id, template: template)
            let dependencies = ContentStore.shared.catalog.pack("course-\(course.id)")?.dependencies ?? []
            if !dependencies.isEmpty {
                try JSONEncoder().encode(dependencies).write(to: project.url.appending(path: "pythilo-packages.json"), options: .atomic)
            }
            onOpenProject(project)
        } catch {
            failure = error.localizedDescription
        }
    }
}

extension Notification.Name {
    static let lessonJump = Notification.Name("pythilo.lessonJump")
}

/// Markdown with code blocks in the editor's colours. Examples can run in place.
struct MarkdownBlocks: View {
    let markdown: String
    var onRun: ((String) -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(Array(MarkdownRenderer.blocks(of: markdown).enumerated()), id: \.offset) { _, block in
                switch block {
                case let .code(source):
                    VStack(alignment: .leading, spacing: 0) {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HighlightedCode(source: source)
                                .padding(14)
                        }
                        if let onRun {
                            Button { onRun(source) } label: {
                                Label("Run example", systemImage: "play.fill")
                                    .font(.system(size: 13.5, weight: .semibold))
                                    .foregroundStyle(AppTheme.selectionInk)
                                    .frame(maxWidth: .infinity, minHeight: 40)
                            }
                            .buttonStyle(.app)
                            .background(AppTheme.raised.opacity(0.6))
                        }
                    }
                    .background(AppTheme.panel, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay { RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(AppTheme.border, lineWidth: 1) }
                case .blank:
                    EmptyView()
                case let .heading(_, text):
                    Text(MarkdownRenderer.inlineText(text))
                        .font(.system(size: 17, weight: .bold))
                        .padding(.top, 4)
                case let .bullet(text):
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Circle().fill(AppTheme.blue).frame(width: 6, height: 6).alignmentGuide(.firstTextBaseline) { $0[.bottom] - 1 }
                        Text(MarkdownRenderer.inlineText(text))
                            .font(.system(size: 16))
                            .lineSpacing(3)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                case let .paragraph(text):
                    Text(MarkdownRenderer.inlineText(text))
                        .font(.system(size: 16.5))
                        .lineSpacing(4)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }
}

private struct LearnTransferFile: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }
    let data: Data

    init(data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else { throw LearnTransfer.Invalid.file }
        self.data = data
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: data) }
}

private struct LearnTransferView: View {
    @State private var importing = false
    @State private var exporting = false
    @State private var file: LearnTransferFile?
    @State private var incoming: LearnTransfer?
    @State private var preview = LearnTransfer.Preview()
    @State private var status: String?

    var body: some View {
        Form {
            Section {
                Button("Export progress and drafts", systemImage: "square.and.arrow.up") {
                    do {
                        file = LearnTransferFile(data: try CourseLibrary.shared.exportLearn())
                        exporting = true
                    } catch {
                        status = error.localizedDescription
                    }
                }
                Button("Choose a Pythilo transfer file", systemImage: "square.and.arrow.down") {
                    importing = true
                }
            } footer: {
                Text("Move Learn progress and lesson code between Pythilo and pythilo.com using a JSON file.")
            }
            if let incoming {
                Section {
                    LabeledContent("Pass records to add or update", value: "\(preview.passes)")
                    LabeledContent("Draft copies to keep", value: "\(preview.drafts)")
                    if preview.unavailable > 0 {
                        LabeledContent("Lessons missing from this version", value: "\(preview.unavailable)")
                    }
                    Button("Merge progress and drafts") {
                        do {
                            let merged = try CourseLibrary.shared.mergeLearn(incoming, apply: true)
                            self.incoming = nil
                            status = "Merged \(merged.passes) pass records and \(merged.drafts) draft copies."
                        } catch {
                            status = "Import was interrupted. Choose the same file to finish. \(error.localizedDescription)"
                        }
                    }
                } header: {
                    Text("Preview import")
                } footer: {
                    Text("Open Your earlier code inside a lesson to find imported drafts.")
                }
            }
            if let status { Text(status).accessibilityAddTraits(.updatesFrequently) }
        }
        .navigationTitle("Transfer Learn progress")
        .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { result in
            do {
                let transfer = try LearnTransfer.read(result.get())
                preview = try CourseLibrary.shared.mergeLearn(transfer, apply: false)
                incoming = transfer
                status = nil
            } catch {
                incoming = nil
                status = error.localizedDescription
            }
        }
        .fileExporter(isPresented: $exporting, document: file, contentType: .json, defaultFilename: "pythilo-learn") { result in
            if case let .failure(error) = result { status = error.localizedDescription }
        }
    }
}
