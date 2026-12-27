import Foundation

/// Built-in examples have no download IDs. The preview, editor and README all
/// use the same source and steps, even when opened from different tabs.
struct AutomationExample: Identifiable, Hashable, Sendable {
    enum Preview: Hashable, Sendable {
        case custom(sample: String, prompt: String, filename: String?)
        case photo(filename: String?)

        var sample: String {
            if case let .custom(sample, _, _) = self { return sample }
            return ""
        }

        var filename: String? {
            switch self {
            case .custom(_, _, let name), .photo(let name): name
            }
        }

        var usesPhoto: Bool {
            if case .photo = self { return true }
            return false
        }
    }

    let id: String
    let title: String
    let icon: String
    let summary: String
    let steps: [String]
    let source: String
    var preview: Preview? = nil

    var template: ProjectTemplate {
        let guide = steps.enumerated().map { "\($0.offset + 1). \($0.element)" }.joined(separator: "\n")
        return ProjectTemplate(
            id: id, title: id == "automation" ? "iOS automation" : title,
            summary: summary, systemImage: icon,
            files: ["main.py": source + "\n", ".gitignore": ProjectTemplate.ignore,
                    "README.md": "# \(title)\n\n\(summary)\n\n\(guide)\n"]
        )
    }

    static let cleanText = AutomationExample(
        id: "automation", title: "Clean text", icon: "text.alignleft",
        summary: "Remove extra spaces and line breaks. In Pythilo, choose whether to copy or share the result.",
        steps: [
            "Create the project and tap Run to try the text dialog. You can also copy a run link from iOS automation in the project menu.",
            "In Apple Shortcuts, add Run Pythilo Script. Choose the project and main.py, then set Arguments to Shortcut Input.",
            "Add Show Result to display the cleaned text. Enable Show in Share Sheet in the shortcut’s details to accept text from other apps.",
        ],
        source: """
        import sys
        import shortcuts
        import dialogs

        # In Shortcuts, Arguments arrive in sys.argv.
        text = " ".join(sys.argv[1:])
        if not text and not shortcuts.is_running_shortcut():
            text = dialogs.text_dialog("Text to clean", "Hello    from   Pythilo")

        if text:
            cleaned = " ".join(text.split())
            print(cleaned)
            if not shortcuts.is_running_shortcut():
                action = dialogs.alert("Clean text", cleaned, "Copy", "Share")
                if action == 1:
                    import clipboard
                    clipboard.set(cleaned)
                else:
                    dialogs.share_text(cleaned)
        """, preview: .custom(sample: "Hello    from   Pythilo", prompt: "Shortcut input", filename: nil)
    )

