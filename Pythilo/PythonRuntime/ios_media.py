"""On-device QR codes, text recognition and JPEG resizing.

Pass PNG, JPEG or HEIC bytes (up to 8 MiB and 25 megapixels). No photo
library permission, clipboard access or network connection is used here.
"""

import base64

from pythilo_runtime.ios import call as _call


def _encode(image):
    if not isinstance(image, (bytes, bytearray)):
        raise TypeError("Pass image bytes, for example from photos.pick_image()")
    if not 0 < len(image) <= 8 * 1024 * 1024:
        raise ValueError("Pass a non-empty image up to 8 MiB")
    return base64.b64encode(image).decode("ascii")


def make_qr(text):
    """Return a high-contrast QR code as PNG bytes for a string up to 2,000 UTF-8 bytes."""
    if not isinstance(text, str):
        raise TypeError("Pass a text string")
    if not 0 < len(text.encode("utf-8")) <= 2000:
        raise ValueError("Use 1 to 2,000 UTF-8 bytes for a QR code")
    return base64.b64decode(_call("media.make_qr", text=text))


def read_qr(image):
    """Return the text in each QR code as a list. Links are never opened."""
    return _call("media.read_qr", data=_encode(image))


def image_info(image):
    """Return width, height, image type (UTI) and byte count. No location or EXIF data."""
    return _call("media.image_info", data=_encode(image))


def recognize_text(image):
    """Read text using Apple Vision. Return an empty string if no words are found."""
    return _call("media.recognize_text", data=_encode(image))


def resize(image, max_side=1280, quality=0.8):
    """Return a JPEG with the original aspect ratio and a maximum edge in pixels."""
    if type(max_side) is not int or not 1 <= max_side <= 4096:
        raise ValueError("max_side must be an integer from 1 to 4096")
    if type(quality) not in (int, float) or not 0 <= quality <= 1:
        raise ValueError("quality must be between 0 and 1")
    return base64.b64decode(_call("media.resize", data=_encode(image), max_side=max_side, quality=quality))
