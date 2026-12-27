import AVFoundation
import ImageIO
import QuickLook
import UIKit
import UniformTypeIdentifiers

/// Called on the main actor only after the bridge has authorized a local script.
@MainActor
enum ScriptInteractions {
    private static var synthesizer: AVSpeechSynthesizer?
    private static var presenting = false

    static func stopSpeaking() {
        synthesizer?.stopSpeaking(at: .immediate)
    }

    static func handle(_ op: String, _ arguments: [String: Any]) async throws -> Any {
        try Task.checkCancellation()
        switch op {
        case "clipboard.get":
            return UIPasteboard.general.string ?? ""
        case "clipboard.set":
            guard let text = arguments["text"] as? String else { throw ScriptBridgeError("Expected clipboard text.") }
            UIPasteboard.general.string = text
        case "clipboard.get_image":
            guard let index = arguments["index"] as? Int, index >= 0 else { throw ScriptBridgeError("Invalid image index.") }
            let board = UIPasteboard.general
            let types = [UTType.png, .jpeg, .heic, .heif].map(\.identifier)
            guard let indices = board.itemSet(withPasteboardTypes: types), index < indices.count else { return NSNull() }
            let item = IndexSet(integer: indices[indices.index(indices.startIndex, offsetBy: index)])
            for type in types {
                if let data = board.data(forPasteboardType: type, inItemSet: item)?.first {
                    try ScriptImage.validate(data)
                    return data.base64EncodedString()
                }
            }
        case "clipboard.set_image":
            guard let encoded = arguments["data"] as? String, let format = arguments["format"] as? String,
                  ["png", "jpeg"].contains(format), let quality = arguments["quality"] as? Double,
                  (0...1).contains(quality) else { throw ScriptBridgeError("Invalid image options.") }
            let data = try await Task.detached(priority: .userInitiated) {
                try ScriptImage.convert(encoded, format: format, quality: quality)
            }.value
            try Task.checkCancellation()
            UIPasteboard.general.setData(data, forPasteboardType: (format == "png" ? UTType.png : .jpeg).identifier)
        case "speech.languages":
            return Set(AVSpeechSynthesisVoice.speechVoices().map(\.language)).sorted()
        case "speech.is_speaking": return synthesizer?.isSpeaking ?? false
        case "speech.stop": stopSpeaking()
        case "speech.say":
            guard let text = arguments["text"] as? String, let rate = arguments["rate"] as? Double,
                  (0...1).contains(rate) else { throw ScriptBridgeError("Expected text and a rate from 0 to 1.") }
            let utterance = AVSpeechUtterance(string: text)
            if let language = arguments["language"] as? String, !language.isEmpty {
                guard let voice = AVSpeechSynthesisVoice(language: language) else {
                    throw ScriptBridgeError("This voice is unavailable. See speech.get_synthesis_languages().")
                }
                utterance.voice = voice
            }
            utterance.rate = AVSpeechUtteranceMinimumSpeechRate
                + Float(rate) * (AVSpeechUtteranceMaximumSpeechRate - AVSpeechUtteranceMinimumSpeechRate)
            if synthesizer == nil { synthesizer = AVSpeechSynthesizer() }
            synthesizer?.speak(utterance)
        case "console.background": return UIApplication.shared.applicationState == .background
        case "console.clear":
            let session = RunSession.shared
            if session.activeChannel == .output { session.clearOutput() }
            else if let tab = session.terminalSink as? TerminalTab { tab.clear() }
            else { session.clearTerminal() }
        default:
            guard !presenting else { throw ScriptBridgeError("Another script dialog is already open.") }
            presenting = true
            defer { presenting = false }
            return try await ScriptDialog().show(op, arguments)
        }
        return NSNull()
    }
}

/// Limit both the encoded payload and the pixel count before decoding images.
enum ScriptImage {
    static func validate(_ data: Data) throws {
        guard data.count <= 8 * 1024 * 1024, let source = CGImageSourceCreateWithData(data as CFData, nil),
              let name = CGImageSourceGetType(source) as String?, let type = UTType(name),
              [UTType.png, .jpeg, .heic, .heif].contains(type), CGImageSourceGetCount(source) == 1,
              let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = info[kCGImagePropertyPixelWidth] as? Int, let height = info[kCGImagePropertyPixelHeight] as? Int,
              (1...16_384).contains(width), (1...16_384).contains(height), width <= 25_000_000 / height else {
            throw ScriptBridgeError("Use a PNG, JPEG or HEIC photo up to 8 MiB and 25 megapixels.")
        }
    }

