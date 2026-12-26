"""One selected contact. Only the system picker can read the address book."""

from pythilo_runtime.ios import call as _call


class Person:
    """A snapshot of selected fields. Changes remain local to your script."""

    def __init__(self, *, first_name="", middle_name="", last_name="", full_name="",
                 organization="", phone=(), email=()):
        self.first_name = first_name
        self.middle_name = middle_name
        self.last_name = last_name
        self.full_name = full_name
        self.organization = organization
        self.phone = [tuple(item) for item in phone]
        self.email = [tuple(item) for item in email]


def pick_person():
    """Return a Person selected in the system picker, or None on cancellation."""
    data = _call("contacts.pick_person")
    return None if data is None else Person(**data)


def localized_label(label):
    """Display the system label from a (label, value) phone or email tuple."""
    return _call("contacts.localized_label", label=label)
