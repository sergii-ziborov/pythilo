"""Text to speech with the voices available on this device."""

from pythilo_runtime.ios import call as _call


def get_synthesis_languages():
    return _call("speech.languages")


def say(text, language=None, rate=0.5):
    """Queue speech and return immediately. Use is_speaking() to wait."""
    if not isinstance(text, str) or (language is not None and not isinstance(language, str)):
        raise TypeError("text and language must be strings")
    rate = float(rate)
    if not 0.0 <= rate <= 1.0:
        raise ValueError("rate must be between 0 and 1")
    _call("speech.say", text=text, language=(language or "").replace("_", "-"), rate=rate)


def stop():
    _call("speech.stop")


def is_speaking():
    return _call("speech.is_speaking")


speak = say
languages = get_synthesis_languages
