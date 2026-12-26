"""Run saved scripts from Apple Shortcuts and build links for local projects.

Arguments precede any input files in sys.argv[1:]. Use print() for a text
result, or use the file action with set_output_data() or set_output_files().
"""

import base64
import os
import shlex
from urllib.parse import quote, urlencode

from pythilo_runtime.ios import call


def is_running_shortcut():
    """True in a Run Pythilo Script action, including its file-output variant."""
    try:
        return call("shortcuts.active")
    except RuntimeError:
        return False


def open_url(url):
    """Ask iOS to open a web link or an app URL. Returns the system result."""
    if not isinstance(url, str):
        raise TypeError("url must be a string")
    return call("shortcuts.open_url", url=url)


def open_shortcuts_app(name=None, shortcut_input=""):
    """Open Shortcuts or run a named shortcut with optional text."""
    if name is None:
        return open_url("shortcuts://")
    params = {"name": name}
    if shortcut_input:
        params.update(input="text", text=shortcut_input)
    return open_url("shortcuts://run-shortcut?" + urlencode(params, quote_via=quote))


def pythilo_url(path="main.py", action="run", args=None, argv=None, *, project=None):
    """Link to a saved .py file, relative to a project. A run link asks first."""
    if action not in ("run", "open"):
        raise ValueError("action must be 'run' or 'open'")
    if project is None:
        project = os.path.basename(os.path.normpath(os.environ.get("PYTHILO_PROJECT", "")))
    if not project or "/" in project or project.startswith("."):
        raise ValueError("name a project")
    if not path.endswith(".py") or any(not p or p.startswith(".") for p in path.split("/")):
        raise ValueError("use a relative .py path within the project")
    if argv is None:
        argv = shlex.split(args or "")
    if isinstance(argv, (str, bytes)):
        raise TypeError("argv must be a sequence of strings")
    params = [("project", project), ("script", path)]
    params.extend(("arg", arg) for arg in argv)
    return f"pythilo://{action}?" + urlencode(params, quote_via=quote)


def pythonista_url(path="", action="run", args=None, argv=None):
    """Compatibility spelling. Links always open Pythilo."""
    return pythilo_url(path or "main.py", action, args, argv)


def set_output_text(text):
    """Replace printed output with this string for the next Shortcuts action."""
    if not isinstance(text, str):
        raise TypeError("text must be a string")
    call("shortcuts.text", text=text)


def set_output_data(data, filename, uti=None):
    """Return one in-memory file from the file-output action."""
    set_output_files([{"data": data, "filename": filename, "uti": uti}])


def set_output_files(file_infos):
    """Return files described by path or by data and filename, with optional uti."""
    files = []
    remaining = 8 * 1024 * 1024
    for info in file_infos:
        if len(files) >= 32:
            raise ValueError("return at most 32 files")
        if "path" in info:
            with open(info["path"], "rb") as source:
                data = source.read(remaining + 1)
            name = info.get("filename") or os.path.basename(info["path"])
        else:
            data, name = info["data"], info["filename"]
        if not isinstance(data, (bytes, bytearray)):
            raise TypeError("file data must be bytes")
        remaining -= len(data)
        if remaining < 0:
            raise ValueError("file results must total 8 MiB or less")
        files.append({"filename": name, "data": base64.b64encode(data).decode("ascii"), "uti": info.get("uti")})
    call("shortcuts.files", files=files)


def set_output_image(image):
    """Return an encoded image path, PNG/JPEG bytes, or a PIL-style image."""
    if isinstance(image, (str, os.PathLike)):
        return set_output_files([{"path": image}])
    if hasattr(image, "save"):
        import io
        output = io.BytesIO()
        image.save(output, format="PNG")
        image = output.getvalue()
    if image.startswith(b"\x89PNG\r\n\x1a\n"):
        return set_output_data(image, "image.png", "public.png")
    if image.startswith(b"\xff\xd8"):
        return set_output_data(image, "image.jpg", "public.jpeg")
    raise ValueError("use PNG or JPEG bytes, a file path, or an image with save()")
