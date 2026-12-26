"""Passwords for one local project, stored on this device when unlocked.

Pythilo asks before the first access in each run. A project's items are
separate from Git credentials and from passwords belonging to other projects.
"""

from pythilo_runtime.ios import call as _call


def _request(op, service, account, **fields):
    if not all(isinstance(key, str) and key for key in (service, account)):
        raise ValueError("service and account must be non-empty strings")
    return _call("keychain." + op, service=service, account=account, **fields)


def get_password(service, account):
    """Return the saved password, or None when there is no entry."""
    return _request("get", service, account)


def set_password(service, account, password):
    if not isinstance(password, str):
        raise TypeError("password must be a string")
    _request("set", service, account, password=password)


def delete_password(service, account):
    _request("delete", service, account)
