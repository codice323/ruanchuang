import asyncio
import base64
import json
from pathlib import Path
from math import hypot
from types import SimpleNamespace
from unittest.mock import AsyncMock

import pytest
from fastapi.testclient import TestClient

from app.main import app
from app.presets import get_preset_scenes
from app.schemas import ExplainRequest, PhysicsSceneDSL
from app.validator import compute_theoretical_metrics, validate_and_repair_scene
from app.vlm_service import _resolve_model_config, analyze_physics_problem, explain_parameter_change


@pytest.fixture(autouse=True)
def offline(monkeypatch):
    monkeypatch.setenv("VLM_API_KEY", "")


def model(*scenes):
    responses = [
        SimpleNamespace(choices=[SimpleNamespace(message=SimpleNamespace(content=s.model_dump_json()))])
        for s in scenes
    ]
    return SimpleNamespace(chat=SimpleNamespace(completions=SimpleNamespace(
        create=AsyncMock(side_effect=responses)
    )))


@pytest.mark.parametrize("category", get_preset_scenes())
def test_incomplete_model_scene_is_retried(category):
    empty = PhysicsSceneDSL(scene_id="x", title="test", category=category, problem_summary="test")
    client = model(empty, get_preset_scenes()[category])
    result = asyncio.run(analyze_physics_problem(client=client))
    assert client.chat.completions.create.await_count == 2
    assert result.category == category
    assert "自愈" in str(result.validation_notes)


@pytest.mark.parametrize("bad", ["self", "wrong", "missing", "zero", "duplicate", "negative"])
def test_invalid_pendulum(bad):
    scene = get_preset_scenes()["pendulum"]
    joint = scene.joints[0]
    if bad == "self":
        joint.body_b = joint.body_a
    if bad == "wrong":
        scene.bodies[0].body_type = "dynamic"
    if bad == "missing":
        joint.length = None
    if bad == "zero":
        joint.length = 0
    if bad == "negative":
        joint.length = -0.3
    if bad == "duplicate":
        scene.bodies.append(scene.bodies[0])
    with pytest.raises(ValueError):
        validate_and_repair_scene(scene)


def test_short_pendulum_preserves_geometry_and_controls():
    scene = get_preset_scenes()["pendulum"]
    scene.joints[0].length = .2
    scene = validate_and_repair_scene(scene)
    pivot, bob = scene.bodies
    slider = scene.controls[0]
    assert scene.joints[0].length == slider.current_value == .2
    assert slider.min_value <= .2 <= slider.max_value
    ax, ay = scene.joints[0].anchor_a
    assert (pivot.x + ax, pivot.y + ay) == pytest.approx((0, 3))
    assert hypot(bob.x-pivot.x-ax, bob.y-pivot.y-ay) == pytest.approx(.2)
    assert pivot.y - pivot.height / 2 > bob.y + .15
    assert compute_theoretical_metrics(scene)["small_angle_period_s"] == .898
    snapshot = scene.model_dump()
    assert validate_and_repair_scene(scene).model_dump() == snapshot


def test_mock_uses_ocr_numbers():
    scene = asyncio.run(analyze_physics_problem(hint_text="单 摆 摆 长 为 20 cm，偏 离 竖 直 方 向 5 。 g = 9 · 6 m/s²"))
    assert scene.joints[0].length == .2
    assert scene.world.gravity == 9.6
    assert scene.controls[1].current_value == 9.6
    assert "2.5m" not in scene.problem_summary


def test_mismatched_length_and_wrong_category_do_not_pass():
    scene = get_preset_scenes()["pendulum"]
    client = model(get_preset_scenes()["lever"], scene)
    result = asyncio.run(analyze_physics_problem(
        hint_text="单摆摆长20厘米", client=client, max_retries=1,
    ))
    assert result.joints[0].length == .2
    assert "降级" in str(result.validation_notes)


def test_circuit_reference_and_switch():
    scene = get_preset_scenes()["circuit"]
    assert compute_theoretical_metrics(scene)["total_current_a"] == pytest.approx(.04)
    scene.circuit_netlist = scene.circuit_netlist.replace("0 0 false", "0 1 false")
    assert compute_theoretical_metrics(scene)["total_current_a"] == 0
    scene.circuit_netlist = "v 0 0 1 0 0 0 40 12\nr 0 0 1 0 0 100\nr 0 0 1 0 0 200"
    assert compute_theoretical_metrics(scene)["total_current_a"] == pytest.approx(.18)


