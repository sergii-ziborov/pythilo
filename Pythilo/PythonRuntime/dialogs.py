"""Native dialogs and the system share sheet. Cancel returns None except on alerts."""

import datetime
import os

from console import alert, hud_alert, input_alert, login_alert, password_alert
from pythilo_runtime.ios import call as _call


def list_dialog(title="", items=None, multiple=False):
    """Choose original objects, using the title for dictionaries with a title."""
    items = list(items) if items is not None else []
    labels = [str(item.get("title", item) if isinstance(item, dict) else item) for item in items]
    indices = _call("dialogs.list", title=str(title), items=labels, multiple=bool(multiple))
    if indices is None:
        return None
    selected = [items[index] for index in indices]
    return selected if multiple else selected[0]


def text_dialog(title="", text="", font=("<system>", 16), autocorrection=None,
                autocapitalization=2, spellchecking=None):
    """Edit a multiline string."""
    name, size = font
    return _call("dialogs.text", title=str(title), text=str(text), font=str(name), size=float(size),
                 autocorrection=autocorrection, capitalization=int(autocapitalization), spelling=spellchecking)


def _date(title, mode):
    seconds = _call("dialogs.date", title=str(title), mode=mode)
    return None if seconds is None else datetime.datetime.fromtimestamp(seconds)


def date_dialog(title=""):
    return _date(title, "date")


def time_dialog(title=""):
    return _date(title, "time")


def datetime_dialog(title=""):
    return _date(title, "datetime")


def duration_dialog(title=""):
    return _call("dialogs.date", title=str(title), mode="duration")


def share_text(text):
    _call("dialogs.share_text", text=str(text))


def share_url(url):
    _call("dialogs.share_url", url=str(url))


def share_image(img):
    """Open the share sheet for encoded image bytes or a Pillow image."""
    from clipboard import _encode_image
    _call("dialogs.share_image", data=_encode_image(img))


def pick_document(types=("public.data",)):
    """Pick a temporary file copy. Move it into the project to keep it."""
    return _call("dialogs.pick", types=[types] if isinstance(types, str) else list(types))


def export_document(file_path):
    """Save a copy of a project file in Files, returning False on cancel."""
    return bool(_call("dialogs.export", path=os.path.abspath(file_path)))