    static func decode(_ encoded: String) throws -> UIImage {
        guard let data = Data(base64Encoded: encoded) else { throw ScriptBridgeError("Invalid image data.") }
        try validate(data)
        guard let image = UIImage(data: data) else { throw ScriptBridgeError("Could not read this image.") }
        return image
    }

    static func convert(_ encoded: String, format: String, quality: Double) throws -> Data {
        let image = try decode(encoded)
        let rendered = format == "png" ? image.pngData() : image.jpegData(compressionQuality: quality)
        guard let rendered, rendered.count <= 8 * 1024 * 1024 else {
            throw ScriptBridgeError("The converted image must fit in 8 MiB. Try JPEG or a smaller image.")
        }
        return rendered
    }
}

/// UIKit delegates are weak. The suspended call owns the dialog until the first
/// result, swipe dismissal or Stop, whichever comes first.
@MainActor
private final class ScriptDialog: NSObject, UIAdaptivePresentationControllerDelegate,
                                  UIDocumentPickerDelegate, QLPreviewControllerDataSource, QLPreviewControllerDelegate {
    private var controller: UIViewController?
    private var continuation: CheckedContinuation<Void, Never>?
    private var dismissalCheck: Task<Void, Never>?
    private var value: Any = NSNull()
    private var files: [URL] = []
    private var exporting = false

    func show(_ op: String, _ arguments: [String: Any]) async throws -> Any {
        let presenter = try await ScriptBridge.pickerPresenter()

        if op == "console.hud" {
            return try await showHUD(on: presenter, arguments)
        }
        let dialog = try makeController(op, arguments)
        controller = dialog
        if let popover = dialog.popoverPresentationController {
            popover.sourceView = presenter.view
            popover.sourceRect = CGRect(x: presenter.view.bounds.midX, y: presenter.view.bounds.midY, width: 1, height: 1)
            popover.permittedArrowDirections = []
        }
        try Task.checkCancellation()
        await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                self.continuation = continuation
                presenter.present(dialog, animated: true) { [weak self] in
                    // UIKit may ignore dismiss() while animating in. Retry a
                    // cancellation that arrived before presentation completed.
                    if self?.continuation == nil, !dialog.isBeingDismissed {
                        dialog.dismiss(animated: false)
                    }
                }
                // Never replace a system controller's presentation delegate.
                // UIKit owns it and some controllers assert on replacement.
                if let navigation = dialog as? UINavigationController,
                   navigation.viewControllers.first is ScriptInputController {
                    dialog.presentationController?.delegate = self
                } else if dialog is UIDocumentPickerViewController || dialog is QLPreviewController {
                    // A sheet swipe can dismiss a picker without its Cancel callback.
                    dismissalCheck = Task { @MainActor [weak self, weak dialog] in
                        while !Task.isCancelled {
                            do { try await Task.sleep(for: .milliseconds(500)) } catch { return }
                            guard dialog?.presentingViewController != nil else { self?.finish(); return }
                        }
                    }
                }
                if dialog.presentingViewController == nil { finish() }
            }
        } onCancel: {
            Task { @MainActor in self.finish(dismiss: true) }
        }
        try Task.checkCancellation()
        return value
    }

    // System controllers dismiss themselves. Only the custom sheet and Stop
    // initiate a dismissal here, so a UIKit action never dismisses twice.
    private func finish(_ result: Any = NSNull(), dismiss: Bool = false) {
        guard let continuation else { return }
        self.continuation = nil
        dismissalCheck?.cancel()
        dismissalCheck = nil
        value = result
        if dismiss, let controller, controller.presentingViewController != nil,
           !controller.isBeingPresented, !controller.isBeingDismissed {
            controller.dismiss(animated: false)
        }
        continuation.resume()
    }

    func presentationControllerDidDismiss(_ presentationController: UIPresentationController) { finish() }
    func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) { finish() }
    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        guard let url = urls.first else { finish(); return }
        if exporting { finish(true) } else { finish(url.path) }
    }

    func numberOfPreviewItems(in controller: QLPreviewController) -> Int { files.count }
    func previewController(_ controller: QLPreviewController, previewItemAt index: Int) -> any QLPreviewItem {
        files[index] as NSURL
    }
    nonisolated func previewControllerDidDismiss(_ controller: QLPreviewController) {
        Task { @MainActor in self.finish() }
    }

    private func makeController(_ op: String, _ args: [String: Any]) throws -> UIViewController {
        let title = args["title"] as? String ?? ""
        switch op {
        case "console.alert":
            let message = args["message"] as? String ?? ""
            let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
            guard let buttons = args["buttons"] as? [String], (1...3).contains(buttons.count),
                  buttons.allSatisfy({ !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }),
                  let fields = args["fields"] as? [[String: Any]], fields.count <= 2 else {
                throw ScriptBridgeError("Invalid alert buttons or fields.")
            }
            if !fields.isEmpty {
                alert.message = ["Input goes to the running Python script.", message].filter { !$0.isEmpty }.joined(separator: "\n\n")
            }
            for field in fields {
                alert.addTextField { input in
                    input.isSecureTextEntry = field["secure"] as? Bool == true
                    input.autocorrectionType = .no
                    input.autocapitalizationType = .none
                    input.placeholder = field["placeholder"] as? String
                    input.text = field["value"] as? String
                }
            }
            for (index, button) in buttons.enumerated() {
                alert.addAction(UIAlertAction(title: button, style: .default) { [weak self, weak alert] _ in
                    if let fields = alert?.textFields, !fields.isEmpty { self?.finish(fields.map { $0.text ?? "" }) }
                    else { self?.finish(index + 1) }
                })
            }
            if args["hideCancel"] as? Bool != true {
                alert.addAction(UIAlertAction(title: "Cancel", style: .cancel) { [weak self] _ in self?.finish() })
            }
            return alert
        case "dialogs.pick":
            guard let types = args["types"] as? [String], !types.isEmpty else {
                throw ScriptBridgeError("Pass one or more file type identifiers.")
            }
            let allowed = try types.map { name in
                guard let type = UTType(name), type.conforms(to: .data) else {
                    throw ScriptBridgeError("Unknown file type \(name).")
                }
                return type
            }
            let picker = UIDocumentPickerViewController(forOpeningContentTypes: allowed, asCopy: true)
            picker.delegate = self
            return picker
        case "dialogs.export":
            let picker = UIDocumentPickerViewController(forExporting: [try projectFile(args["path"], args)], asCopy: true)
            exporting = true
            picker.delegate = self
            return picker
        case "console.quicklook":
            guard let paths = args["paths"] as? [String], !paths.isEmpty else {
                throw ScriptBridgeError("Provide at least one file to preview.")
            }
            files = try paths.map { try projectFile($0, args) }
            let preview = QLPreviewController()
            preview.dataSource = self
            preview.delegate = self
            return preview
        case "console.open_in": return share(try projectFile(args["path"], args))
        case "dialogs.share_url":
            guard let link = args["url"] as? String, let url = URL(string: link), url.scheme != nil, !url.isFileURL else {
                throw ScriptBridgeError("Share an absolute URL. Use console.open_in for a project file.")
            }
            return share(url)
        case "dialogs.share_text": return share(args["text"] as? String ?? "")
        case "dialogs.share_image": return share(try ScriptImage.decode(args["data"] as? String ?? ""))
        case "dialogs.list", "dialogs.text", "dialogs.date":
            let sheet = ScriptInputController()
            sheet.title = title
            sheet.configure(op, args) { [weak self] in self?.finish($0, dismiss: true) }
            return UINavigationController(rootViewController: sheet)
        default: throw ScriptBridgeError("Unknown dialog or device operation.")
        }
    }

    private func projectFile(_ path: Any?, _ args: [String: Any]) throws -> URL {
        guard let root = args["_projectRoot"] as? String, root.hasPrefix("/"),
              let path = path as? String, path.hasPrefix("/"), !path.contains("\0") else {
            throw ScriptBridgeError("Choose a file from the current project.")
        }
        let folder = URL(filePath: root).resolvingSymlinksInPath()
        let file = URL(filePath: path).resolvingSymlinksInPath()
        guard file.path.hasPrefix(folder.path + "/"), try file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
            throw ScriptBridgeError("Choose a regular file from the current project.")
        }
        return file
    }

    private func share(_ item: Any) -> UIViewController {
        let sheet = UIActivityViewController(activityItems: [item], applicationActivities: nil)
        sheet.completionWithItemsHandler = { [weak self] activity, completed, _, _ in
            if completed, let activity { self?.finish(activity.rawValue) } else { self?.finish() }
        }
        return sheet
    }

    private func showHUD(on presenter: UIViewController, _ args: [String: Any]) async throws -> Any {
        guard let duration = args["duration"] as? Double, (0.25...5).contains(duration) else {
            throw ScriptBridgeError("HUD duration must be between 0.25 and 5 seconds.")
        }
        let label = UILabel()
        label.text = (args["icon"] as? String == "error" ? "✕  " : "✓  ") + (args["message"] as? String ?? "")
        label.numberOfLines = 4
        label.textAlignment = .center
        label.textColor = .white
        label.font = .preferredFont(forTextStyle: .headline)
        let background = UIView()
        background.backgroundColor = .black.withAlphaComponent(0.84)
        background.layer.cornerRadius = 16
        background.translatesAutoresizingMaskIntoConstraints = false
        label.translatesAutoresizingMaskIntoConstraints = false
        background.isUserInteractionEnabled = false
        background.addSubview(label)
        presenter.view.addSubview(background)
        defer { background.removeFromSuperview() }
        NSLayoutConstraint.activate([
            background.centerXAnchor.constraint(equalTo: presenter.view.centerXAnchor),
            background.centerYAnchor.constraint(equalTo: presenter.view.centerYAnchor),
            background.widthAnchor.constraint(lessThanOrEqualTo: presenter.view.safeAreaLayoutGuide.widthAnchor, constant: -32),
            label.leadingAnchor.constraint(equalTo: background.leadingAnchor, constant: 20),
            label.trailingAnchor.constraint(equalTo: background.trailingAnchor, constant: -20),
            label.topAnchor.constraint(equalTo: background.topAnchor, constant: 16),
            label.bottomAnchor.constraint(equalTo: background.bottomAnchor, constant: -16),
        ])
        UIAccessibility.post(notification: .announcement, argument: label.text)
        try await Task.sleep(for: .seconds(duration))
        return NSNull()
    }
}

