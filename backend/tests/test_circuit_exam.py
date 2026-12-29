from copy import deepcopy

import pytest

from app.circuit import circuit_metrics, expand_network
from app.circuit_exam import exam_circuit_guidance, exam_circuit_metrics, expand_exam_network
from app.presets import get_preset_scenes


@pytest.fixture
def scene():
    return get_preset_scenes()["circuit"].model_copy(deep=True)


def test_plain_network_unchanged(scene):
    raw = {"voltage_v": 12, "switch_closed": None, "stages_ohm": [[2], [3, 6]]}
    baseline = scene.model_copy(deep=True)
    expand_network(baseline, raw)
    expand_exam_network(scene, raw)
    assert scene == baseline
    assert not exam_circuit_guidance(scene, circuit_metrics(scene))


@pytest.mark.parametrize("tree,current,expected", [
    ({"parallel": [70, {"series": [50, 30, 60]}]}, 1.5, 70),
    ({"series": [6, {"parallel": [5, 20]}]}, 0.25, 2.5),
])
def test_infer_working_voltage(scene, tree, current, expected):
    raw = {"total_current_a": current, "switch_closed": None, "topology": tree}
    original = deepcopy(raw)
    expand_exam_network(scene, raw)
    assert raw == original
    solved = circuit_metrics(scene)
    assert solved["total_voltage_v"] == pytest.approx(expected)
    assert solved["total_current_a"] == pytest.approx(current)
    assert scene.exam["derived_voltage_v"] == pytest.approx(expected)
    assert "反算" in exam_circuit_guidance(scene, solved)


def test_known_current_with_explicit_voltage(scene):
    raw = {"total_current_a": 2, "voltage_v": 12, "switch_closed": True, "stages_ohm": [[2], [4]]}
    expand_exam_network(scene, raw)
    assert scene.exam == {"total_current_a": 2}
    with pytest.raises(ValueError):
        expand_exam_network(scene, {**raw, "voltage_v": 6})


def test_meter_only_counts_selected_branches_and_live_telemetry(scene):
    raw = {"voltage_v": 12, "switch_closed": True,
           "topology": {"parallel": [{"series": [12, 8]}, {"parallel": [16, 4]}]},
           "ammeter_ohms": [16, 4]}
    expand_exam_network(scene, raw)
    solved = circuit_metrics(scene)
    assert solved["total_current_a"] == pytest.approx(4.35)
    assert scene.exam["ammeter_indices"] == [3, 4]
    assert scene.exam["ammeter_current_a"] == pytest.approx(3.75)
    assert "3.75 A" in exam_circuit_guidance(scene, solved)
    off = circuit_metrics(scene, {"switch_closed": False})
    assert exam_circuit_metrics(scene, off)["ammeter_current_a"] == 0
    updated = circuit_metrics(scene, {"resistors": {"R3": {"ohms": 8}}})
    assert exam_circuit_metrics(scene, updated)["ammeter_current_a"] == pytest.approx(4.5)


def test_both_current_and_ammeter(scene):
    raw = {"total_current_a": 2, "switch_closed": None, "stages_ohm": [[6, 3]], "ammeter_ohms": [6]}
    expand_exam_network(scene, raw)
    assert scene.exam["derived_voltage_v"] == pytest.approx(4)
    assert scene.exam["ammeter_current_a"] == pytest.approx(2/3)


@pytest.mark.parametrize("overrides", [
    {"total_current_a": False}, {"total_current_a": 0}, {"total_current_a": 500},
    {"total_current_a": -2}, {"total_current_a": float("nan")}, {"total_current_a": None},
    {"total_current_a": 2, "switch_closed": False},
])
def test_invalid_current_does_not_publish_probe(scene, overrides):
    baseline = scene.model_copy(deep=True)
    with pytest.raises(ValueError):
        expand_exam_network(scene, {"switch_closed": True, "stages_ohm": [[4, 5]], **overrides})
    assert scene == baseline


@pytest.mark.parametrize("meter", [[2], [7], [4, 4], [4, 9], [], [False], None, 4, ["4"]])
def test_ambiguous_or_double_counted_meter_rejected(scene, meter):
    raw = {"voltage_v": 8, "switch_closed": None, "stages_ohm": [[2, 4], [2, 9]], "ammeter_ohms": meter}
    with pytest.raises(ValueError):
        expand_exam_network(scene, raw)


def test_series_ancestor_rejects_double_counting(scene):
    with pytest.raises(ValueError, match="串联"):
        expand_exam_network(scene, {"voltage_v": 10, "switch_closed": None, "ammeter_ohms": [7, 3],
            "topology": {"series": [{"parallel": [7, 11]}, {"parallel": [3, 9]}]}})
