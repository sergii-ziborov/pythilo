# Run Python from iOS

Open **Labs → All → iOS automation** or **Projects → New project → iOS automation**.
Swipe through the categories or tap **All 26** to search by project, task or
module. Tap a star to keep a project in **Favorites** on this device.
The **Preview** filter lists 15 projects you can try without creating a folder.

| Category | Examples |
| --- | --- |
| Photos & QR | Photo to text, Make a QR code, Read QR codes, Resize a photo, Inspect a photo |
| Daily tools | Add a reminder, Today’s agenda, Journal entry, Time blocks, Break timer |
| Files & data | Make a checklist, JSON to CSV, Spending report, Split a bill, Calendar event |
| Device | Contact snippet, Drop a pin, Pocket level, Daily alert, Read aloud |
| Text & links | Clean text, Clean a link, Extract links, Reading time, Markdown note, Share a list |

For **Make a QR code**, replace the sample URL with a link or a message and
tap **Run preview**. Use **Save to Files** for the PNG. To extract text from
a screenshot, select **Photo to text** and tap **Choose photo**. Review the
result before copying or sharing it. The photo stays out of your project.
The same script runs locally for a preview and a Shortcuts action.

Tap **View main.py** to inspect the script. **Create project** saves an editable
copy, using the name you entered in New project. Tap **Run** in the editor to
try the interactive version. Projects using live sensors, notification schedules,
contacts or Reminders require an interactive run. For example, **Daily alert**
lets you replace or turn off the repeating notification from the same project.

## Apple Shortcuts and the share sheet

1. In Shortcuts, add **Run Pythilo Script**. Select the local project and enter
   `main.py` or a path such as `tools/clean.py`.
2. Add a text value to **Arguments**. For text selected in another app, enable
   **Show in Share Sheet** in the shortcut's details and use **Shortcut Input**
   as the argument. A named shortcut can also run from Siri or an automation.
3. Add **Show Result** or another action that takes text.

Python sees one `sys.argv` entry per argument. An argument may contain spaces,
quotes, newlines or Unicode. Arguments precede the absolute paths of any
**Input Files**. Files are temporary copies, each in its own folder, and are
removed when the job finishes. Save any data you need before returning.

```python
import sys
import shortcuts

text = " ".join(sys.argv[1:])
cleaned = " ".join(text.split())
if shortcuts.is_running_shortcut():
    shortcuts.set_output_text(cleaned)
else:
    print(cleaned)
```

The text action returns standard output, including newlines, unless
`set_output_text()` supplies an explicit result. A failed script reports an
error. Standard error stays out of the result.

Choose **Run Pythilo Script for Files** to produce files. This example takes
one UTF-8 file as **Input Files** and no arguments.

```python
import sys
from pathlib import Path
import shortcuts

source = Path(sys.argv[1]).read_text(encoding="utf-8")
result = "\n".join(sorted(source.splitlines()))
shortcuts.set_output_data(result.encode("utf-8"), "sorted.txt", "public.plain-text")
```

Use `shortcuts.set_output_files([{"path": "report.csv"}, {"data": b"ok", "filename": "status.txt"}])`
for multiple files, or `shortcuts.set_output_image("chart.png")` for an image.
The file action converts ordinary text output to `output.txt`.

These actions require an authenticated device and a free interpreter. They run
the saved script without opening a window. A project rename preserves the
selection. Deleting a project and creating another with the same name requires
selecting the new project. Pick the project again when moving a shortcut to
another device. Pythilo refuses to interrupt an existing run or start a second
terminal during a shortcut. It asks Python to stop after 20 seconds. iOS may
interrupt background work sooner. Use up to 256 arguments (1 MiB total), 32
input files and 32 output files (8 MiB each way), and 400,000 bytes of text
output. `input()` receives EOF. Use Shortcuts actions to gather input, choose
files or show results. Interactive iOS services require a foreground run.

## Links and home screen launchers

Open a Python file and select **Project actions → iOS automation** to generate
an Open or Run link. In Shortcuts, use **Open URLs** with the copied link if
your script needs a dialog, then add the shortcut to your Home Screen.

```text
pythilo://open?project=Reports&script=tools%2Fclean.py
pythilo://run?project=Reports&script=main.py&arg=New%20York&arg=42
```

A Run link opens the saved script for review. Check the project and arguments
before selecting **Run script**. Links accept local Python paths and repeated
`arg` or `argv` values. Hidden files, symbolic links, parent paths, embedded
source and callback parameters are rejected. Keep secrets out of URLs.

```python
import shortcuts

print(shortcuts.pythilo_url("main.py", argv=["New York", "42"]))
shortcuts.open_shortcuts_app("Save report", shortcut_input="May results")
```

`shortcuts.pythonista_url()` is a compatibility spelling for the Pythilo
link generator. `shortcuts.open_url()` opens a web or app URL in iOS.

## Interactive Python modules

Use Run, Debug or the main terminal in a local project. The native bridge
checks which job was submitted by the app. A shared room, MCP job, lesson,
additional terminal lane or Python worker thread cannot enable these features
by sending a flag. All Python programs still share one interpreter and the
app's file and network permissions. Only run code you trust.

