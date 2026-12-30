"""Regressions from uploading illustrated questions through the browser."""
import asyncio
import json
import math
from types import SimpleNamespace
from unittest.mock import AsyncMock

import pytest

from app.presets import get_preset_scenes
from app.schemas import ExplainRequest, ExplainResponse
from app.validator import compute_theoretical_metrics
from app.vlm_service import _answer_issue, _check_experiment, explain_parameter_change, result_source


def question(kind):
    return ExplainRequest(scene=get_preset_scenes()[kind], changed_param="请根据原题解答")


def answer(text):
    return ExplainResponse(explanation=text, next_suggestion="保持其他参数不变。")


def test_slide_has_friction_readout():
    req = question("inclined_plane")
    data = {"kinetic_friction_n": 7.428}
    assert _answer_issue(req, answer("加速度为 3.0 m/s²。"), data)
    assert _answer_issue(req, answer("加速度为 3.0 m/s²，摩擦力为 7.428 N/m。"), data)
    assert not _answer_issue(req, answer("摩擦力约为 7.43 N，加速度为 3 m/s²。"), data)


def test_mentor_answers_named_branch_current():
    from app.circuit import expand_network
    req = question("circuit")
    expand_network(req.scene, {"voltage_v":6, "switch_closed":None, "stages_ohm":[[12, 24]]})
    req.scene.problem_summary = "求等效电阻及 24 Ω 支路电流。"
    theory = compute_theoretical_metrics(req.scene)
    assert _answer_issue(req, answer("总电阻为 8 Ω。"), theory)
    assert _answer_issue(req, answer("24 Ω 电阻电流为 250 mA。"), theory)
    assert not _answer_issue(req, answer("总电阻为 8 Ω，24 Ω 电阻电流为 250 mA。"), theory)


def test_complex_circuit_disagreement_requires_two_matching_solutions():
    from app.circuit import expand_network, voltage_profile
    from app.vlm_service import _recheck_network
    scene = question("circuit").scene
    group = {"parallel":[{"series":[3,4]},7]}
    expand_network(scene, {"voltage_v":9, "switch_closed":None, "topology":group})
    before = voltage_profile(scene)
    bad = {"edges": [["P","A",3], ["A","N",4], ["P","B",7], ["B","N",1]]}
    def check(tree):
        msg = SimpleNamespace(content=json.dumps({"topology":tree}))
        result = SimpleNamespace(choices=[SimpleNamespace(message=msg)])
        model = SimpleNamespace(chat=SimpleNamespace(completions=SimpleNamespace(
            create=AsyncMock(return_value=result))))
        asyncio.run(_recheck_network(scene, bad, model, "test", "", {}))
    with pytest.raises(ValueError):
        check({"series":[3,4,7]})
    assert voltage_profile(scene) == before
    check(group)
    assert voltage_profile(scene) == before and "分歧" in scene.validation_notes[-1]


def test_pendulum_does_not_invent_a_limit():
    req = question("pendulum")
    data = {"first_bottom_time_s": 0.44}
    assert _answer_issue(req, answer("假设摆角小于5°。"), data)


def test_projectile_suggestion_handles_square_root():
    req = question("pendulum")
    req.scene.category = "projectile"
    result = answer("飞行时间由高度决定。")
    result.next_suggestion = "观察落地速率与飞行时间的平方根关系。"
    _check_experiment(req.scene, result, {})
    assert "√h" in result.next_suggestion


def test_release_is_not_centripetal():
    req = question("pendulum")
    # The generic preset starts at 36.87 degrees, outside the small-angle range.
    assert "first_bottom_time_s" not in compute_theoretical_metrics(req.scene)
    pivot, bob = req.scene.bodies
    angle = math.radians(7)
    length = req.scene.joints[0].length
    bob.x, bob.y = pivot.x + length * math.sin(angle), pivot.y - length * math.cos(angle)
    req.scene.problem_summary = "从静止释放，多久首次到达最低点？"
    data = compute_theoretical_metrics(req.scene)
    assert data["first_bottom_time_s"] == pytest.approx(data["small_angle_period_s"]/4, abs=.00015)
    assert _answer_issue(req, answer("初始张力较小，因为需要向心加速度。"), data)
    assert _answer_issue(req, answer("按小角度近似，周期约为 1.5 s。"), data)
    assert not _answer_issue(req, answer(f"用 T/4 得 {data['first_bottom_time_s']} s。"), data)


