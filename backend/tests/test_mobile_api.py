"""Use the multipart names and JSON round trips from the Flutter client."""
import asyncio
import json
from pathlib import Path
from types import SimpleNamespace
from unittest.mock import AsyncMock

import pytest
from fastapi.testclient import TestClient

from app import vlm_service as vlm
from app.main import app
from app.presets import get_preset_scenes
from app.validator import validate_and_repair_scene


@pytest.fixture
def phone(monkeypatch):
    monkeypatch.setenv("VLM_API_KEY", "")
    monkeypatch.setenv("PHYSSNAP_WINDOWS_OCR", "0")
    with TestClient(app) as client:
        yield client


def photo(client, hint=""):
    image = (Path(__file__).parent / "fixtures" / "pendulum.png").read_bytes()
    return client.post("/api/v1/analyze", files={"image": ("题目.png", image, "image/png")},
                       data={"hint_text": hint, "fallback_category": "inclined_plane"})


def fake_model(monkeypatch, result):
    completion = SimpleNamespace(choices=[SimpleNamespace(message=SimpleNamespace(content=json.dumps(result)))])
    method = AsyncMock(return_value=completion)
    client = SimpleNamespace(chat=SimpleNamespace(completions=SimpleNamespace(create=method)), close=AsyncMock())
    monkeypatch.setattr(vlm, "_get_client", lambda: client)
    return method


@pytest.mark.parametrize("hint", ["", "请看图，求单摆周期"])
def test_plain_phone_upload_uses_exam_rules(phone, monkeypatch, hint):
    call = fake_model(monkeypatch, {
        "scene_id": "photo", "title": "单摆", "category": "pendulum", "problem_summary": "求单摆周期",
        "measurements": {"length_m": .2, "angle_deg": 5, "mass_kg": 1},
    })
    reply = photo(phone, hint)
    assert reply.status_code == 200 and reply.headers["X-PhysSnap-Source"] == "online"
    messages = call.await_args.kwargs["messages"]
    assert vlm.EXAM_GUIDE in messages[0]["content"] and vlm._EXAM_EXTENSIONS in messages[0]["content"]
    assert hint in messages[1]["content"][0]["text"]
    assert reply.json()["category"] == "pendulum"
    assert phone.post("/api/v1/theory", json=reply.json()).json()["small_angle_period_s"] == .898


def test_rejected_photo_cannot_become_a_successful_demo(phone, monkeypatch):
    scene = get_preset_scenes()["pendulum"].model_dump(mode="json")
    scene["problem_summary"] = "【无法建模】多道无关题目"
    fake_model(monkeypatch, scene)
    reply = photo(phone)
    assert reply.status_code == 422 and "detail" in reply.json() and "bodies" not in reply.json()


def test_detected_offsets_are_not_sent_as_printed_labels(phone, monkeypatch):
    extras = "仅抄录长刻线旁的数字\n测微器刻线=[[9,2,3],[4,5,6]]\n标注宽度=[[12,3],[8,9]]"
    detect = AsyncMock(return_value=extras)
    monkeypatch.setattr(vlm, "diagram_hint", detect)
    model = fake_model(monkeypatch, get_preset_scenes()["pendulum"].model_dump(mode="json"))
    assert photo(phone).status_code == 200
    detect.assert_awaited_once()
    text = model.await_args.kwargs["messages"][1]["content"][0]["text"]
    assert "仅抄录长刻线旁的数字" in text
    assert "测微器刻线=" not in text and "标注宽度=" not in text


def test_ocr_fallback_shares_the_model_deadline(phone, monkeypatch):
    fake_model(monkeypatch, {}).side_effect = TimeoutError()
    monkeypatch.setenv("ANALYZE_BUDGET_SECONDS", "0.05")

    async def late_read(_image):
        await asyncio.sleep(.2)
        return "单摆，摆长为2米，求周期"

    monkeypatch.setattr(vlm, "read_local_image", late_read)
    reply = photo(phone)
    assert reply.status_code == 504 and reply.headers["X-PhysSnap-Source"] == "timeout"


def test_legacy_flutter_round_trip(phone):
    scenes = phone.get("/api/v1/presets").json()
    assert len(scenes) == 6
    for scene in scenes:
        # Fields retained by PhysicsSceneDSL.fromJson / toJson in the current app.
        visible = {k: scene[k] for k in (
            "scene_id", "title", "category", "engine", "problem_summary", "world", "bodies",
            "joints", "controls", "circuit_netlist", "key_formulas", "validation_notes")}
        response = phone.post("/api/v1/explain", json={
            "scene": visible, "changed_param": "调节参数", "telemetry": {},
        })
        assert response.status_code == 200
        assert all(isinstance(response.json()[k], str) and response.json()[k]
                   for k in ("explanation", "next_suggestion"))


@pytest.mark.parametrize("kind,prop,metric", [
    ("projectile", "speed_ms", "range_m"), ("spring", "mass_kg", "period_s"),
])
def test_new_motion_slider_and_first_explanation(phone, kind, prop, metric):
    scenes = phone.get("/api/v1/presets?include_extended=true").json()
    scene = next(s for s in scenes if s["category"] == kind)
    before = phone.post("/api/v1/theory", json=scene).json()[metric]
    assert phone.post("/api/v1/explain", json={"scene": scene}).status_code == 200
    control = next(c for c in scene["controls"] if c["property"] == prop)
    scene[control["target_id"]][prop] = control["current_value"] * 2
    after = phone.post("/api/v1/theory", json=scene).json()[metric]
    assert after > before
    assert len(phone.post("/api/v1/trajectory?samples=61", json=scene).json()["points"]) == 61
    assert phone.post("/api/v1/explain", json={"scene": scene, "changed_param": "修改滑块"}).status_code == 200


@pytest.mark.parametrize("kind,prop", [("inclined_plane", "angle_deg"), ("collision", "restitution")])
def test_flutter_slider_binds_to_physics_target(kind, prop):
    scene = get_preset_scenes()[kind]
    dynamic = [b for b in scene.bodies if b.body_type == "dynamic"]
    target = dynamic[0] if kind == "collision" else next(b for b in scene.bodies if b.shape == "polygon")
    if kind == "collision":
        dynamic[0].restitution, dynamic[1].restitution = .4, .9
    control = next(c for c in scene.controls if c.property == prop)
    scene.controls.append(control.model_copy(update={"id": "other", "target_id": dynamic[-1].id}))
    validate_and_repair_scene(scene)
    assert [c.target_id for c in scene.controls if c.property == prop] == [target.id]
    if kind == "collision":
        assert [b.restitution for b in dynamic] == [.4, .4]