| Module | Available operations |
| --- | --- |
| `clipboard` | Read or write text with `get()` and `set()`. Use `get_image(raw_data=True)` for encoded bytes and `set_image(data)` for PNG or JPEG output. |
| `dialogs` | Alerts, password and login fields, lists, multiline text, date, time and duration pickers. Share text, links or images. Pick or export a document. |
| `console` | Alerts, secure input, HUD messages, `clear()`, `is_in_background()`, `quicklook(path)` and `open_in(path)` for project files. |
| `speech` | `say(text, language="en-US", rate=0.5)`, `get_synthesis_languages()`, `is_speaking()`, `stop()`. |
| `photos` | `pick_image()` returns encoded bytes. `pick_asset(multi=True)` selects up to ten photos. Each asset's `get_image_data()` returns a file-like object with a `uti`. |
| `ios_media` | Use `recognize_text(image)`, `read_qr(image)`, `image_info(image)` and `resize(image, max_side=1280, quality=0.8)` with PNG, JPEG or HEIC bytes. `make_qr(text)` returns PNG bytes. |
| `contacts` | `pick_person()` returns one selected contact, including names, organization and labeled phone and email pairs. Cancel returns `None`. |
| `location` | `start_updates()`, `get_location()`, `stop_updates()`, `is_authorized()`. The first sample may take time. |
| `motion` | Start and stop updates. Read gravity, attitude, user acceleration and magnetic field. Hardware support varies. |
| `notification` | Schedule local notifications, list pending IDs, cancel or remove delivered notifications for this project. A tap can open a Pythilo link. |
| `reminders` | Read lists and reminders or create a new `Reminder` with an optional due date and alarms. Existing reminders are read-only. |
| `keychain` | `set_password(service, account, password)`, `get_password(service, account)`, `delete_password(service, account)`. Items belong to this project on this device. |

Pythilo asks for access to location, Reminders and project passwords on each
run that requests them. iOS controls system permissions. Photo and contact
pickers expose only what you choose. Stop cancels open script dialogs and ends
sensor updates. Notifications already scheduled remain active after a run.

The `ios_media` functions also work in a Shortcuts action. They process
supplied bytes locally. Use one image of up to 8 MiB and 25 megapixels.
The QR generator accepts up to 2,000 UTF-8 bytes. Reading a QR code returns
a list of strings and leaves links unopened. Resizing returns a separate JPEG
without the original photo's metadata.

For example, connect **Select Photos** to **Run Pythilo Script**, choose
one picture as **Input Files**, leave **Arguments** empty and add **Show Result**.

```python
from pathlib import Path
import sys
import ios_media
import shortcuts

photo = Path(sys.argv[1]).read_bytes()
text = ios_media.recognize_text(photo)
shortcuts.set_output_text(text or "No text found")
```

```python
import notification
import shortcuts

notification.schedule(
    "Review today's report",
    delay=600,
    identifier="review",
    action_url=shortcuts.pythilo_url("main.py", action="open"),
)
```

The modules cover a subset of the [Pythonista iOS APIs](https://omz-software.com/pythonista/docs-3.4/py3/ios/index.html).
Pythilo uses Apple's [Shortcuts input types](https://support.apple.com/guide/shortcuts/input-types-apd7644168e1/ios)
and [URL scheme](https://support.apple.com/guide/shortcuts/run-a-shortcut-using-a-url-scheme-apd624386f42/ios).
There is no separate keyboard or share extension. A shortcut enabled for the
share sheet is the entry point from other apps.

## Packages used by a script

In a project, open **Project actions → Packages**. Type at least two letters
to search by name. For example, type `djan`, choose **Django** and review the
available releases. The latest compatible stable wheel is selected by default.
Select a different release to change the install button. **Show all** also
lists pre-releases, withdrawn releases and builds that cannot run here.

**Install** puts the selected version in this project's `.pythilo/site-packages`,
even if Pythilo includes the same version. pip checks dependencies and can reuse
packages from Downloads. Tap an installed package to change versions. Removing
your project's copy leaves the included copy available.

Name suggestions use a bundled snapshot of the PyPI index. For a new project
on PyPI, type the full name and tap **Look up**. Releases and summaries come
from PyPI. You can also enter requirements such as `requests>=2` directly,
install `requirements.txt` or use the project's terminal.

```sh
python -m pip install 'markdown-it-py>=4,<5'
pip install -r requirements.txt
pip show markdown-it-py
pip check
pip freeze
pip uninstall -y markdown-it-py
```

Quote version comparisons in the terminal because it supports shell
redirection. The Packages field passes arguments directly to pip. The terminal
also accepts `pip3` and `python3 -m pip`. A shortcut uses the same project's
`.pythilo/site-packages`. Install dependencies and download required runtime
packs before scheduling a script.

Pythilo stages pure-Python wheels before changing the project. Updates remove
superseded files, preserve shared files and roll back if publication fails.
The app provides pip itself. Native extensions must ship signed with the app.
Use Downloads for available native packages, including NumPy and PyTorch.
Source builds, editable installs and user-selected installation directories
are unsupported on this runtime.
