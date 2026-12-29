"""Conservative geometric candidates for IEC resistor network diagrams."""
import math

import numpy as np
from scipy import ndimage as ndi


def _supported(ink):
    return (ink.ndim == 2 and ink.dtype == np.bool_ and ink.size <= 4_000_000
            and 60 <= ink.shape[0] <= 4096 and 120 <= ink.shape[1] <= 4096)


def horizontal_boxes(ink: np.ndarray) -> list[tuple[int, int, int, int]]:
    """Closed rectangles in scan order, inclusive left/top/right/bottom."""
    if not _supported(ink):
        return []
    h, w = ink.shape
    # The start and end indices of each run are paired within the padded row.
    rows = np.pad(ink, ((0, 0), (1, 1)))
    runs = (rows[:, 1:] != rows[:, :-1]).ravel()
    if np.count_nonzero(runs) > 300_000:
        return []
    starts, stops = np.flatnonzero(runs).reshape(-1, 2).T
    widths = stops - starts
    valid = (widths >= 24) & (widths <= w // 2)
    if np.count_nonzero(valid) > 4096:
        return []
    boxes = []
    for start, width in zip(starts[valid].tolist(), widths[valid].tolist()):
        top, left = divmod(start, w + 1)
        right = left + width - 1
        if (top < 2 or top >= h - 10 or right >= w - 6 or left < 6
                or ink[top - 1, left + width // 2]):
            continue
        sides = ink[top:, left] & ink[top:, right]
        height = int(np.argmax(~sides)) if not sides.all() else h - top
        bottom = top + height - 1
        if (max(9, width * .14) <= height <= width * .6
                and ink[bottom, left:right + 1].all()):
            boxes.append((left, top, right, bottom))
            if len(boxes) > 128:
                return []
    return boxes


def _rows(boxes, edges, names, width):
    row, last, out = 0, -math.inf, []
    for (x, y, size), (left, right) in zip(boxes, edges):
        if y - last > size / 2:
            row += 1
            last = y
        out.append([row, int(100 * x / width + .5), names[left], names[right]])
    return sorted(out, key=lambda item: item[:2])


def _horizontal(ink):
    wires = ink.copy()
    boxes, contacts = [], []
    for left, top, right, bottom in horizontal_boxes(ink):
        mid = (top + bottom) // 2
        # Reject labelled boxes, duplicates and leads disconnected at the pin.
        margin = (right - left + 1) // 5 + 1
        if (not wires[mid, left - 5:left + 1].all()
                or not wires[mid, right:right + 6].all()
                or ink[mid, left + margin:right - margin + 1].any()):
            continue
        boxes.append(((left + right) / 2, mid, bottom - top + 1))
        contacts.append((mid, left - 4, right + 4))
        wires[top:bottom + 1, left:right + 1] = False
    if not 4 <= len(boxes) <= 16 or any(abs(h / boxes[0][2] - 1) > .28 for _, _, h in boxes):
        return []
    labels, _ = ndi.label(wires)
    border = set(labels[[0, -1]].ravel()) | set(labels[:, [0, -1]].ravel()) | {0}
    edges = [(labels[y, a], labels[y, b]) for y, a, b in contacts]
    starts, ends = map(set, zip(*edges))
    if (border & (starts | ends) or len(starts - ends) != 1 or len(ends - starts) != 1):
        return []
    # Only a single left-to-right graph with no shorted edge or isolated cycle.
    pending = edges
    while pending:
        incoming = {b for a, b in pending}
        rest = [(a, b) for a, b in pending if a in incoming]
        if len(rest) == len(pending):
            return []
        pending = rest
    names = {}
    for pair in edges:
        for node in pair:
            names.setdefault(node, f"J{len(names) + 2}")
    names[next(iter(starts - ends))] = "P"
    names[next(iter(ends - starts))] = "N"
    return _rows(boxes, edges, names, ink.shape[1])


def _bounds(labels, region, node):
    rows, cols = region
    y, x = np.nonzero(labels[region] == node)
    x += cols.start
    y += rows.start
    u, v = x + y, x - y
    return int(u.min()), int(u.max()), int(v.min()), int(v.max()), len(x)


def _diagonal(ink):
    h, w = ink.shape
    # White holes in diagonal rectangles become upright in u=x+y, v=x-y.
    holes, count = ndi.label(~ink)
    if not 4 <= count <= 12_000:
        return []
    boxes = []
    budget = ink.size * 2
    for index, region in enumerate(ndi.find_objects(holes), 1):
        ys, xs = region
        if not ys.start or not xs.start or ys.stop == h or xs.stop == w:
            continue
        dx, dy = xs.stop - xs.start, ys.stop - ys.start
        if min(dx, dy) < 12:
            continue
        budget -= dx * dy
        if budget < 0:
            return []
        u0, u1, v0, v1, area = _bounds(holes, region, index)
        du, dv = u1 - u0 + 1, v1 - v0 + 1
        short, long = sorted((du, dv))
        if short < 10 or not 2 * short <= long <= 7 * short or area * 2 < .88 * du * dv:
            continue
        u, v = (u0 + u1) / 2, (v0 + v1) / 2
        boxes.append(((u + v) / 2, (u - v) / 2, short, long, du > dv))
        if len(boxes) > 16:
            return []
    if len(boxes) < 4 or any(abs(b[i] / boxes[0][i] - 1) > .25 for b in boxes for i in (2, 3)):
        return []

    # Remove only the resistor outlines, then identify each continuous wire.
    wires = ink.copy()
    for x, y, short, long, falling in boxes:
        margin = short * .22
        radius = math.ceil((long + short) / 4 + margin)
        ys = slice(max(0, int(y) - radius), min(h, int(y) + radius + 1))
        xs = slice(max(0, int(x) - radius), min(w, int(x) + radius + 1))
        yy, xx = np.ogrid[ys, xs]
        dx, dy = xx - x, (yy - y) * (1 if falling else -1)
        wires[ys, xs][(abs(dx + dy) <= long / 2 + margin)
                      & (abs(dx - dy) <= short / 2 + margin)] = False
    labels, count = ndi.label(wires, np.ones((3, 3), bool))
    if count > 12_000:
        return []
    regions = ndi.find_objects(labels)
    contacts, edges = {}, []
    for x, y, short, long, falling in boxes:
        pair = []
        for sign in (-1, 1):
            offset = sign * (long / 4 + short * .19)
            i, j = int(x + offset + .5), int(y + (offset if falling else -offset) + .5)
            if not (2 <= i < w - 2 and 2 <= j < h - 2):
                return []
            nodes = set(labels[j - 1:j + 2, i - 1:i + 2].ravel()) - {0}
            if len(nodes) != 1 or pair and pair[0] in nodes:
                return []
            node = nodes.pop()
            pair.append(node)
            contacts.setdefault(node, []).append((i + j, i - j, short))
        edges.append(pair)

    # A loop has two pins per joint. Only terminals have a third, outward lead.
    terminals = []
    neighbors = {n: set() for n in contacts}
    for a, b in edges:
        neighbors[a].add(b)
        neighbors[b].add(a)
    for node, pins in contacts.items():
        ys, xs = regions[node - 1]
        if len(pins) != 2 or not ys.start or not xs.start or ys.stop == h or xs.stop == w:
            return []
        u0, u1, v0, v1, _ = _bounds(labels, (ys, xs), node)
        (a, b, size), (c, d, _) = pins
        extra = max(min(a, c) - u0, u1 - max(a, c), min(b, d) - v0, v1 - max(b, d))
        if extra > size:
            terminals.append((u0 + v0, node))
        elif extra > .4 * size:
            return []
    if len(terminals) != 2 or terminals[0][0] == terminals[1][0]:
        return []
    (_, left), (_, right) = sorted(terminals)
    seen, todo = set(), [left]
    while todo:
        node = todo.pop()
        seen.add(node)
        todo.extend(neighbors[node] - seen)
    if len(seen) != len(contacts):
        return []
    names = {n: f"J{i}" for i, n in enumerate(contacts)}
    names[left], names[right] = "P", "N"
    order = sorted(range(len(boxes)), key=lambda i: boxes[i][1])
    return _rows([boxes[i][:3] for i in order], [edges[i] for i in order], names, w)


def trace_wires(ink: np.ndarray) -> list:
    """Return [row, percent_x, first_pin, second_pin] candidates, or [] if ambiguous."""
    if not _supported(ink):
        return []
    return _horizontal(ink) or _diagonal(ink)
