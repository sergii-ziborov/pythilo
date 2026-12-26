"""Native prompts, file previews and console controls for local scripts."""

import os

from pythilo_runtime.ios import call as _call


def _prompt(title, message, buttons, hide_cancel_button, fields=()):
    result = _call("console.alert", title=str(title), message=str(message or ""),
                   buttons=buttons, hideCancel=bool(hide_cancel_button), fields=fields)
    if result is None:
        raise KeyboardInterrupt
    return result


def alert(title, message="", button1="OK", button2=None, button3=None, hide_cancel_button=False):
    """Return the selected button's 1-based index, or raise KeyboardInterrupt on cancel."""
    buttons = [str(item) for item in (button1, button2, button3) if item]
    return _prompt(title, message, buttons or ["OK"], hide_cancel_button)


def input_alert(title, message="", input="", ok_button_title="OK", hide_cancel_button=False):
    return _prompt(title, message, [ok_button_title], hide_cancel_button, [{"value": input}])[0]


def password_alert(title, message="", password="", ok_button_title="OK", hide_cancel_button=False):
    return _prompt(title, message, [ok_button_title], hide_cancel_button, [{"value": password, "secure": True}])[0]


def login_alert(title, message="", login="", password="", ok_button_title="OK"):
    fields = [{"value": login, "placeholder": "Login"},
              {"value": password, "placeholder": "Password", "secure": True}]
    return tuple(_prompt(title, message, [ok_button_title], False, fields))


def secure_input(prompt=""):
    return password_alert(prompt or "Password")


def hud_alert(message, icon="success", duration=1.8):
    duration = float(duration)
    if icon not in ("success", "error") or not 0.25 <= duration <= 5:
        raise ValueError("Use success or error and a duration between 0.25 and 5 seconds")
    _call("console.hud", message=str(message), icon=icon, duration=duration)


def clear():
    _call("console.clear")


def is_in_background():
    return _call("console.background")


def quicklook(file_path):
    """Preview a project file or a sequence of project files until dismissed."""
    paths = [file_path] if isinstance(file_path, (str, os.PathLike)) else file_path
    _call("console.quicklook", paths=[os.path.abspath(path) for path in paths])


def open_in(file_path):
    """Share a project file, returning the chosen activity identifier or None."""
    return _call("console.open_in", path=os.path.abspath(file_path))