    static let checklist = AutomationExample(
        id: "ios-checklist", title: "Make a checklist", icon: "checklist",
        summary: "Turn a comma-separated list into a Markdown file that you can save in Files.",
        steps: [
            "Create the project and tap Run to enter a list and choose where to export it.",
            "In Shortcuts, add Run Pythilo Script for Files. Choose this project and main.py, then pass your list in Arguments.",
            "Add Save File to choose where the shortcut puts checklist.md.",
        ],
        source: #"""
        import sys
        import tempfile
        from pathlib import Path
        import dialogs
        import shortcuts

        text = ", ".join(sys.argv[1:])
        if not shortcuts.is_running_shortcut():
            text = dialogs.input_alert("Items", "Separate items with commas.", text or "Apples, Rice, Tea")
        rows = [f"- [ ] {item.strip()}" for item in text.split(",") if item.strip()]
        if rows:
            data = ("\n".join(rows) + "\n").encode()
            if shortcuts.is_running_shortcut():
                shortcuts.set_output_data(data, "checklist.md")
            else:
                with tempfile.TemporaryDirectory(dir=".") as folder:
                    path = Path(folder) / "checklist.md"
                    path.write_bytes(data)
                    if dialogs.export_document(path):
                        print("Saved checklist.md")
        """#, preview: .custom(sample: "Apples, Rice, Tea", prompt: "Items separated by commas", filename: "checklist.md")
    )

    static let share = AutomationExample(
        id: "ios-choices", title: "Share a list", icon: "square.and.arrow.up",
        summary: "Select items in a native dialog and share only the ones you chose.",
        steps: [
            "Create the project, then tap Run in Pythilo. Select a few items and confirm.",
            "Choose a destination in the share sheet or cancel to keep the list to yourself.",
            "Edit the items in main.py to make your own packing list.",
        ],
        source: #"""
        import dialogs

        items = ["Water", "Keys", "Charger", "Notebook"]
        chosen = dialogs.list_dialog("Pack for the day", items, multiple=True)
        if chosen:
            text = "\n".join(f"• {item}" for item in chosen)
            print(text)
            dialogs.share_text(text)
        """#
    )

    static let speech = AutomationExample(
        id: "ios-speech", title: "Read aloud", icon: "speaker.wave.2",
        summary: "Type a short note and hear it in the device’s default voice.",
        steps: [
            "Create the project and tap Run. Edit the message, then tap Speak to start the voice.",
            "Tap Stop to interrupt. Change rate in main.py to compare a slower or faster voice.",
        ],
        source: """
        import time
        import dialogs
        import speech

        note = dialogs.input_alert("Read aloud", "What should I say?", "Ready for the day!", "Speak")
        if note.strip():
            speech.say(note, rate=0.5)
            while speech.is_speaking():
                time.sleep(0.1)
        """
    )

    static let photo = AutomationExample(
        id: "ios-photo", title: "Inspect a photo", icon: "photo",
        summary: "Check the dimensions, format and size of a photo. Only the image you select is read.",
        steps: [
            "Create the project and tap Run. Pick a photo, or cancel to return without sharing one.",
            "In Shortcuts, add Select Photos, then Run Pythilo Script. Choose this project and pass the photo as Input Files.",
            "Add Show Result to see the dimensions and file details.",
        ],
        source: #"""
        import sys
        from pathlib import Path
        import dialogs
        import ios_media
        import photos
        import shortcuts

        def details(data):
            info = ios_media.image_info(data)
            return (f"{info['width']} × {info['height']} pixels\n"
                    f"{info['type']} · {info['bytes']:,} bytes")

        if shortcuts.is_running_shortcut():
            if len(sys.argv) != 2:
                raise ValueError("Pass one photo as Input Files.")
            shortcuts.set_output_text(details(Path(sys.argv[1]).read_bytes()))
        else:
            image = photos.pick_asset()
            if image is not None:
                data = image.get_image_data()
                try:
                    report = details(data.getvalue())
                except (RuntimeError, ValueError):
                    # Original file details are still useful for a large photo or GIF.
                    report = f"{data.uti} · {data.getbuffer().nbytes:,} bytes"
                dialogs.alert("Photo details", report)
        """#, preview: .photo(filename: nil)
    )

    static let timer = AutomationExample(
        id: "ios-break", title: "Break timer", icon: "bell",
        summary: "Schedule a local notification and reopen your script by tapping it.",
        steps: [
            "Create the project, tap Run and choose a delay. iOS may ask you to allow notifications.",
            "Tap the notification to open main.py. Run again to replace the timer or cancel it.",
        ],
        source: """
        import dialogs
        import notification
        import shortcuts

        delays = {"In 1 minute": 60, "In 5 minutes": 300}
        choice = dialogs.list_dialog("Break timer", [*delays, "Cancel timer"])
        if choice == "Cancel timer":
            notification.cancel("break")
            print("Timer cancelled")
        elif choice:
            notification.schedule(
                "Time to take a break!", delay=delays[choice],
                action_url=shortcuts.pythilo_url(action="open"),
                identifier="break",
            )
            print("Break scheduled", choice.lower())
        """
    )
}
