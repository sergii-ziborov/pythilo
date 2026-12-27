import Foundation

extension AutomationExample {
    static let textProjects: [AutomationExample] = [
        shortcut(
            id: "ios-clean-link", title: "Clean a link", icon: "link",
            summary: "Remove common tracking tags from a web address. Keep the page, search terms and section link intact.",
            prompt: "One web address",
            sample: "https://example.org/search?q=red%20shoes&utm_source=mail&size=8#results",
            usage: "Paste an HTTP or HTTPS link. The script edits the text locally without opening the page.",
            transform: #"""
            from urllib.parse import urlsplit, unquote_plus


            def transform(text):
                link = text.strip()
                url = urlsplit(link)
                if (url.scheme not in ("http", "https") or not url.hostname
                        or url.username is not None or any(c.isspace() for c in link)):
                    raise ValueError("Enter one HTTP or HTTPS link without login details.")

                # Keep original spelling, repeated keys and escaped characters.
                base, marker, fragment = link.partition("#")
                page, _, query = base.partition("?")
                fields = query.split("&")
                keys = [unquote_plus(f.partition("=")[0]).lower() for f in fields]
                if any(k in ("sig", "signature") or k.endswith("-signature") for k in keys):
                    return link  # Changing a signed address can make it unusable.
                tags = {"fbclid", "gclid", "msclkid", "mc_cid", "mc_eid"}
                keep = [f for f, k in zip(fields, keys)
                        if not k.startswith("utm_") and k not in tags]
                if keep == fields:
                    return link
                query = "&".join(keep)
                return page + ("?" + query if query else "") + marker + fragment
            """#
        ),
        shortcut(
            id: "ios-extract-links", title: "Extract links", icon: "link.badge.plus",
            summary: "Collect web links from a message or note. Get one copy of each link in the order it appeared.",
            prompt: "Text containing web links",
            sample: "Guide (https://example.org/start). Map https://example.org/map\nRead https://example.org/start again.",
            usage: "Paste a message with full HTTP or HTTPS addresses. The script never opens the links.",
            transform: #"""
            import re
            from urllib.parse import urlsplit


            def transform(text):
                links = {}
                for link in re.findall(r'''https?://[^\s<>"']+''', text, re.I):
                    link = link.rstrip(".,:;!?")
                    for left, right in [("(", ")"), ("[", "]")]:
                        excess = link.count(right) - link.count(left)
                        if excess > 0 and link.endswith(right):
                            tail = len(link) - len(link.rstrip(right))
                            link = link[:-min(excess, tail)]
                    try:
                        url = urlsplit(link)
                        if url.hostname and url.username is None:
                            links[link] = None
                    except ValueError:
                        continue
                if not links:
                    raise ValueError("Include an HTTP or HTTPS link without login details.")
                return "\n".join(links)
            """#
        ),
        shortcut(
            id: "ios-reading-time", title: "Reading time", icon: "book",
            summary: "Estimate how long a draft takes to read silently or present aloud. Adjust both reading speeds in the script.",
            prompt: "Article or speech",
            sample: "Small steps add up. Start with a paragraph today and finish a chapter tomorrow.",
            usage: "Paste your draft. The estimate counts words separated by spaces or line breaks.",
            transform: #"""
            from math import ceil


            def transform(text):
                words = len(text.split())

                def duration(words_per_minute):
                    seconds = ceil(words * 60 / words_per_minute)
                    minutes, seconds = divmod(seconds, 60)
                    return f"{minutes}m {seconds:02d}s"

                return "\n".join([
                    f"{words} word" + ("" if words == 1 else "s"),
                    f"Reading · {duration(220)}",
                    f"Speaking · {duration(140)}",
                ])
            """#
        ),
        shortcut(
            id: "ios-markdown-note", title: "Markdown note", icon: "note.text",
            summary: "Turn meeting notes into a Markdown file with a title, bullet points and action items.",
            prompt: "Title, then one item per line",
            sample: "Friday planning\nLaunch on Monday\n! Send the agenda\n! Confirm the room",
            filename: "note.md",
            usage: "Put the title on line one. Start an action item with ! and a space to make a checkbox.",
            transform: #"""
            def transform(text):
                title, *items = text.strip().splitlines()
                lines = ["# " + title.strip(), ""]
                for item in items:
                    item = item.strip()
                    if item.startswith("! "):
                        lines.append("- [ ] " + item[2:].strip())
                    elif item:
                        lines.append("- " + item.removeprefix("- "))
                return "\n".join(lines) + "\n"
            """#
        ),
    ]

    static let dataProjects: [AutomationExample] = [
        shortcut(
            id: "ios-json-csv", title: "JSON to CSV", icon: "tablecells",
            summary: "Convert a list of JSON records into a spreadsheet. New fields become columns and missing values stay blank.",
            prompt: "JSON array of objects",
            sample: #"[{"item":"Tea","count":2},{"item":"Rice","count":1,"unit":"kg"}]"#,
            filename: "records.csv",
            usage: "Enter JSON text with one object per row. The script quotes commas and protects formula-like text in spreadsheets.",
            transform: #"""
            import csv
            import io
            import json


            def cell(value):
                if isinstance(value, (list, dict)):
                    return json.dumps(value, ensure_ascii=False)
                # Prevent text in a shared record from becoming a formula.
                if isinstance(value, str) and value.lstrip().startswith(("=", "+", "-", "@")):
                    return "'" + value
                return value


            def transform(text):
                rows = json.loads(text)
                if (not isinstance(rows, list) or not rows
                        or not all(isinstance(row, dict) for row in rows)):
                    raise ValueError("Enter a nonempty JSON array of objects.")
                fields = list(dict.fromkeys(k for row in rows for k in row))
                if not fields or len(rows) * len(fields) > 100_000:
                    raise ValueError("Use between 1 and 100,000 cells.")
                table = io.StringIO()
                writer = csv.writer(table)
                writer.writerow(map(cell, fields))
                for row in rows:
                    writer.writerow(cell(row.get(k)) for k in fields)
                return table.getvalue()
            """#
        ),
        shortcut(
            id: "ios-spending", title: "Spending report", icon: "chart.bar",
            summary: "Group expenses by category and put the biggest totals first. All calculations use decimal amounts.",
            prompt: "Category, amount per line",
            sample: "Lunch,12.50\nTrain,4.20\nLunch,7.50\nCoffee,3.60",
            usage: "Enter one expense per line in the same currency. Use a decimal point and up to two decimal places.",
            transform: #"""
            from decimal import Decimal
            import re


            def transform(text):
                totals = {}
                for number, line in enumerate(text.splitlines(), 1):
                    if not line.strip():
                        continue
                    name, _, amount = line.rpartition(",")
                    name, amount = name.strip(), amount.strip()
                    if not name or not re.fullmatch(r"[0-9]{1,10}(\.[0-9]{1,2})?", amount):
                        raise ValueError(f"Use a category and amount on line {number}, e.g. Lunch,12.50")
                    totals[name] = totals.get(name, 0) + Decimal(amount)

                ordered = sorted(totals, key=totals.get, reverse=True)
                lines = [f"{name} · {totals[name]:.2f}" for name in ordered]
                lines.append(f"\nTotal · {sum(totals.values()):.2f}")
                return "\n".join(lines)
            """#
        ),
        shortcut(
            id: "ios-split-bill", title: "Split a bill", icon: "person.2",
            summary: "Split a total evenly among friends. Distribute any leftover cents so every share adds up.",
            prompt: "Total / number of people",
            sample: "87.50 / 3",
            usage: "Enter the full amount including any tip, then / and the number of people. Use a decimal point.",
            transform: #"""
            from decimal import Decimal
            import re


            def transform(text):
                match = re.fullmatch(r"([0-9]{1,10}(?:\.[0-9]{1,2})?)\s*/\s*([1-9][0-9]{0,3})", text.strip())
                if not match:
                    raise ValueError("Enter a total and 1 to 9999 people, e.g. 87.50 / 3.")
                total = Decimal(match[1])
                people = int(match[2])
                cents, extra = divmod(int(total * 100), people)

                def share(count, value):
                    who = "1 person pays" if count == 1 else f"{count} people pay"
                    return f"{who} {Decimal(value) / 100:.2f}"

                lines = [share(people - extra, cents)]
                if extra:
                    lines.insert(0, share(extra, cents + 1))
                return "\n".join(lines + [f"Total · {total:.2f}"])
            """#
        ),
        shortcut(
            id: "ios-calendar", title: "Calendar event", icon: "calendar.badge.plus",
            summary: "Make a calendar file you can share or import. The event uses local time and leaves your calendars untouched.",
            prompt: "Start, minutes, title on three lines",
            sample: "Tomorrow 15:30\n45\nDesign review",
            filename: "event.ics",
            usage: "Use Tomorrow or a date like 2027-06-30 with a 24-hour time. Add the duration in minutes and the title on separate lines.",
            transform: #"""
            from datetime import date, datetime, timedelta, timezone
            from uuid import uuid4


            def transform(text):
                try:
                    when, minutes, title = [line.strip() for line in text.strip().splitlines()]
                    day, clock = when.split()
                    if day.lower() == "tomorrow":
                        day = str(date.today() + timedelta(days=1))
                    start = datetime.strptime(day + " " + clock, "%Y-%m-%d %H:%M")
                    if not title or not 1 <= int(minutes) <= 1440:
                        raise ValueError
                    end = start + timedelta(minutes=int(minutes))
                except (ValueError, OverflowError):
                    raise ValueError("Use three lines with a date and time, 1 to 1440 minutes, and a title.") from None

                # Escape calendar punctuation and fold long UTF-8 lines.
                title = title.replace("\\", "\\\\").replace(";", "\\;").replace(",", "\\,")
                summary = ["SUMMARY:"]
                for char in title:
                    if len((summary[-1] + char).encode()) > 75:
                        summary.append(" ")
                    summary[-1] += char

                now = datetime.now(timezone.utc)
                return "\r\n".join([
                    "BEGIN:VCALENDAR", "VERSION:2.0", "PRODID:-//Pythilo//Events//EN",
                    "BEGIN:VEVENT", f"UID:{uuid4()}@pythilo",
                    f"DTSTAMP:{now:%Y%m%dT%H%M%SZ}",
                    f"DTSTART:{start:%Y%m%dT%H%M%S}", f"DTEND:{end:%Y%m%dT%H%M%S}",
                    *summary, "END:VEVENT", "END:VCALENDAR", "",
                ])
            """#
        ),
    ]

    /// Each project is a standalone, editable main.py. The preview sends the
    /// same input to the same Python function as the saved Shortcuts action.
    private static func shortcut(id: String, title: String, icon: String, summary: String,
                                 prompt: String, sample: String, filename: String? = nil,
                                 usage: String, transform: String) -> Self {
        let delivery: String
        let action: String
        let next: String
        if let filename {
            action = "Run Pythilo Script for Files"
            next = "Add Save File to choose where to put \(filename), or Share to send the file."
            delivery = #"""
            def deliver(result, shortcut):
                import tempfile
                from pathlib import Path

                filename = "\#(filename)"
                data = result.encode("utf-8")
                if shortcut:
                    shortcuts.set_output_data(data, filename)
                else:
                    with tempfile.TemporaryDirectory(dir=".") as folder:
                        path = Path(folder) / filename
                        path.write_bytes(data)
                        if dialogs.export_document(path):
                            print("Saved", filename)
            """#
        } else {
            action = "Run Pythilo Script"
            next = "Add Show Result to read the output, or Copy to Clipboard to use it in another app."
            delivery = #"""
            def deliver(result, shortcut):
                if shortcut:
                    shortcuts.set_output_text(result)
                else:
                    print(result)
                    preview = result if len(result) <= 500 else result[:500] + "…"
                    choice = dialogs.alert("\#(title)", preview, "Copy", "Share", "Done",
                                           hide_cancel_button=True)
                    if choice == 1:
                        import clipboard
                        clipboard.set(result)
                    elif choice == 2:
                        dialogs.share_text(result)
            """#
        }

        // Only built-in sample strings are compiled into the script. User
        // input always travels as an argument or comes from a native dialog.
        let source = #"""
        import sys
        import dialogs
        import shortcuts
        \#(transform)


        \#(delivery)


        def main():
            shortcut = shortcuts.is_running_shortcut()
            text = "\n".join(sys.argv[1:])
            if not shortcut:
                sample = \#(sample.debugDescription)
                text = dialogs.text_dialog("\#(prompt)", text or sample,
                                           autocorrection=False, autocapitalization=0)
                if text is None:
                    return

            try:
                if not text.strip():
                    raise ValueError("\#(prompt)")
                result = transform(text)
            except ValueError as error:
                if shortcut:
                    raise
                dialogs.alert("Check your input", str(error))
                return
            deliver(result, shortcut)


        main()
        """#

        return Self(
            id: id, title: title, icon: icon, summary: summary,
            steps: [
                usage,
                "In Shortcuts, add \(action). Select the project and main.py, then pass your text in Arguments.",
                next,
            ],
            source: source,
            preview: .custom(sample: sample, prompt: prompt, filename: filename)
        )
    }
}
