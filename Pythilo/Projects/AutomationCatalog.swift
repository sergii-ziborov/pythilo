import Foundation

enum AutomationCategory: String, CaseIterable, Identifiable {
    case picks = "Quick picks"
    case photos = "Photos & QR"
    case daily = "Daily tools"
    case files = "Files & data"
    case device = "Device"
    case text = "Text & links"

    var id: String { rawValue }

    var projects: [AutomationExample] {
        switch self {
        case .picks:
            // Shortcuts and interactive examples on the first screen.
            [.cleanText, .checklist] + AutomationExample.mediaProjects.filter {
                ["ios-qr-create", "ios-ocr"].contains($0.id)
            } + [.speech] + AutomationExample.dataProjects.filter { $0.id == "ios-split-bill" }
        case .photos: AutomationExample.mediaProjects + [.photo]
        case .daily: AutomationExample.dailyProjects + [.timer]
        case .files: [.checklist] + AutomationExample.dataProjects
        case .device: AutomationExample.deviceProjects + [.speech]
        case .text: [.cleanText] + AutomationExample.textProjects + [.share]
        }
    }

    static let sections = allCases.filter { $0 != .picks }

    static func category(for example: AutomationExample) -> Self {
        sections.first { $0.projects.contains(example) } ?? .picks
    }
}

extension AutomationExample {
    static let all = AutomationCategory.sections.flatMap(\.projects)

    private var searchTerms: [String] {
        let aliases: [String: String] = [
            "ios-ocr": "OCR scan screenshot recognize extract text",
            "ios-qr-create": "QR generate barcode PNG",
            "ios-qr-read": "QR scanner decode barcode",
            "ios-resize": "shrink compress scale JPEG JPG",
            "ios-photo": "size dimensions format image",
            "ios-calendar": "ics iCalendar",
            "ios-level": "motion tilt angle sensor",
            "ios-pin": "GPS location maps",
            "ios-speech": "voice speech speak TTS",
            "ios-planner": "HTML schedule time blocks",
            "ios-split-bill": "expenses divide total money"
        ]
        let modules = source.split(separator: "\n")
            .filter { $0.trimmingCharacters(in: .whitespaces).hasPrefix("import ") }
            .map { $0.split(separator: " ").last.map(String.init) ?? "" }
        return [title, summary, aliases[id] ?? "", AutomationCategory.category(for: self).rawValue,
                preview == nil ? "interactive" : "Apple Shortcuts preview", preview?.filename ?? ""] + modules
    }

    func matches(_ query: String) -> Bool {
        let words = query.split(whereSeparator: \.isWhitespace)
        guard !words.isEmpty else { return true }
        let terms = searchTerms.joined(separator: " ")
        return words.allSatisfy { terms.localizedCaseInsensitiveContains(String($0)) }
    }

    static func matching(_ query: String) -> AutomationExample? {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if term.isEmpty || "iOS automation Apple Shortcuts".localizedCaseInsensitiveContains(term) { return cleanText }
        return all.first { $0.title.localizedCaseInsensitiveContains(term) } ?? all.first { $0.matches(term) }
    }
}
