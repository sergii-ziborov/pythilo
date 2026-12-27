import Foundation

extension AutomationExample {
    // Render the shared steps into each main.py so projects stay independent.
    private static let photoInput = #"""
    import sys
    from pathlib import Path
    import dialogs
    import ios_media
    import photos
    import shortcuts

    in_shortcuts = shortcuts.is_running_shortcut()

    def choose_image():
        if not in_shortcuts:
            return photos.pick_image()
        if len(sys.argv) != 2:
            raise ValueError("Pass one image in Input Files and leave Arguments empty.")
        with Path(sys.argv[1]).open("rb") as photo:
            return photo.read(8 * 1024 * 1024 + 1)
    """#

    private static let reviewText = #"""
    def show_result(text, empty_message):
        if in_shortcuts:
            shortcuts.set_output_text(text or empty_message)
        elif text:
            import clipboard
            edited = dialogs.text_dialog("Review text", text)
            if edited:
                if dialogs.alert("Use this text?", "", "Copy", "Share") == 1:
                    clipboard.set(edited)
                else:
                    dialogs.share_text(edited)
        else:
            dialogs.alert("Try another photo", empty_message)
    """#

    private static let saveImage = #"""
    def save_image(data, name, uti):
        if in_shortcuts:
            shortcuts.set_output_data(data, name, uti)
            return
        import tempfile
        import console
        with tempfile.TemporaryDirectory(dir=".") as folder:
            file = Path(folder) / name
            file.write_bytes(data)
            action = dialogs.list_dialog(name, ["Save to Files", "Share"])
            if action == "Save to Files":
                dialogs.export_document(file)
            elif action == "Share":
                console.open_in(file)
    """#

    static let mediaProjects: [AutomationExample] = [
        AutomationExample(
            id: "ios-ocr", title: "Photo to text", icon: "text.viewfinder",
            summary: "Read a receipt, sign or screenshot on this device. Review the recognized words before copying them.",
            steps: [
                "Pick a clear photo of printed text. Check numbers and names for recognition errors.",
                "Create the project and tap Run to edit the text and choose Copy or Share.",
                "In Shortcuts, pass one image in Input Files to Run Pythilo Script. Leave Arguments empty and add Show Result.",
            ],
            source: #"""
            \#(photoInput)

            \#(reviewText)

            try:
                image = choose_image()
                if image is not None:
                    text = ios_media.recognize_text(image)
                    show_result(text, "No text found. Try a sharper photo.")
            except (OSError, ValueError, RuntimeError) as error:
                if in_shortcuts:
                    raise
                dialogs.alert("Photo to text", str(error))
            """#,
            preview: .photo(filename: nil)
        ),
        AutomationExample(
            id: "ios-qr-create", title: "Make a QR code", icon: "qrcode",
            summary: "Turn a link or short message into a scannable PNG. Save or share a copy when you choose.",
            steps: [
                "Enter text or a link, up to 2,000 UTF-8 bytes. Anyone who scans the code can read it.",
                "Create the project and tap Run to save code.png in Files or share it.",
                "In Shortcuts, add Run Pythilo Script for Files, pass text in Arguments and add Save File.",
            ],
            source: #"""
            import sys
            from pathlib import Path
            import dialogs
            import ios_media
            import shortcuts

            in_shortcuts = shortcuts.is_running_shortcut()

            \#(saveImage)

            text = " ".join(sys.argv[1:])
            if not in_shortcuts:
                text = dialogs.text_dialog("Text or link", text or "https://pythilo.com")
            try:
                if text is not None:
                    code = ios_media.make_qr(text)
                    save_image(code, "code.png", "public.png")
            except (OSError, ValueError, RuntimeError) as error:
                if in_shortcuts:
                    raise
                dialogs.alert("Make a QR code", str(error))
            """#,
            preview: .custom(sample: "https://pythilo.com", prompt: "Text or link", filename: "code.png")
        ),
        AutomationExample(
            id: "ios-qr-read", title: "Read QR codes", icon: "qrcode.viewfinder",
            summary: "Find QR codes in a photo or screenshot. Inspect the text without opening any links.",
            steps: [
                "Choose an image showing the whole square, including its white border.",
                "Create the project and tap Run to review, edit or share the decoded text. Check unfamiliar links before using them.",
                "In Shortcuts, pass one image in Input Files to Run Pythilo Script. Leave Arguments empty and add Show Result.",
            ],
            source: #"""
            \#(photoInput)

            \#(reviewText)

            try:
                image = choose_image()
                if image is not None:
                    codes = ios_media.read_qr(image)
                    show_result("\n\n".join(codes), "No readable QR codes found.")
            except (OSError, ValueError, RuntimeError) as error:
                if in_shortcuts:
                    raise
                dialogs.alert("Read QR codes", str(error))
            """#,
            preview: .photo(filename: nil)
        ),
        AutomationExample(
            id: "ios-resize", title: "Resize a photo", icon: "arrow.down.right.and.arrow.up.left",
            summary: "Make a JPEG for sharing with a 1,280-pixel longest edge. Keep the original and leave out location tags.",
            steps: [
                "Choose an image. Create the project and tap Run to save a separate resized.jpg or share it.",
                "Change max_side in main.py to set a different size. Lower quality for a smaller file.",
                "In Shortcuts, pass one image in Input Files to Run Pythilo Script for Files. Leave Arguments empty and add Save File.",
            ],
            source: #"""
            \#(photoInput)

            \#(saveImage)

            try:
                image = choose_image()
                if image is not None:
                    jpeg = ios_media.resize(image, max_side=1280, quality=0.8)
                    if not in_shortcuts:
                        print(f"{len(image):,} bytes → {len(jpeg):,} bytes")
                    save_image(jpeg, "resized.jpg", "public.jpeg")
            except (OSError, ValueError, RuntimeError) as error:
                if in_shortcuts:
                    raise
                dialogs.alert("Resize a photo", str(error))
            """#,
            preview: .photo(filename: "resized.jpg")
        )
    ]
}
