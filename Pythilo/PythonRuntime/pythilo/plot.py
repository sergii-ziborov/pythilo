"""Offline charts for Pythilo notebooks. Chart objects also save as PNG files."""

from dataclasses import dataclass
from itertools import islice
import math
import struct
import zlib

_WIDTH, _HEIGHT = 640, 360
_PAD = 32
_INK = (40, 61, 86)
_BLUE = (25, 113, 194)
_LIMIT = 8192


def _numbers(values):
    values = [float(value) for value in islice(values, _LIMIT + 1)]
    if not 0 < len(values) <= _LIMIT or not all(map(math.isfinite, values)):
        raise ValueError(f"Use 1 to {_LIMIT} finite values.")
    return values


def _chunk(name, payload):
    return struct.pack(">I", len(payload)) + name + payload + struct.pack(">I", zlib.crc32(name + payload))


@dataclass(frozen=True)
class Chart:
    description: str
    png: bytes

    def __repr__(self):
        return self.description

    def _repr_png_(self):
        return self.png

    def save(self, path):
        with open(path, "wb") as file:
            file.write(self.png)


class _Canvas:
    def __init__(self):
        self.pixels = bytearray(b"\xff" * (3 * _WIDTH * _HEIGHT))

    def rectangle(self, left, top, right, bottom, color):
        left, right = max(0, left), min(_WIDTH - 1, right)
        top, bottom = max(0, top), min(_HEIGHT - 1, bottom)
        if left > right or top > bottom:
            return
        ink = bytes(color) * (right - left + 1)
        for y in range(top, bottom + 1):
            start = 3 * (y * _WIDTH + left)
            self.pixels[start:start + len(ink)] = ink

    def line(self, x0, y0, x1, y1, color, width=1):
        dx, dy = x1 - x0, y1 - y0
        steps = max(abs(dx), abs(dy), 1)
        for step in range(steps + 1):
            x, y = round(x0 + dx * step / steps), round(y0 + dy * step / steps)
            self.rectangle(x, y, x + width - 1, y + width - 1, color)

    def chart(self, description):
        stride = 3 * _WIDTH
        rows = b"".join(b"\0" + self.pixels[i:i + stride] for i in range(0, len(self.pixels), stride))
        size = struct.pack(">IIBBBBB", _WIDTH, _HEIGHT, 8, 2, 0, 0, 0)
        png = b"\x89PNG\r\n\x1a\n" + _chunk(b"IHDR", size) + _chunk(b"IDAT", zlib.compress(rows, 4)) + _chunk(b"IEND", b"")
        return Chart(description, png)


def _extent(values):
    low, high = min(values), max(values)
    if low != high:
        return low, high
    return (0.0, high) if high > 0 else ((low, 0.0) if low < 0 else (0.0, 1.0))


def _unit(value, low, high):
    # Dividing before subtracting also handles an extent spanning ±1e308.
    scale = max(abs(low), abs(high))
    return (value / scale - low / scale) / (high / scale - low / scale)


def _series(values, x, *, kind, title):
    y = _numbers(values)
    x = list(range(len(y))) if x is None else _numbers(x)
    if len(x) != len(y):
        raise ValueError("x and y must have the same length.")
    xlo, xhi = _extent(x)
    ylo, yhi = _extent(y + ([0.0] if kind == "bar" else []))
    canvas = _Canvas()
    bottom = _HEIGHT - _PAD
    canvas.line(_PAD, _PAD, _PAD, bottom, _INK)
    canvas.line(_PAD, bottom, _WIDTH - _PAD, bottom, _INK)
    if kind == "bar":
        spacing = (_WIDTH - 2 * _PAD) / len(y)
        baseline = bottom - round(_unit(0, ylo, yhi) * (_HEIGHT - 2 * _PAD))
        for index, value in enumerate(y):
            left = _PAD + round(index * spacing) + 1
            right = _PAD + round((index + 1) * spacing) - 1
            top = bottom - round(_unit(value, ylo, yhi) * (_HEIGHT - 2 * _PAD))
            canvas.rectangle(left, min(top, baseline), max(left, right), max(top, baseline), _BLUE)
    else:
        points = [(_PAD + round(_unit(a, xlo, xhi) * (_WIDTH - 2 * _PAD)),
                   bottom - round(_unit(b, ylo, yhi) * (_HEIGHT - 2 * _PAD))) for a, b in zip(x, y)]
        if kind == "line":
            for first, second in zip(points, points[1:]):
                canvas.line(*first, *second, _BLUE, width=2)
        if kind == "scatter" or len(points) == 1:
            for a, b in points:
                canvas.rectangle(a - 2, b - 2, a + 2, b + 2, _BLUE)
    return canvas.chart(f"{title} · {len(y)} values · x {xlo:g} to {xhi:g} · y {ylo:g} to {yhi:g}")


def line(y, *, x=None, title="Line chart"):
    return _series(y, x, kind="line", title=title)


def scatter(x, y, *, title="Scatter plot"):
    return _series(y, x, kind="scatter", title=title)


def bar(values, *, title="Bar chart"):
    return _series(values, None, kind="bar", title=title)


def histogram(values, *, bins=12):
    if not isinstance(bins, int) or not 1 <= bins <= 100:
        raise ValueError("Use 1 to 100 bins.")
    values = _numbers(values)
    low, high = _extent(values)
    counts = [0] * bins
    for value in values:
        counts[min(bins - 1, int(_unit(value, low, high) * bins))] += 1
    return bar(counts, title=f"Histogram over {low:g} to {high:g}")


def loss_curve(losses):
    return line(losses, title="Loss by epoch")


def confusion_matrix(matrix):
    rows = [_numbers(row) for row in islice(matrix, 33)]
    if not 1 <= len(rows) <= 32 or any(len(row) != len(rows) or min(row) < 0 for row in rows):
        raise ValueError("Use a square matrix of nonnegative counts with 1 to 32 classes.")
    peak = max(map(max, rows)) or 1
    canvas = _Canvas()
    size = min(_WIDTH, _HEIGHT) - 2 * _PAD
    left = (_WIDTH - size) // 2
    for actual, row in enumerate(rows):
        for predicted, value in enumerate(row):
            strength = value / peak
            color = tuple(round(248 + (channel - 248) * strength) for channel in _BLUE)
            n = len(rows)
            canvas.rectangle(left + predicted * size // n, _PAD + actual * size // n,
                             left + (predicted + 1) * size // n - 1, _PAD + (actual + 1) * size // n - 1, color)
    return canvas.chart(f"Confusion matrix · {len(rows)} classes · actual down, predicted across · maximum {peak:g}")


def array_view(array):
    """A bounded summary of an object exposing shape and dtype, such as a NumPy array."""
    shape = tuple(array.shape)
    sample = list(islice(array.flat, 12)) if hasattr(array, "flat") else []
    return f"Shape {shape}, dtype {array.dtype}\nFirst values: {sample}" if sample else f"Shape {shape}, dtype {array.dtype}"
