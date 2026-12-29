import math

import pytest
from fastapi.testclient import TestClient

from app.circuit import circuit_metrics, expand_network, verify_branch_text
from app.conditions import apply_givens
from app.main import app
from app.motion import motion_presets
from app.presets import get_preset_scenes
from app.schemas import ExplainRequest
from app.tutor import local_explanation, walkthrough
from app.validator import validate_and_repair_scene
from app.vlm_service import _numeric_issue


def test_presets_and_sampling_contract():
    with TestClient(app) as c:
        assert len(c.get("/api/v1/presets").json()) == 6
        scenes = c.get("/api/v1/presets?include_extended=true").json()
        assert len(scenes) == 8
        for scene in scenes[-2:]:
            assert c.post("/api/v1/theory", json=scene).is_success
            assert c.post("/api/v1/knowledge-tree", json=scene).is_success
            assert c.post("/api/v1/walkthrough", json=scene).is_success
            assert c.post("/api/v1/trajectory?samples=502", json=scene).status_code == 422
            assert c.post("/api/v1/theory", json={**scene, "motion": None}).status_code == 422
        assert c.post("/api/v1/trajectory", json=scenes[0]).status_code == 422


def test_horizontal_launch_signed_and_time_independent():
    scene = motion_presets()["projectile"]
    scene.motion.direction = "left"
    apply_givens(scene, "高度为45米，初速度为36 km/h，g=10", verify=False)
    validate_and_repair_scene(scene)
    acts = walkthrough(scene)["acts"]
    assert acts[0]["metrics"]["range_m"] == 30
    assert acts[1]["metrics"]["range_m"] == 60
    assert acts[1]["metrics"]["flight_time_s"] == 3
    assert scene.bodies[0].vx == -10
    with TestClient(app) as c:
        data = scene.model_dump()
        points = c.post("/api/v1/trajectory?samples=7", json=data).json()["points"]
        assert len(points) == 7
        assert points[-1]["x_m"] == -30
        assert points[-1]["vy_ms"] == -30
        assert points[-1]["y_m"] == 0
        assert points[3]["y_m"] == 33.75
        data["world"]["gravity"] = 0
        assert c.post("/api/v1/theory", json=data).status_code == 422


@pytest.mark.parametrize("axis", ["vertical", "horizontal"])
def test_spring_energy_and_sign(axis):
    scene = motion_presets()["spring"]
    scene.motion.axis, scene.motion.start = axis, "negative"
    apply_givens(scene, "质量为 125 g，劲度系数 8 N/m，振幅 5 cm", verify=False)
    validate_and_repair_scene(scene)
    assert scene.bodies[0].mass == .125
    acts = walkthrough(scene)["acts"]
    assert acts[0]["metrics"]["period_s"] == pytest.approx(math.pi/4)
    assert acts[1]["metrics"]["period_s"] == pytest.approx(math.pi/4/math.sqrt(2))
    assert acts[1]["scene"].controls[1].current_value == 16
    with TestClient(app) as c:
        points = c.post("/api/v1/trajectory?samples=41", json=scene.model_dump()).json()["points"]
        assert points[0]["restoring_force_n"] == pytest.approx(.4)
        assert points[10]["velocity_ms"] == pytest.approx(.4)
        assert points[20]["displacement_m"] == pytest.approx(.05)
        for point in points:
            assert point["kinetic_j"] + point["potential_j"] == pytest.approx(.01)


@pytest.mark.parametrize("bad", [{}, {"series": [1]}, {"parallel": [1, -2]},
                                {"parallel": [1, 2], "series": [3, 4]}, {"parallel": [10]*17}])
def test_malformed_network(bad):
    with pytest.raises(ValueError):
        expand_network(get_preset_scenes()["circuit"], dict(
            topology=bad, voltage_v=18, switch_closed=None))


def test_nested_network_switch_and_telemetry():
    scene = get_preset_scenes()["circuit"]
    tree = {"parallel": [{"series": [2, {"parallel": [8, 8]}]}, {"series": [3, 3]}]}
    expand_network(scene, dict(voltage_v=18, topology=tree, switch_closed=False))
    assert circuit_metrics(scene)["state"] == "断路"
    m = circuit_metrics(scene, {"switch_closed": True})
    assert m["equivalent_resistance_ohm"] == pytest.approx(3)
    assert m["r2_current_a"] == pytest.approx(1.5)
    assert m["r4_voltage_v"] == pytest.approx(9)
    assert m["total_power_w"] == pytest.approx(108)
    assert "R5" in local_explanation(ExplainRequest(scene=scene, changed_param="闭合开关"), m).explanation
    assert walkthrough(scene)["acts"][1]["metrics"]["total_current_a"] == pytest.approx(6)


@pytest.mark.parametrize("kind,phrase,key", [
    ("spring", "周期为 2.2 s", "period_s"),
    ("projectile", "水平距离为 2.2 m", "range_m"),
    ("circuit", "总功率为 2.2 W", "total_power_w"),
])
def test_mentor_checks(kind, phrase, key):
    assert _numeric_issue(kind, phrase, {key: 3})
    assert not _numeric_issue(kind, phrase, {key: 2.17})


def test_cross_check_series_inside_parallel():
    scene = get_preset_scenes()["circuit"]
    expand_network(scene, dict(voltage_v=20, stages_ohm=[[5, 10], [30]], switch_closed=None))
    text = "两条并联支路。第一条支路中 5 Ω 与 10 Ω 串联，第二条支路为30 Ω。"
    assert verify_branch_text(scene, text)
    assert not verify_branch_text(scene, text)
    metrics = circuit_metrics(scene)
    assert metrics["total_current_a"] == pytest.approx(2)
    assert metrics["connection"] == "((R1(5Ω) + R2(10Ω)) ∥ R3(30Ω))"
    with pytest.raises(ValueError):
        verify_branch_text(scene, text.replace("30", "40"))


def test_mentor_subgroup_resistance_and_vertical_sign():
    assert not _numeric_issue("circuit", "并联等效电阻为 2 Ω", {"equivalent_resistance_ohm": 7})
    assert _numeric_issue("projectile", "v_y = gt ≈ -12 m/s", {})


@pytest.mark.parametrize("text,wrong", [
    ("干路总电流为 2.5 A + 1.5 A = 4 A。", False),
    ("干路总电流为 2.5 A + 1.5 A = 5 A。", True),
    ("干路总电流为 2.5 A。", True),
    ("总电流为4 A，支路电流为2 A。", False),
])
def test_check_result_after_arithmetic(text, wrong):
    assert bool(_numeric_issue("circuit", text, {"total_current_a": 4})) == wrong


def test_mixed_power_requires_equal_currents():
    claim = "各电阻功率与阻值成正比"
    assert _numeric_issue("circuit", claim, {"r1_current_a": 5, "r2_current_a": 2})
    assert not _numeric_issue("circuit", claim, {"r1_current_a": 2, "r2_current_a": 2})
