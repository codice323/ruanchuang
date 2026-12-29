"""Synthetic micrometer masks. No model, local image or OCR dependency."""
import numpy as np

from app.scale_geometry import dial_geometry


def _dials(count=2):
    ink = np.zeros((100, 110 * count), dtype=bool)
    for i in range(count):
        x = 24 + 110 * i
        ink[10:91, x] = True
        ink[48 + i, x - 17:x] = True
        for n in range(16):
            y = 11 + 5 * n
            if n % 5 == 2:
                ink[y, x + 1:x + 16] = True
                size = (4, 5, 7)[n // 5]
                ink[y - 1:y + 2, x + 18:x + 18 + size] = True
            else:
                ink[y, x + 1:x + 9] = True
    return ink


def test_dial_geometry_uses_common_minor_divisions_and_each_datum():
    ink = _dials()
    ink.flags.writeable = False
    assert dial_geometry(ink) == (
        [[11, -5.4, -.4, 4.6], [61, -5.6, -.6, 4.4]],
        [[4, 5, 7], [4, 5, 7]],
    )


def test_dial_geometry_rejects_missing_or_extra_scales():
    for count in (0, 1, 3):
        assert dial_geometry(_dials(count)) == ([], [])


def test_dial_geometry_rejects_duplicate_datum_or_irregular_graduations():
    ink = _dials()
    ink[52, 6:24] = True
    assert dial_geometry(ink) == ([], [])
    ink = _dials()
    ink[26, 25:35] = False
    assert dial_geometry(ink) == ([], [])
    ink = _dials()
    ink[46, 33:40] = False
    assert dial_geometry(ink) == ([], [])


def test_dial_geometry_skips_noise_and_excessive_candidates():
    assert dial_geometry(np.zeros((120, 80), dtype=bool)) == ([], [])
    assert dial_geometry(np.ones((80, 521), dtype=bool)) == ([], [])
    assert dial_geometry(np.zeros((70, 90, 3), dtype=bool)) == ([], [])
