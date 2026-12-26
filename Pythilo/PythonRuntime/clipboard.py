"""Read or replace text and images on the system pasteboard."""

import base64
import io
import operator

from pythilo_runtime.ios import call as _call


def get():
    """Return the current text, or an empty string if no text is available."""
    return _call("clipboard.get")


def set(string):
    if not isinstance(string, str):
        raise TypeError("clipboard.set expects a string")
    _call("clipboard.set", text=string)


def _encode_image(image):
    if hasattr(image, "save"):
        output = io.BytesIO()
        image.save(output, format="PNG")
        image = output.getvalue()
    if not isinstance(image, (bytes, bytearray)):
        raise TypeError("Pass encoded image bytes or an image with save()")
    if len(image) > 8 * 1024 * 1024:
        raise ValueError("Images must be 8 MiB or smaller")
    return base64.b64encode(image).decode("ascii")


def get_image(idx=0, *, raw_data=None):
    """Return a Pillow image if available, otherwise encoded bytes. No image returns None.

    Use raw_data=True to always get bytes, or False to require Pillow.
    """
    idx = operator.index(idx)
    if idx < 0:
        raise ValueError("idx must be non-negative")
    encoded = _call("clipboard.get_image", index=idx)
    if encoded is None:
        return None
    data = base64.b64decode(encoded)
    if raw_data is not True:
        try:
            from PIL import Image
        except ImportError:
            if raw_data is False:
                raise
        else:
            return Image.open(io.BytesIO(data))
    return data


def set_image(image, format="png", jpeg_quality=0.75):
    """Copy encoded image bytes or a Pillow image to the pasteboard as PNG or JPEG."""
    quality = float(jpeg_quality) if format == "jpeg" else 0.75
    if format not in ("png", "jpeg") or not 0 <= quality <= 1:
        raise ValueError("Use png or jpeg and a JPEG quality between 0 and 1")
    _call("clipboard.set_image", data=_encode_image(image), format=format, quality=quality)
