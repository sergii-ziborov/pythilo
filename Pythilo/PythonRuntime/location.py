"""Foreground location updates. Samples are available only during this script."""

from pythilo_runtime.ios import call as _call


def is_authorized():
    """Return whether iOS has granted Pythilo location access, without prompting."""
    return _call("location.is_authorized")


def start_updates():
    """Request permission if needed and start asynchronous location updates."""
    _call("location.start_updates")


def get_location():
    """Return a location dictionary, or None before the first fix and after stop."""
    return _call("location.get_location")


def stop_updates():
    """Stop location updates and forget the last sample."""
    _call("location.stop_updates")
