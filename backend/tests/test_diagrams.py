import asyncio
import json
from types import SimpleNamespace
from unittest.mock import AsyncMock

import pytest
from app.lever import expand_lever
from app.presets import get_preset_scenes
from app.schemas import ExplainRequest
from app.validator import compute_theoretical_metrics, validate_and_repair_scene
from app.vlm_service import analyze_physics_problem, explain_parameter_change


def model(*outputs):
    calls = AsyncMock(side_effect=[
        SimpleNamespace(choices=[SimpleNamespace(message=SimpleNamespace(content=json.dumps(item)))])
        for item in outputs
    ])
    return SimpleNamespace(chat=SimpleNamespace(completions=SimpleNamespace(create=calls)))


def test_lever_from_signed_arms():
    response = {
        "scene_id": "board", "category": "lever", "title": "轻杆", "world": {"gravity": 10},
        "problem_summary": "三砝码绕中点转动",
        "lever_loads": [
            {"label": "甲", "mass_kg": 1, "arm_m": 1.5},
            {"label": "乙", "mass_kg": 3, "arm_m": -1},
            {"label": "丙", "mass_kg": 2, "arm_m": 1},
        ],
    }
    scene = asyncio.run(analyze_physics_problem(client=model(response)))
    assert len(scene.joints) == 4
    assert [c.current_value for c in scene.controls] == [3, 2, 1]
    assert compute_theoretical_metrics(scene)["net_torque_nm"] == -5


@pytest.mark.parametrize("loads", [[], [{"label": "左", "mass_kg": 1}],
                                    [{"label": "右", "mass_kg": -1, "arm_m": 1}]])
def test_no_default_loads(loads):
    with pytest.raises(ValueError):
        expand_lever(get_preset_scenes()["lever"], loads)


def test_pulley_bad_suggestion_is_retried():
    fake = model(
        {"explanation": "加速度可用牛顿第二定律计算。", "next_suggestion": "验证张力与质量差的线性关系。"},
        {"explanation": "加速度取决于质量差与总质量的比值。", "next_suggestion": "将两侧质量调成相等。"},
    )
    request = ExplainRequest(scene=get_preset_scenes()["pulley"], changed_param="改变左侧物块质量")
    answer = asyncio.run(explain_parameter_change(request, client=fake))
    assert "相等" in answer.next_suggestion
    assert fake.chat.completions.create.await_count == 2


def test_pulley_attachment():
    scene = get_preset_scenes()["pulley"]
    scene.joints[0].anchor_a = (0, -.4)
    validate_and_repair_scene(scene)
    body = next(b for b in scene.bodies if b.id == scene.joints[0].body_a)
    assert scene.joints[0].anchor_a == (0, body.height/2)


def test_already_sliding_deceleration_and_angle_slider():
    scene = get_preset_scenes()["inclined_plane"]
    slider = next(c for c in scene.controls if c.property == "angle_deg")
    slider.min_value, slider.max_value = 0, 80
    for b in scene.bodies:
        b.friction = .8
    validate_and_repair_scene(scene)
    assert (slider.min_value, slider.max_value) == (5, 65)
    assert compute_theoretical_metrics(scene)["sliding_accel_ms2"] < 0


def test_invalid_circuit_cannot_count_as_real():
    from diagram_checks import verify

    with pytest.raises(ValueError, match="在线校验"):
        verify("circuit", {"analyze": {}, "sources": {"analyze": "fallback"}})


@pytest.mark.parametrize("closed", [True, False, None])
def test_series_switch_operates_without_a_bypass(closed):
    from app.circuit import expand_series_circuit, circuit_metrics

    scene = get_preset_scenes()["circuit"]
    expand_series_circuit(scene, {"resistors_ohm": [2, 3, 5], "voltage_v": 12, "switch_closed": closed})
    validate_and_repair_scene(scene)
    assert circuit_metrics(scene)["total_current_a"] == pytest.approx(0 if closed is False else 1.2)
    assert circuit_metrics(scene, {"switch_closed": True})["total_current_a"] == pytest.approx(1.2)
    assert circuit_metrics(scene, {"switch_closed": False})["total_current_a"] == pytest.approx(
        1.2 if closed is None else 0
    )


def test_same_direction_collision_explanation():
    bad = {"explanation": "B 球反向弹出。", "next_suggestion": "调节质量"}
    good = {"explanation": "两球均向右。", "next_suggestion": "调节质量"}
    fake = model(bad, good)
    scene = get_preset_scenes()["collision"]
    moving = [b for b in scene.bodies if b.body_type == "dynamic"]
    moving[0].mass, moving[1].mass = 3, 1
    answer = asyncio.run(explain_parameter_change(ExplainRequest(scene=scene, changed_param="正碰"), client=fake))
    assert answer.explanation == good["explanation"]
    assert fake.chat.completions.create.await_count == 2


def test_incline_rejects_false_critical_value():
    bad = {"explanation": "重力和摩擦共同决定加速度。", "next_suggestion": "增大摩擦因数至0.4，观察加速度趋近于零。"}
    good = dict(bad, next_suggestion="保持倾角不变，比较增大摩擦因数前后的加速度。")
    fake = model(bad, good)
    scene = get_preset_scenes()["inclined_plane"]
    answer = asyncio.run(explain_parameter_change(ExplainRequest(scene=scene, changed_param="求加速度"), client=fake))
    assert fake.chat.completions.create.await_count == 2
    assert answer.next_suggestion == good["next_suggestion"]
