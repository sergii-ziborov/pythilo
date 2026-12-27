extension AutomationExample {
    static let dailyProjects: [AutomationExample] = [
        AutomationExample(
            id: "ios-reminder", title: "Add a reminder", icon: "checklist.checked",
            summary: "Choose a task and a due time. Add it to your default Reminders list with an alert.",
            steps: [
                "Run the project, type a task and pick a future date and time.",
                "Review the task before tapping Add. Allow Reminders access to save it, or cancel to leave your lists untouched.",
            ],
            source: #"""
            from datetime import datetime
            import dialogs
            import reminders

            def main():
                title = dialogs.input_alert("New reminder", "What do you want to remember?").strip()
                if not title:
                    return
                due = dialogs.datetime_dialog("Remind me at")
                if due is None:
                    return
                due = due.replace(second=0, microsecond=0)
                if due <= datetime.now():
                    dialogs.alert("Pick a future time", "Run again to choose a later time.")
                    return

                # A due date alone won't trigger an alert.
                dialogs.alert("Add to Reminders?", f"{title}\n{due:%a, %d %b %Y at %H:%M}", "Add")
                item = reminders.Reminder(title=title, due_date=due, alarms=[reminders.Alarm(due)])
                item.save()
                dialogs.hud_alert("Reminder saved")

            try:
                main()
            except RuntimeError as error:
                print("Reminders:", error)
            """#
        ),
        AutomationExample(
            id: "ios-agenda", title: "Today’s agenda", icon: "calendar",
            summary: "Review tasks due today or overdue. Pick the ones you want to hear or copy.",
            steps: [
                "Run and allow access to Reminders. The script reads unfinished tasks without changing them.",
                "Select tasks and tap Done. Choose Read aloud or Copy. Cancel to keep them on this screen.",
            ],
            source: #"""
            from datetime import date
            import time
            import clipboard
            import dialogs
            import reminders
            import speech

            def main():
                today = date.today()
                tasks = reminders.get_reminders(completed=False)
                due = [task for task in tasks if task.due_date and task.due_date.date() <= today]
                if not due:
                    dialogs.alert("All clear", "No open reminders due today or overdue.")
                    return

                rows = []
                for task in sorted(due, key=lambda item: item.due_date):
                    day = task.due_date.date()
                    label = "Today" if day == today else f"Overdue · {day:%d %b}"
                    rows.append(f"{label} — {task.title}")
                selected = dialogs.list_dialog("Choose tasks", rows, multiple=True)
                if not selected:
                    return
                text = "\n".join(selected)
                action = dialogs.alert("Selected tasks", text, "Read aloud", "Copy")
                if action == 1:
                    speech.say(text)
                    while speech.is_speaking():
                        time.sleep(0.1)
                else:
                    clipboard.set(text)
                    dialogs.hud_alert("Copied")

            try:
                main()
            except RuntimeError as error:
                print("Agenda:", error)
            """#
        ),
        AutomationExample(
            id: "ios-journal", title: "Journal entry", icon: "book.closed",
            summary: "Turn a dated note and a mood into a Markdown entry you can save in Files.",
            steps: [
                "Pick a date and a mood, then write about your day. Edit the mood list in main.py to personalize it.",
                "Choose a folder in Files. The temporary draft is removed from the project even if you cancel.",
            ],
            source: #"""
            from pathlib import Path
            from tempfile import TemporaryDirectory
            import dialogs

            def main():
                day = dialogs.date_dialog("Entry date")
                if day is None:
                    return
                moods = ["Happy", "Calm", "Excited", "Tired", "Frustrated", "Mixed"]
                mood = dialogs.list_dialog("How did you feel?", moods)
                if not mood:
                    return
                note = dialogs.text_dialog("What stood out?")
                if not note or not note.strip():
                    return

                # Files gets a copy only after you choose a destination.
                with TemporaryDirectory(dir=".") as folder:
                    page = Path(folder) / f"journal-{day:%Y-%m-%d}.md"
                    page.write_text(f"# {day:%d %B %Y} · {mood}\n\n{note.strip()}\n", encoding="utf-8")
                    if dialogs.export_document(page):
                        dialogs.hud_alert("Entry saved")

            try:
                main()
            except (OSError, RuntimeError) as error:
                print("Journal:", error)
            """#
        ),
        AutomationExample(
            id: "ios-planner", title: "Time blocks", icon: "clock",
            summary: "Turn a task list into a timed schedule. Preview the HTML page and export it to Files.",
            steps: [
                "List one task per line. Pick the start of your day and the length of each block.",
                "Review the schedule in Quick Look. Close the preview and choose Save to Files to keep a copy.",
            ],
            source: #"""
            from datetime import timedelta
            from html import escape
            from pathlib import Path
            from tempfile import TemporaryDirectory
            import console
            import dialogs

            def main():
                text = dialogs.text_dialog("One task per line", "Sketch ideas\nWrite draft\nReview")
                tasks = [line.strip() for line in (text or "").splitlines() if line.strip()]
                if not tasks:
                    return
                start = dialogs.datetime_dialog("First block")
                if start is None:
                    return
                seconds = dialogs.duration_dialog("Time per task")
                if not seconds:
                    return

                page = [
                    '<meta charset="utf-8"><meta name="viewport" content="width=device-width">',
                    '<style>body{font:18px -apple-system;padding:18px} b{color:#1861ae}</style>',
                    '<h1>Time blocks</h1>',
                ]
                for index, task in enumerate(tasks):
                    slot = start + timedelta(seconds=index * seconds)
                    page.append(f"<p><b>{slot:%a %d %b · %H:%M}</b><br>{escape(task)}</p>")

                with TemporaryDirectory(dir=".") as folder:
                    path = Path(folder) / "schedule.html"
                    path.write_text("\n".join(page), encoding="utf-8")
                    console.quicklook(path)
                    dialogs.alert("Keep this schedule?", "", "Save to Files")
                    if dialogs.export_document(path):
                        dialogs.hud_alert("Schedule saved")

            try:
                main()
            except (OSError, RuntimeError, OverflowError) as error:
                print("Schedule:", error)
            """#
        ),
    ]

    static let deviceProjects: [AutomationExample] = [
        AutomationExample(
            id: "ios-contact", title: "Contact snippet", icon: "person.crop.circle",
            summary: "Select individual phone numbers or emails from one contact to copy or share.",
            steps: [
                "Pick one contact. Select only the fields you want to include, then tap Done.",
                "Review the exact text. Copy it, open the share sheet or cancel. The script leaves the contact unchanged.",
            ],
            source: #"""
            import clipboard
            import contacts
            import dialogs

            def main():
                person = contacts.pick_person()
                if person is None:
                    return
                fields = [person.full_name] if person.full_name else []
                for kind, entries in [("Phone", person.phone), ("Email", person.email)]:
                    for label, value in entries:
                        if value:
                            name = contacts.localized_label(label) if label else kind
                            fields.append(f"{name}: {value}")
                if not fields:
                    dialogs.alert("No details", "Choose a contact with a name, phone number or email.")
                    return
                selected = dialogs.list_dialog("Fields to include", fields, multiple=True)
                if not selected:
                    return

                text = "\n".join(selected)
                if dialogs.alert("Contact snippet", text, "Copy", "Share") == 1:
                    clipboard.set(text)
                    dialogs.hud_alert("Copied")
                else:
                    dialogs.share_text(text)

            try:
                main()
            except RuntimeError as error:
                print("Contact:", error)
            """#
        ),
        AutomationExample(
            id: "ios-pin", title: "Drop a pin", icon: "mappin.and.ellipse",
            summary: "Get your current coordinates and accuracy. Open a pin in Apple Maps or copy its link.",
            steps: [
                "Allow location access for this run. The script waits up to 15 seconds for a recent reading, then stops updates.",
                "Check the estimated accuracy. Choose Maps to open the pin, Copy link to put it on the clipboard or Cancel to discard it.",
            ],
            source: #"""
            import time
            import clipboard
            import dialogs
            import location
            import shortcuts

            def current_position():
                location.start_updates()
                try:
                    end = time.monotonic() + 15
                    while time.monotonic() < end:
                        sample = location.get_location()
                        if sample and abs(time.time() - sample["timestamp"]) < 30:
                            return sample
                        time.sleep(0.25)
                finally:
                    location.stop_updates()

            def main():
                point = current_position()
                if not point:
                    dialogs.alert("No recent location", "Try again in a more open area.")
                    return
                coords = f"{point['latitude']:.6f},{point['longitude']:.6f}"
                info = f"{coords}\nEstimated accuracy ±{point['horizontal_accuracy']:.0f} m"
                link = f"https://maps.apple.com/place?coordinate={coords}"
                if dialogs.alert("Your location", info, "Maps", "Copy link") == 1:
                    if not shortcuts.open_url(link):
                        dialogs.alert("Could not open Maps", "Try copying the link instead.")
                else:
                    clipboard.set(link)
                    dialogs.hud_alert("Link copied")

            try:
                main()
            except RuntimeError as error:
                print("Location:", error)
            """#
        ),
        AutomationExample(
            id: "ios-level", title: "Pocket level", icon: "level",
            summary: "Use the motion sensor to estimate how far a surface tilts from horizontal.",
            steps: [
                "Set your device face up on a flat surface and tap Measure. Keep it still for a second.",
                "Compare the angle on different surfaces. A case or camera bump can change the reading. Requires a motion sensor.",
            ],
            source: #"""
            import math
            import time
            import dialogs
            import motion

            def measure():
                samples = []
                motion.start_updates()
                try:
                    for _ in range(20):
                        time.sleep(0.05)
                        vector = motion.get_gravity()
                        if vector:
                            x, y, z = vector
                            tilt = math.atan2(math.hypot(x, y), abs(z))
                            samples.append(math.degrees(tilt))
                finally:
                    motion.stop_updates()

                if not samples:
                    dialogs.alert("No readings", "Check that motion is available on this device.")
                elif max(samples) - min(samples) > 2:
                    dialogs.alert("Device moved", "Try again with the device resting still.")
                else:
                    angle = sum(samples) / len(samples)
                    dialogs.alert("Surface tilt", f"About {angle:.1f}° from horizontal")

            try:
                dialogs.alert("Pocket level", "Lay your device face up and hold still.", "Measure")
                measure()
            except RuntimeError as error:
                print("Motion:", error)
            """#
        ),
        AutomationExample(
            id: "ios-daily-alert", title: "Daily alert", icon: "bell.badge",
            summary: "Schedule a repeating local notification at your chosen time and manage it from the project.",
            steps: [
                "Pick a time and enter the message. Check what will appear on your lock screen before tapping Schedule.",
                "Run the same project to replace or turn off this alert. Turn it off before deleting the project.",
            ],
            source: #"""
            import dialogs
            import notification

            def main():
                key = "daily"
                if key in notification.get_scheduled():
                    if dialogs.alert("Daily alert", "An alert is active.", "Replace", "Turn off") == 2:
                        notification.cancel(key)
                        dialogs.hud_alert("Daily alert off")
                        return
                when = dialogs.time_dialog("Daily alert time")
                if when is None:
                    return
                text = dialogs.input_alert("Message", "This may appear on your lock screen.", "Plan tomorrow").strip()
                if not text:
                    return
                dialogs.alert(f"Every day at {when:%H:%M}", text, "Schedule")
                notification.schedule(
                    text, identifier=key, sound_name="default",
                    trigger={"hour": when.hour, "minute": when.minute, "repeats": True},
                )
                dialogs.hud_alert("Daily alert scheduled")

            try:
                main()
            except RuntimeError as error:
                print("Notification:", error)
            """#
        ),
    ]
}
