"""Read paired micrometer graduations from a thresholded, upright problem photo.

Geometry only. The model identifies the instrument, the numbers printed next
to each major graduation and the main scale. No measurement is guessed here.
"""
from decimal import Decimal, ROUND_HALF_UP

import numpy as np


def _vertical_lines(ink):
    """Enumerate continuous black columns, keeping temporary arrays bounded."""
    height, width = ink.shape
    minimum = max(45, .035 * height)
    for left in range(2, width - 4, 128):
        block = ink[:, left:min(left + 128, width - 4)].T
        padded = np.pad(block, ((0, 0), (1, 1)))
        edges = np.flatnonzero(padded[:, 1:] != padded[:, :-1]).reshape(-1, 2)
        for start, end in edges[edges[:, 1] - edges[:, 0] >= minimum]:
            column, top = divmod(int(start), height + 1)
            yield left + column, top, int(end - start)


def _strokes(side, top, span):
    """Each row starts at the edge of the scale and extends outwards."""
    lengths = np.logical_not(side)
    # A white sentinel handles all-black rows and crops near the image edges.
    widths = np.pad(lengths, ((0, 0), (0, 1)), constant_values=True).argmax(axis=1)
    mask = np.pad(widths >= span, 1)
    runs = np.flatnonzero(mask[1:] != mask[:-1]).reshape(-1, 2)
    return [(top + (int(a + b) - 1) / 2, int(widths[a:b].max()))
            for a, b in runs if b - a - 1 < .05 * len(side)]


def _graduations(ticks):
    if not 12 <= len(ticks) <= 38:
        return None
    gaps = sorted(b[0] - a[0] for a, b in zip(ticks, ticks[1:]))
    spacing = gaps[len(gaps) // 2]
    if spacing < 3 or any(abs(gap - spacing) > .26 * spacing for gap in gaps):
        return None
    typical = sorted(size for _, size in ticks)[len(ticks) // 2]
    major = [(y, size) for y, size in ticks if size >= 1.34 * typical]
    if not 2 <= len(major) <= 9:
        return None
    pitch = (major[-1][0] - major[0][0]) / (len(major) - 1) / 5
    if abs(pitch - spacing) > .12 * spacing:
        return None
    if any(abs(b[0] - a[0] - 5 * pitch) > pitch * .22 for a, b in zip(major, major[1:])):
        return None
    return major, pitch


def _label_width(ink, right, y, pitch):
    """Horizontal span of the printed number next to the long tick."""
    center, radius = int(y + .5), int(pitch)
    window = ink[max(0, center - radius):center + radius + 1, right + 1:right + 1 + int(4 * pitch)]
    cols = np.flatnonzero(window.any(axis=0))
    return int(cols[-1] - cols[0] + 1) if cols.size else 0


def dial_geometry(ink: np.ndarray) -> tuple[list[list], list[list[int]]]:
    """Return two [x_percent, *signed_offsets] rows and label widths, or no pair.

    The caller supplies a 2-D boolean mask (True for black). Skip oversized,
    densely ruled or ambiguous images rather than inferring a missing scale.
    Offsets are measured in minor divisions, positive below the datum.
    """
    if (not isinstance(ink, np.ndarray) or ink.ndim != 2 or ink.dtype != np.bool_
            or ink.size > 6_000_000 or max(ink.shape) > 4096 or min(ink.shape) < 12):
        return [], []
    width = ink.shape[1]
    marks, widths = [], []
    previous = None
    remaining = 12_000_000
    for index, (x, top, length) in enumerate(_vertical_lines(ink)):
        reach = int(.28 * length)
        remaining -= 2 * reach * length
        if index >= 512 or remaining < 0:
            return [], []
        span = max(3, int(.055 * length))
        strip = ink[top:top + length]
        pair = _graduations(_strokes(strip[:, x + 1:x + 1 + reach], top, span))
        if pair is None:
            continue
        major, pitch = pair
        refs = _strokes(strip[:, max(0, x - reach):x][:, ::-1], top, span)
        mid = [y for y, _ in refs if abs(y - top - length / 2) < .23 * length]
        if len(mid) != 1:
            continue
        datum = mid[0]
        if previous and x - previous[0] < span:
            # Adjacent columns of a thick stroke must not count as another dial.
            if abs(datum - previous[1]) < pitch:
                continue
            return [], []
        if len(marks) == 2:
            return [], []
        previous = x, datum
        offsets = [float(Decimal((y - datum) / pitch).quantize(Decimal('.1'), rounding=ROUND_HALF_UP))
                   for y, _ in major]
        marks.append([int(100 * x / width + .5), *offsets])
        widths.append([_label_width(ink, x + size, y, pitch) for y, size in major])
    return (marks, widths) if len(marks) == 2 else ([], [])