@pytest.mark.parametrize("net,side", [(7.5, "左"), (-3.8, "右")])
def test_avoid_increasing_dominant_torque(net, side):
    req = question("lever")
    msg = answer(f"净力矩向{side}倾斜。")
    assert _answer_issue(req, msg, {})
    msg.next_suggestion = f"增加{side}侧质量来平衡杠杆。"
    _check_experiment(req.scene, msg, {"net_torque_nm": net})
    assert f"减小{side}侧质量" in msg.next_suggestion


def test_parallel_drop_not_voltage_division():
    req = question("circuit")
    msg = answer("两支路电压相等。")
    msg.next_suggestion = "增加一个支路电阻，验证并联分压。"
    _check_experiment(req.scene, msg, {"state":"通路","connection":"(R1 ∥ R2) + R3"})
    assert "并联分压" not in msg.next_suggestion
    msg.next_suggestion = "验证串联电路总电阻和电流的线性关系。"
    _check_experiment(req.scene, msg, {"state":"通路","connection":"R1 + R2"})
    assert "线性" not in msg.next_suggestion


@pytest.mark.parametrize("category,text,metrics", [
    ("pendulum", "仅适用于初始角小于 5°。", {"first_bottom_time_s":.5}),
    ("spring", "释放瞬间形变量最大，弹性势能完全转化为动能。", {}),
    ("spring", "水平弹簧中重力不参与作用。", {}),
    ("projectile", "初速度很小，运动轨迹平缓。", {"impact_angle_deg": 73}),
])
def test_contradictory_reasoning(category, text, metrics):
    req = question("pendulum")
    req.scene.category = category
    assert _answer_issue(req, answer(text), metrics)


def test_one_contact_one_control():
    from app.scene_checks import sync_controls, complete_experiment_controls
    scene = question("inclined_plane").scene
    block = next(b for b in scene.bodies if b.body_type == "dynamic")
    ramp = next(b for b in scene.bodies if b.body_type == "static" and b.shape == "polygon")
    complete_experiment_controls(scene)
    ctrl = next(c for c in scene.controls if c.property == "friction")
    scene.controls.append(ctrl.model_copy(update={"id":"other", "target_id":ramp.id}))
    sync_controls(scene, [])
    assert [c.target_id for c in scene.controls if c.property == "friction"] == [block.id]


def test_online_pulley_keeps_valid_explanation_and_retries_missing_units():
    req = question("pulley")
    left, right = sorted((b for b in req.scene.bodies if b.body_type == "dynamic"), key=lambda b:b.x)
    left.mass, right.mass = 2, 7
    theory = compute_theoretical_metrics(req.scene)
    text = (f"左侧向上、右侧向下，重力差除以总质量得 {theory['theoretical_accel_ms2']} m/s²。"
            f"张力为 {theory['theoretical_tension_n']} N。")
    assert _answer_issue(req, answer(text.replace("左侧向上、右侧向下","左侧向下、右侧向上")), theory)
    def reply(t):
        msg = SimpleNamespace(content=json.dumps(answer(t).model_dump()))
        return SimpleNamespace(choices=[SimpleNamespace(message=msg)])
    model = SimpleNamespace(chat=SimpleNamespace(completions=SimpleNamespace(
        create=AsyncMock(side_effect=[reply("只有加速度，没有张力。"),reply(text)]))))
    async def run():
        output = await explain_parameter_change(req, client=model)
        assert output.explanation == text
        assert result_source.get() == "repaired"
    asyncio.run(run())
