"""Local notifications for this project. Delivery continues after the script exits."""

import math

from pythilo_runtime.ios import call as _call


def schedule(message=None, delay=0, sound_name=None, action_url=None, title=None, subtitle=None,
             attachments=None, trigger=None, actions=None, identifier=None):
    """Return an identifier. Reusing it replaces a pending notification.

    Supply a delay in seconds or a calendar trigger such as
    {"hour": 9, "minute": 0, "repeats": True}. Sound may be None or 'default'.
    A pythilo://open or pythilo://run link opens the usual script review on tap.
    """
    if attachments or actions:
        raise NotImplementedError("Notification attachments and custom buttons are unavailable.")
    if trigger is not None:
        if not isinstance(trigger, dict):
            raise TypeError("trigger must be a calendar dictionary")
        for key, value in trigger.items():
            if type(value) is not (bool if key == "repeats" else int):
                raise ValueError(f"Invalid calendar field: {key}")
    for value in (message, sound_name, action_url, title, subtitle, identifier):
        if value is not None and not isinstance(value, str):
            raise TypeError("Notification text, links and identifiers must be strings.")
    if not (message or title):
        raise ValueError("Supply a notification message or title.")
    if not math.isfinite(delay) or delay < 0:
        raise ValueError("delay must be a finite nonnegative number of seconds")
    return _call("notification.schedule", message=message, delay=float(delay), sound_name=sound_name,
                 action_url=action_url, title=title, subtitle=subtitle, trigger=trigger, identifier=identifier)


def get_scheduled():
    """List pending notification identifiers for the current project."""
    return _call("notification.get_scheduled")


def cancel(identifier):
    """Cancel a pending notification."""
    _call("notification.cancel", identifier=identifier)


def cancel_all():
    """Cancel only this project's pending notifications."""
    _call("notification.cancel_all")


def remove_delivered(identifier):
    """Remove a previously delivered notification from Notification Center."""
    _call("notification.remove_delivered", identifier=identifier)


def remove_all_delivered():
    """Remove this project's delivered notifications from Notification Center."""
    _call("notification.remove_all_delivered")
