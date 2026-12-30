"""Locate resistor branches reaching a single vertical circled A in a diagram."""
from math import ceil, floor
from typing import NamedTuple

import numpy as np
from scipy import ndimage as ndi

from app.wire_geometry import horizontal_boxes


class _Resistor(NamedTuple):
    left: int
    top: int
    right: int
    bottom: int
    leads: tuple[tuple[int, int], tuple[int, int]]

    @property
    def height(self):
        return self.bottom - self.top + 1


def _resistors(ink):
    boxes = []
    for left, top, right, bottom in horizontal_boxes(ink):
        if any(b.left <= right and b.right >= left and b.bottom >= top for b in boxes):
            continue
        # Printed resistor labels can obscure the middle of the box. Look
        # for both leads just outside the two vertical sides instead.
        mid = (top + bottom) // 2
        offset = .16 * (bottom - top + 1)
        start, stop = mid - ceil(offset), mid + floor(offset) + 1
        leads = []
        for col in (left - 4, right + 4):
            rows = np.flatnonzero(ink[start:stop, col])
            if not rows.size or rows[-1] - rows[0] + 1 != rows.size:
                break
            leads.append((start + int(rows[0]), col))
        if len(leads) == 2:
            box = _Resistor(left, top, right, bottom, tuple(leads))
            if len(boxes) >= 16 or (boxes and abs(box.height / boxes[0].height - 1) > .30):
                return []
            boxes.append(box)
    return boxes


def _components(ink):
    labels, count = ndi.label(ink)  # Four-connected wires only.
    if count > 20_000:
        return None, []
    return labels, ndi.find_objects(labels, max_label=count)


def _meter(ink, height):
    h, w = ink.shape
    _, components = _components(ink)
    found = None
    checked = 0
    for ys, xs in components:
        t, b, l, r = ys.start, ys.stop - 1, xs.start, xs.stop - 1
        dh, dw = b - t, r - l
        if not (.18 * height <= dh <= .8 * height and .52 * dh <= dw <= 1.25 * dh):
            continue
        # A has a narrow apex, a crossbar and two separate feet.
        cx, cy = (l + r) / 2, (t + b) / 2
        col, row = floor(cx + .5), floor(cy + .5)
        apex = floor(t + .1 * dh + .5)
        if (not ink[apex, col] or ink[floor(b - .08 * dh + .5), col]
                or ink[apex, xs].sum() > .55 * dw):
            continue
        bar = ink[t + ceil(.45 * dh):t + ceil(.85 * dh), xs]
        if not (bar.sum(axis=1) > .6 * dw).any():
            continue
        checked += 1
        if checked > 128:
            return None
        left, right = l - 2, r + 2
        while left > 0 and cx - left < 3 * dh and not ink[row, left]:
            left -= 1
        while right < w - 1 and right - cx < 3 * dh and not ink[row, right]:
            right += 1
        x, radius = (left + right) / 2, (right - left) / 2 + 1
        if (not 1.25 * dh <= radius <= 2.9 * dh or abs(x - cx) > .12 * radius
                or not 1.5 * radius <= cy <= h - 1.5 * radius
                or left < .2 * radius or right > w - .2 * radius):
            continue
        # Require ink in at least 38 of 40 directions around the letter.
        angles = np.arange(40)[:, None] * np.pi / 20
        distances = .88 * radius + np.arange(floor(.24 * radius) + 1)
        xx = np.floor(x + np.cos(angles) * distances + .5).astype(int)
        yy = np.floor(cy + np.sin(angles) * distances + .5).astype(int)
        if xx.min() < 0 or xx.max() >= w or yy.min() < 0 or yy.max() >= h:
            continue
        if ink[yy, xx].any(axis=1).sum() >= 38:
            if found is not None:
                return None
            found = (x, cy, radius)
    return found


def meter_positions(ink: np.ndarray) -> list:
    """Return [one-based row, horizontal centre in percent] pairs, or [] if ambiguous."""
    boxes = _resistors(ink)
    if len(boxes) < 2:
        return []
    meter = _meter(ink, boxes[0].height)
    if not meter:
        return []
    x, y, radius = meter
    on_right = all(b.right < x - radius for b in boxes)
    if not on_right and not all(b.left > x + radius for b in boxes):
        return []

    # Cut out every component, then trace the two leads separately.
    wires = ink.copy()
    for b in boxes:
        wires[b.top:b.bottom + 1, b.left:b.right + 1] = False
    gap = 1.1 * radius
    wires[max(0, floor(y - gap)):floor(y + gap) + 1,
          max(0, floor(x - gap)):ceil(x + gap)] = False
    labels, parts = _components(wires)
    if labels is None:
        return []
    branches = []
    col, margin = floor(x + .5), ceil(.08 * radius)
    for sign in (-1, 1):
        row = floor(y + sign * 1.2 * radius + .5)
        ids = np.unique(labels[row, col - margin:col + margin + 1])
        ids = ids[ids != 0]
        if ids.size != 1:
            return []
        lead = int(ids[0])
        span = parts[lead - 1][1]
        outward = span.stop - 1 - x if on_right else x - span.start
        if outward <= radius:
            branches.append(lead)
    if len(branches) != 1:
        return []

    row, previous = 0, -np.inf
    result = []
    for b in boxes:
        mid = (b.top + b.bottom) // 2
        if mid - previous > .5 * b.height:
            row += 1
            previous = mid
        near, far = b.leads[::-1] if on_right else b.leads
        if labels[far] == branches[0]:
            return []
        if labels[near] == branches[0]:
            position = [row, floor(50 * (b.left + b.right) / ink.shape[1] + .5)]
            if position in result:
                return []
            result.append(position)
    return result
