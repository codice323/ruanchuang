"""New numerical examples for the mechanics and circuit measurement path."""
import asyncio
import json
from types import SimpleNamespace
from unittest.mock import AsyncMock

import pytest

from app.circuit import check_network_description, circuit_metrics, expand_network
from app.measurements import expand_mechanics
from app.presets import get_preset_scenes
from app.validator import compute_theoretical_metrics, validate_and_repair_scene
from app.vlm_service import analyze_physics_problem


def answer(data):
    msg = SimpleNamespace(content=json.dumps(data, ensure_ascii=False))
    return SimpleNamespace(choices=[SimpleNamespace(message=msg)])


def analyze(*responses):
    fn = AsyncMock(side_effect=[answer(x) for x in responses])
    model = SimpleNamespace(chat=SimpleNamespace(completions=SimpleNamespace(create=fn)))
    return asyncio.run(analyze_physics_problem(image_bytes=b"sample", client=model))


@pytest.mark.parametrize("text", ["向右拉开7°", "θ = 7°", "初始偏角为7度"])
def test_release_geometry(text):
    data = get_preset_scenes()["pendulum"].model_dump(mode="json")
    data["observed_text"] = f"单摆，摆长2.5m，{text}"
    scene = analyze(data)
    assert compute_theoretical_metrics(scene)["initial_angle_deg"] == 7


def test_angle_in_summary():
    data = get_preset_scenes()["pendulum"].model_dump(mode="json")
    data.update(problem_summary="摆球释放时偏角为6°", observed_text="单摆摆长2.5m")
    assert compute_theoretical_metrics(analyze(data))["initial_angle_deg"] == 6


@pytest.mark.parametrize("groups,eq", [([[8],[12]],20), ([[8,12]],4.8), ([[7],[8,12]],11.8),
                                       ([[6,6],[8,8]],7)])
def test_banks(groups,eq):
    scene = get_preset_scenes()["circuit"]
    expand_network(scene, dict(voltage_v=18, stages_ohm=groups, switch_closed=True))
    metrics = circuit_metrics(validate_and_repair_scene(scene))
    assert metrics["equivalent_resistance_ohm"] == pytest.approx(eq)
    assert metrics["total_current_a"] == pytest.approx(18/eq)
    assert circuit_metrics(scene, {"switch_closed":False})["total_current_a"] == 0


def test_disagreeing_topology_retries():
    data = dict(scene_id="x", category="circuit", title="电阻", problem_summary="电阻并联")
    wrong = dict(data,network=dict(voltage_v=16,stages_ohm=[[4],[4]],switch_closed=None))
    correct = dict(data,network=dict(voltage_v=16,stages_ohm=[[4,4]],switch_closed=None))
    scene = analyze(wrong, correct)
    assert any("自愈" in line for line in scene.validation_notes)
    assert circuit_metrics(scene)["total_current_a"] == pytest.approx(8)
    with pytest.raises(ValueError):
        check_network_description(scene, "纯串联")


def test_partial_parallel_with_floating_branch():
    scene = get_preset_scenes()["circuit"]
    scene.circuit_netlist = ("v 0 0 1 0 0 0 40 16\nr 0 0 1 0 0 4\n"
                             "r 0 0 1 0 0 8\nr 0 0 2 0 0 16")
    assert circuit_metrics(scene)["r3_voltage_v"] == 0
    with pytest.raises(ValueError, match="并联"):
        check_network_description(scene, "三个电阻并联")


@pytest.mark.parametrize("cat,values,key,expected", [
 ("pendulum",dict(length_m=.8,angle_deg=-6),"initial_angle_deg",-6),
 ("collision",dict(left_kg=2,right_kg=2,left_vx=1,right_vx=-3,restitution=1),"theoretical_v1_after_ms",-3),
 ("inclined_plane",dict(angle_deg=30,mass_kg=10,friction=0),"sliding_accel_ms2",4.9),
 ("pulley",dict(left_kg=4,right_kg=4),"theoretical_tension_n",39.2)])
def test_measurements(cat,values,key,expected):
    scene=get_preset_scenes()[cat]
    expand_mechanics(scene, values)
    scene=validate_and_repair_scene(scene)
    assert compute_theoretical_metrics(scene)[key] == pytest.approx(expected)
    assert all(c.min_value <= c.current_value <= c.max_value for c in scene.controls)