@pytest.mark.parametrize("category", get_preset_scenes())
def test_tutor_endpoints(category):
    scene = get_preset_scenes()[category].model_dump(mode="json")
    with TestClient(app) as client:
        tree = client.post("/api/v1/knowledge-tree", json=scene)
        assert tree.status_code == 200
        assert tree.json()["nodes"] and tree.json()["edges"]
        acts = client.post("/api/v1/walkthrough", json=scene)
        assert acts.status_code == 200
        steps = acts.json()["acts"]
        assert [s["phase"] for s in steps] == ["predict", "test", "explain"]
        assert steps[1]["scene"] != steps[0]["scene"]
        assert steps[1]["metrics"] != steps[0]["metrics"]
        for step in steps:
            validate_and_repair_scene(PhysicsSceneDSL.model_validate(step["scene"]))


def test_offline_ocr_and_headers(monkeypatch):
    ocr = AsyncMock(return_value="单摆摆长为 35 cm，摆角 4°，g=10 m/s²")
    monkeypatch.setattr("app.vlm_service.read_local_image", ocr)
    with TestClient(app) as client:
        pixels = (Path(__file__).parent / "fixtures/pendulum.png").read_bytes()
        response = client.post("/api/v1/analyze", files={"image": ("q.png", pixels, "image/png")})
    ocr.assert_awaited_once_with(pixels)
    assert response.headers["X-PhysSnap-Source"] == "local-ocr"
    assert "dur=" in response.headers["Server-Timing"]
    scene = response.json()
    assert scene["joints"][0]["length"] == pytest.approx(.35)
    assert scene["world"]["gravity"] == 10


def test_image_payload_and_numeric_self_repair():
    image = (Path(__file__).parent / "fixtures/pendulum.png").read_bytes()
    initial = get_preset_scenes()["pendulum"].model_dump(mode="json")
    initial["observed_text"] = "单摆摆长为 20cm，摆角5°"
    wrong = json.dumps(initial)
    initial["joints"][0]["length"] = .2
    fake = model()
    create = fake.chat.completions.create
    create.side_effect = [SimpleNamespace(choices=[SimpleNamespace(message=SimpleNamespace(content=raw))])
                          for raw in [wrong, json.dumps(initial)]]
    result = asyncio.run(analyze_physics_problem(image_bytes=image, image_mime="image/png", client=fake))
    sent = create.await_args.kwargs["messages"]
    assert sent[1]["content"][1]["image_url"]["url"] == "data:image/png;base64," + base64.b64encode(image).decode()
    assert "length=0.2" in sent[-1]["content"]
    assert result.joints[0].length == .2 and result.controls[0].current_value == .2
    assert "自愈" in str(result.validation_notes)


def test_timeout_and_mentor_fallback(monkeypatch):
    async def slow(**kwargs):
        await asyncio.sleep(10)

    fake = model()
    fake.chat.completions.create.side_effect = slow
    monkeypatch.setenv("ANALYZE_BUDGET_SECONDS", "0.02")
    monkeypatch.setenv("EXPLAIN_BUDGET_SECONDS", "0.02")
    scene = asyncio.run(analyze_physics_problem(hint_text="单摆摆长1.2m", client=fake))
    assert scene.joints[0].length == 1.2 and "耗时超限" in str(scene.validation_notes)
    req = ExplainRequest(scene=scene, changed_param="调整摆长")
    reply = asyncio.run(explain_parameter_change(req, client=fake))
    assert "小角度" in reply.explanation
    assert fake.chat.completions.create.await_count == 2


def test_request_address_does_not_inherit_server_key(monkeypatch):
    monkeypatch.setenv("VLM_API_KEY", "local-test")
    monkeypatch.setenv("VLM_BASE_URL", "https://models.example.org/v1")
    assert not _resolve_model_config(model_base_url="https://other.example.org/v1")["api_key"]
    assert _resolve_model_config(model_name="other-model")["api_key"] == "local-test"


def test_real_time_circuit_telemetry():
    scene = get_preset_scenes()["circuit"]
    metrics = compute_theoretical_metrics(scene, {"switch_closed": True, "total_voltage_v": 6,
                                                   "resistors": {"R1": {"ohms": 400}}})
    assert metrics["total_current_a"] == pytest.approx(.01)
    req = ExplainRequest(scene=scene, changed_param="断开开关", telemetry={"switch_closed": False})
    reply = asyncio.run(explain_parameter_change(req))
    assert "0 A" in reply.explanation and "开关" in reply.next_suggestion
    assert compute_theoretical_metrics(scene)["total_current_a"] == pytest.approx(.04)