@MainActor
private final class ScriptInputController: UIViewController, UITableViewDataSource, UITableViewDelegate {
    private var items: [String] = []
    private var complete: ((Any) -> Void)?
    private var selection: (() -> Any)?

    func configure(_ op: String, _ args: [String: Any], complete: @escaping (Any) -> Void) {
        self.complete = complete
        navigationItem.leftBarButtonItem = UIBarButtonItem(systemItem: .cancel, primaryAction: UIAction { _ in complete(NSNull()) })
        navigationItem.rightBarButtonItem = UIBarButtonItem(systemItem: .done, primaryAction: UIAction { [weak self] _ in
            if let value = self?.selection?() { complete(value) }
        })
        view.backgroundColor = .systemBackground
        let control: UIView
        switch op {
        case "dialogs.list":
            let table = UITableView(frame: .zero, style: .insetGrouped)
            items = args["items"] as? [String] ?? []
            table.allowsMultipleSelection = args["multiple"] as? Bool == true
            table.dataSource = self
            table.delegate = self
            table.register(UITableViewCell.self, forCellReuseIdentifier: "choice")
            if !table.allowsMultipleSelection { navigationItem.rightBarButtonItem = nil }
            selection = { (table.indexPathsForSelectedRows ?? []).map(\.row).sorted() }
            control = table
        case "dialogs.text":
            let editor = UITextView()
            let name = args["font"] as? String ?? "<system>"
            let size = min(max(args["size"] as? Double ?? 16, 1), 256)
            editor.font = UIFont(name: name, size: size) ?? .systemFont(ofSize: size)
            editor.text = args["text"] as? String
            if let enabled = args["autocorrection"] as? Bool {
                editor.autocorrectionType = enabled ? .yes : .no
                if !enabled {
                    editor.smartQuotesType = .no
                    editor.smartDashesType = .no
                }
            }
            if let enabled = args["spelling"] as? Bool { editor.spellCheckingType = enabled ? .yes : .no }
            editor.autocapitalizationType = UITextAutocapitalizationType(rawValue: args["capitalization"] as? Int ?? 2) ?? .sentences
            selection = { editor.text ?? "" }
            control = editor
        default:
            let picker = UIDatePicker()
            picker.preferredDatePickerStyle = .wheels
            switch args["mode"] as? String {
            case "date": picker.datePickerMode = .date
            case "time": picker.datePickerMode = .time
            case "duration": picker.datePickerMode = .countDownTimer
            default: picker.datePickerMode = .dateAndTime
            }
            selection = { picker.datePickerMode == .countDownTimer ? picker.countDownDuration : picker.date.timeIntervalSince1970 }
            control = picker
        }
        view.addSubview(control)
        control.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            control.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor),
            control.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor),
            control.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            control.bottomAnchor.constraint(equalTo: view.keyboardLayoutGuide.topAnchor),
        ])
    }

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int { items.count }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "choice", for: indexPath)
        var content = cell.defaultContentConfiguration()
        content.text = items[indexPath.row]
        cell.contentConfiguration = content
        cell.accessoryType = tableView.indexPathsForSelectedRows?.contains(indexPath) == true ? .checkmark : .none
        return cell
    }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        if tableView.allowsMultipleSelection { tableView.cellForRow(at: indexPath)?.accessoryType = .checkmark }
        else { complete?([indexPath.row]) }
    }

    func tableView(_ tableView: UITableView, didDeselectRowAt indexPath: IndexPath) {
        tableView.cellForRow(at: indexPath)?.accessoryType = .none
    }
}
