"""Self-contained binary diagrams. No OCR, image files or network required."""
import numpy as np
import pytest

from app.meter_geometry import meter_positions


def _meter(ink, x, y):
    yy, xx = np.ogrid[:ink.shape[0], :ink.shape[1]]
    ink |= np.abs(np.hypot(xx - x, yy - y) - 18) <= 1
    for i, k in enumerate((1, 1, 2, 2, 2, 3, 3, 3, 4, 4, 4)):
        ink[y - 5 + i, x - k:x - k + 2] = True
        ink[y - 5 + i, x + k - 1:x + k + 1] = True
    ink[y + 1, x - 3:x + 4] = True


def _diagram():
    # First branch joins the outside wire. The meter reads the other two.
    ink = np.zeros((190, 240), dtype=bool)
    for y in (26, 110, 150):
        ink[[y - 14, y + 14], 49:110] = True
        ink[y - 14:y + 15, [49, 109]] = True
        ink[y - 5:y + 6, 79] = True  # ink inside the labelled resistor
        ink[y, 18:49] = True
        ink[y + 2, 109:176] = True  # off-centre terminal
    ink[26:151, 18] = True
    ink[28, 175:219] = True
    ink[28:59, 175] = True
    ink[94:153, 175] = True
    _meter(ink, 175, 76)
    return ink


def test_traces_only_inner_branches_and_does_not_mutate_input():
    ink = _diagram()
    ink.setflags(write=False)
    assert meter_positions(ink) == [[2, 33], [3, 33]]
    assert meter_positions(ink[:, ::-1]) == [[2, 67], [3, 67]]
    flipped = ink[::-1].copy()
    flipped[107:120, 170:181] = False
    _meter(flipped, 175, 113)  # keep the letter upright
    assert meter_positions(flipped) == [[1, 33], [2, 33]]


@pytest.mark.parametrize("problem", ["letter", "ring", "second", "broken", "short", "far", "ambiguous"])
def test_rejects_ambiguous_connections(problem):
    ink = _diagram()
    if problem == "letter":
        ink[70:83, 170:181] = False
    elif problem == "ring":
        ink[70:83, 155:160] = False
    elif problem == "second":
        _meter(ink, 79, 67)
    elif problem == "broken":
        ink[98, 175] = False
    elif problem == "short":
        ink[28:113, 218] = True
        ink[112, 175:219] = True
    elif problem == "far":
        ink[130, 18:176] = True
    else:
        ink[107, 111:116] = True
        ink[147, 111:116] = True
    assert meter_positions(ink) == []


def test_rejects_unsupported_input():
    assert meter_positions(np.zeros((40, 40), dtype=bool)) == []
    assert meter_positions(_diagram().astype(np.uint8)) == []