def test_unavailable_and_bad_measurements():
    with TestClient(app) as client:
        bad = get_preset_scenes()["pendulum"]
        bad.joints = []
        for path in ("theory", "walkthrough", "knowledge-tree"):
            assert client.post("/api/v1/"+path, json=bad.model_dump(mode="json")).status_code == 422
        scene = get_preset_scenes()["pendulum"]
        scene.world.gravity = 0
        result = client.post("/api/v1/theory", json=scene.model_dump(mode="json"))
        assert "失重" in result.json()["unavailable"]
        circuit = get_preset_scenes()["circuit"]
        circuit.circuit_netlist += "\nw 160 320 160 160 0"
        assert client.post("/api/v1/theory", json=circuit.model_dump(mode="json")).status_code == 422


def test_slider_units_and_limits():
    scene = get_preset_scenes()["pendulum"]
    scene.joints[0].length = .2
    control = scene.controls[0]
    control.unit, control.min_value, control.max_value, control.step = "cm", 10, 50, 1
    validate_and_repair_scene(scene)
    assert (control.unit, control.min_value, control.max_value, control.step) == ("m", .1, .5, .01)
    assert control.current_value == .2


@pytest.mark.parametrize("mass,mu", [(5, .2), (10, .2), (5, 0), (5, .8)])
def test_incline_force_readouts(mass, mu):
    scene = get_preset_scenes()["inclined_plane"]
    scene.world.gravity = 9.8
    ramp, block = scene.bodies[:2]
    ramp.angle_deg = 30
    block.mass, block.friction = mass, mu
    with TestClient(app) as client:
        res = client.post("/api/v1/theory", json=scene.model_dump(mode="json"))
    assert res.status_code == 200, res.text
    values = res.json()
    weight = mass * 9.8
    normal = weight * 3**.5 / 2
    expected = {
        "weight_n": weight,
        "normal_force_n": normal,
        "kinetic_friction_n": mu * normal,
        "gravity_parallel_n": weight / 2,
        "sliding_net_force_n": weight / 2 - mu * normal,
    }
    for key, value in expected.items():
        assert values[key] == pytest.approx(value, abs=.00051)


def test_incline_values_preserved_with_engine_warning():
    scene = asyncio.run(analyze_physics_problem(hint_text="斜面倾角为70°，质量为500克，动摩擦因数0.4"))
    assert scene.bodies[0].angle_deg == 70
    assert scene.bodies[1].mass == .5
    assert scene.bodies[1].friction == scene.bodies[0].friction == .4
    assert "手机引擎" in str(scene.validation_notes)
    assert compute_theoretical_metrics(scene)["theoretical_accel_ms2"] == pytest.approx(7.868, abs=.005)


def test_mentor_plain_text_in_app():
    from check_physics import check_pendulum_answer

    fake = model()
    raw = json.dumps({
        "explanation": r"公式 $ T = 2\pi\sqrt{L/g} $，理论周期约为 $ 0.898 \,\text{s} $。",
        "next_suggestion": r"将摆长改为 $0.40\,\mathrm{m}$，再比较周期。",
    })
    fake.chat.completions.create.side_effect = [
        SimpleNamespace(choices=[SimpleNamespace(message=SimpleNamespace(content=raw))])
    ]
    scene = asyncio.run(analyze_physics_problem(hint_text="单摆摆长20厘米"))
    req = ExplainRequest(scene=scene, changed_param="求周期")
    answer = asyncio.run(explain_parameter_change(req, client=fake))
    assert "2π√(L/g)" in answer.explanation
    assert "0.40 m" in answer.next_suggestion
    check_pendulum_answer(answer.model_dump(), .897598)


@pytest.mark.parametrize("text", ["周期是 8.98 秒", "摆长 0.898 m", "没有给出周期", "$0.898 s$"])
def test_bad_mentor_text_cannot_pass_smoke_test(text):
    from check_physics import check_pendulum_answer

    with pytest.raises(SystemExit):
        check_pendulum_answer({"explanation": text, "next_suggestion": "改变摆长"}, .897598)


@pytest.mark.parametrize("retry_ok", [True, False])
def test_no_invented_measurements(retry_ok):
    from app.schemas import ExplainResponse
    from app.vlm_service import result_source

    bad = ExplainResponse(explanation="与学生计算结果一致。实验结果符合理想模型预期。", next_suggestion="改摆长")
    good = ExplainResponse(explanation="小角度周期正比于摆长的平方根。", next_suggestion="改摆长")
    fake = model(bad, good if retry_ok else bad)
    req = ExplainRequest(scene=get_preset_scenes()["pendulum"], changed_param="求周期")

    async def run():
        response = await explain_parameter_change(req, client=fake)
        return response, result_source.get()

    answer, source = asyncio.run(run())
    assert fake.chat.completions.create.await_count == 2
    assert source == ("repaired" if retry_ok else "local")
    assert "实验结果" not in answer.explanation and "小角度" in answer.explanation
