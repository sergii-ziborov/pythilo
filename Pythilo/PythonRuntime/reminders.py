"""Read lists and create new reminders after approval for this script run.

Existing reminders and lists are read-only. A due date does not schedule an
alert by itself. For an alert, assign alarms=[Alarm(due)] before saving.
"""

from collections import namedtuple
from datetime import datetime

from pythilo_runtime.ios import call as _call


class Calendar(namedtuple("Calendar", "title identifier")):
    """A snapshot of a Reminders list."""
    __slots__ = ()

    @staticmethod
    def default_calendar():
        return get_default_calendar()


def _calendar(record):
    return Calendar(**record) if record else None


def _calendar_id(calendar):
    if calendar is None:
        return None
    if not isinstance(calendar, Calendar) or not calendar.identifier:
        raise TypeError("Pass a calendar from get_all_calendars()")
    return calendar.identifier


def get_all_calendars():
    return [_calendar(item) for item in _call("reminders.calendars")]


def get_default_calendar():
    return _calendar(_call("reminders.default"))


def get_calendar(calendar_id):
    if not isinstance(calendar_id, str) or not calendar_id:
        raise ValueError("Pass a calendar identifier")
    return _calendar(_call("reminders.calendar", calendar=calendar_id))


def _date(seconds):
    return None if seconds is None else datetime.fromtimestamp(seconds)


def _timestamp(date):
    if not isinstance(date, datetime):
        raise TypeError("Use a datetime for the due date and each alarm")
    return date.timestamp()


class Alarm:
    """An alarm at an absolute date and time."""
    __slots__ = ("date",)

    def __init__(self, date=None):
        self.date = date


class Reminder:
    def __init__(self, calendar=None, notes=None, *, title="", priority=0, due_date=None,
                 completed=False, url=None, alarms=None):
        # Pythonista takes an optional Calendar. A string is a title for convenience.
        if isinstance(calendar, str):
            if title:
                raise TypeError("Specify the title only once")
            title, calendar = calendar, None
        self.calendar = calendar
        self.title = title
        self.notes = notes
        self.priority = priority
        self.due_date = due_date
        self.completed = completed
        self.url = url
        self.alarms = list(alarms or ())
        self.completion_date = None
        self._identifier = None

    @property
    def identifier(self):
        return self._identifier

    def save(self):
        """Add this reminder once. Saving an existing reminder is unsupported."""
        if self._identifier is not None:
            raise RuntimeError("Existing reminders are read-only in Pythilo")
        if not isinstance(self.title, str) or not self.title.strip():
            raise ValueError("Supply a reminder title")
        if type(self.priority) is not int or not 0 <= self.priority <= 9:
            raise ValueError("priority must be an integer from 0 to 9")
        if type(self.completed) is not bool:
            raise TypeError("completed must be a bool")
        if self.notes is not None and not isinstance(self.notes, str):
            raise TypeError("notes must be text")
        if not all(isinstance(item, Alarm) for item in self.alarms):
            raise TypeError("Pass a list of Alarm objects")
        dates = [_timestamp(item.date) for item in self.alarms]
        due = _timestamp(self.due_date) if self.due_date is not None else None
        record = _call("reminders.create", calendar=_calendar_id(self.calendar), title=self.title,
                       notes=self.notes or "", priority=self.priority, completed=self.completed,
                       due=due, url=self.url, alarms=dates)
        self._identifier = record["identifier"]
        self.calendar = _calendar(record.get("calendar"))
        self.completion_date = _date(record.get("completion"))

    @classmethod
    def _read(cls, record):
        item = cls(_calendar(record.get("calendar")), title=record["title"], notes=record.get("notes"),
                   priority=record["priority"], completed=record["completed"], url=record.get("url"),
                   due_date=_date(record.get("due")), alarms=[Alarm(_date(d)) for d in record["alarms"]])
        item._identifier = record["identifier"]
        item.completion_date = _date(record.get("completion"))
        return item


def get_reminders(calendar=None, completed=None):
    """Return snapshots, optionally filtered by list and completion status."""
    if completed is not None and type(completed) is not bool:
        raise TypeError("completed must be True, False or None")
    records = _call("reminders.list", calendar=_calendar_id(calendar), completed=completed)
    return [Reminder._read(record) for record in records]


def get_completed_reminders(calendar=None):
    return get_reminders(calendar, completed=True)
