"""Pick photos with the system picker. No access to the rest of the library."""

from io import BytesIO

from pythilo_runtime.ios import call as _call


class Asset:
    """A picked image in its current representation, available until script exit."""

    def __init__(self, path, uti):
        self._path = path
        self.uti = uti

    def get_image_data(self):
        """Return a BytesIO with a uti attribute such as 'public.heic'."""
        with open(self._path, "rb") as source:
            data = BytesIO(source.read())
        data.uti = self.uti
        return data


def pick_asset(*, multi=False):
    """Select one image or up to ten in order. Return None on cancellation."""
    files = _call("photos.pick_asset", multi=bool(multi))
    if not files:
        return None
    assets = [Asset(**item) for item in files]
    return assets if multi else assets[0]


def pick_image(*, raw_data=True, multi=False):
    """Return image bytes or a list of byte strings, or None on cancellation.

    Pythilo returns encoded data by default. No Pillow installation is needed.
    """
    if not raw_data:
        raise ValueError("Use raw_data=True. This runtime returns encoded image bytes.")
    assets = pick_asset(multi=multi)
    if assets is None:
        return None
    if multi:
        return [asset.get_image_data().getvalue() for asset in assets]
    return assets.get_image_data().getvalue()
