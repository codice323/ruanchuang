from io import BytesIO
import json

import numpy as np
from PIL import Image

from app.image_geometry import _extract

from app.wire_geometry import horizontal_boxes, trace_wires


def _parallel():
    ink = np.zeros((120, 240), dtype=bool)
    ink[25:96, [20, 220]] = True
    for y in (25, 95):
        ink[y, 20:221] = True
        for x in (60, 180):
            ink[y, x-18:x+19] = False
            ink[[y-6, y+6], x-19:x+20] = True
            ink[y-6:y+7, [x-19, x+19]] = True
    return ink


def test_horizontal_nodes_and_no_mutation():
    ink = _parallel()
    assert horizontal_boxes(ink)[0] == (41, 19, 79, 31)
    assert trace_wires(ink) == [
        [1, 25, "P", "J3"], [1, 75, "J3", "N"],
        [2, 25, "P", "J5"], [2, 75, "J5", "N"]]
    assert np.array_equal(ink, _parallel())


def test_mobile_jpeg_provides_evidence_without_extra_form_fields():
    ink = _parallel()
    data = BytesIO()
    Image.fromarray((~ink).astype(np.uint8) * 255).save(data, format="JPEG", quality=85)
    hint = _extract(data.getvalue())
    assert json.loads(hint.partition("\n视觉端点=")[2]) == trace_wires(ink)


def test_short_cropped_or_broken_lead_is_ambiguous():
    ink = _parallel()
    ink[25, 41:80] = True
    assert trace_wires(ink) == []
    ink = _parallel()
    ink[25, :20] = True
    assert trace_wires(ink) == []
    ink = _parallel()
    ink[25, 37] = False
    assert trace_wires(ink) == []


def _diamond():
    y, x = np.ogrid[:200, :200]
    ink = abs(x - 100) + abs(y - 100) == 70
    for cx in (65, 135):
        for cy in (65, 135):
            dx, dy = x - cx, (y - cy) * (-1 if cx == cy else 1)
            u, v = abs(dx + dy), abs(dx - dy)
            ink[(u < 22) & (v < 8)] = False
            ink |= ((u == 22) & (v <= 8)) | ((v == 8) & (u <= 22))
    ink[100, 3:31] = True
    ink[3:31, 100] = True
    return ink


def test_diagonal_needs_two_external_leads():
    ink = _diamond()
    assert trace_wires(ink) == [
        [1, 33, "P", "N"], [1, 68, "N", "J2"],
        [2, 33, "P", "J3"], [2, 68, "J3", "J2"]]
    assert np.array_equal(ink, _diamond())
    ink[100, 170:195] = True
    assert trace_wires(ink) == []


def test_non_diagram_and_oversize_inputs():
    assert trace_wires(np.zeros((100, 100), dtype=bool)) == []
    assert trace_wires(np.ones((100, 200), dtype=bool)) == []
    assert trace_wires(np.broadcast_to(False, (4000, 4000))) == []
    assert trace_wires(np.zeros((100, 200, 3), dtype=bool)) == []
