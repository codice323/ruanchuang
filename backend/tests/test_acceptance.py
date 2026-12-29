"""Regression cases for image transport, scene and tutor reliability."""
import asyncio
import json
from pathlib import Path
from types import SimpleNamespace
from unittest.mock import AsyncMock

import httpx
import pytest
from fastapi.testclient import TestClient

from app.main import app
from app.presets import get_preset_scenes
from app.schemas import ExplainRequest
from app.vlm_service import analyze_physics_problem, explain_parameter_change, result_source


@pytest.fixture(autouse=True)
def offline(monkeypatch):
    monkeypatch.setenv("VLM_API_KEY", "")
    monkeypatch.setenv("PHYSSNAP_WINDOWS_OCR", "0")


def cloud(*answers):
    results = [SimpleNamespace(choices=[SimpleNamespace(message=SimpleNamespace(content=json.dumps(a)))])
               for a in answers]
    return SimpleNamespace(chat=SimpleNamespace(completions=SimpleNamespace(create=AsyncMock(side_effect=results))))


def image():
    return (Path(__file__).parent / "fixtures/pendulum.png").read_bytes()


def test_image_errors_precede_model(monkeypatch):
    unavailable = AsyncMock()
    monkeypatch.setattr("app.main.analyze_physics_problem", unavailable)
    with TestClient(app) as c:
        for data, status in [(b"", 422), (b"bogus", 415), (b"x"*(10*1024*1024+1), 413)]:
            assert c.post("/api/v1/analyze", files={"image": ("q.png", data, "image/png")}).status_code == status
        assert c.post("/api/v1/analyze").status_code == 422
        unavailable.assert_not_awaited()


def test_no_image_default_and_error_redaction():
    with TestClient(app) as c:
        r = c.post("/api/v1/analyze", files={"image": ("q.png", image(), "image/png")})
        assert r.status_code == 422 and "inclined_plane" not in r.text
        r = c.post("/api/v1/explain", json={"model_api_key": "do-not-return"})
        assert r.status_code == 422 and "do-not-return" not in r.text


def test_duplicate_requests_share_only_in_flight(monkeypatch):
    calls = []

    async def analyze(**kwargs):
        calls.append(kwargs["image_mime"])
        await asyncio.sleep(.035)
        result_source.set("online")
        return get_preset_scenes()["pendulum"]

    monkeypatch.setattr("app.main.analyze_physics_problem", analyze)

    async def run():
        async with httpx.AsyncClient(transport=httpx.ASGITransport(app=app), base_url="http://test") as c:
            def send(key=""):
                return c.post("/api/v1/analyze", files={"image": ("q.jpg", image(), "image/jpeg")},
                              data={"model_api_key": key})
            results = await asyncio.gather(send(), send(), send("private"))
            assert all(r.status_code == 200 and r.headers["X-PhysSnap-Source"] == "online" for r in results)
            assert sum("X-PhysSnap-Shared" in r.headers for r in results) == 1
            assert len(calls) == 2
            await send()
            assert calls == ["image/png"]*3
    asyncio.run(run())


def test_unavailable_image_is_not_a_preset(monkeypatch):
    async def unavailable(**kwargs):
        result_source.set("fallback")
        return get_preset_scenes()["inclined_plane"]
    monkeypatch.setattr("app.main.analyze_physics_problem", unavailable)
    with TestClient(app) as c:
        r = c.post("/api/v1/analyze", files={"image": ("q.png", image(), "image/png")})
        assert r.status_code == 503 and "category" not in r.json()


@pytest.mark.parametrize("case,count", [("pulley", 2), ("inclined_plane", 3), ("lever", 2), ("collision", 4)])
def test_missing_controls(case, count):
    scene = get_preset_scenes()[case]
    scene.controls.clear()
    c = cloud(scene.model_dump(mode="json"))
    result = asyncio.run(analyze_physics_problem(client=c))
    assert len({(p.target_id, p.property) for p in result.controls}) == count


def test_no_collision_and_no_fabricated_velocities():
    scene = get_preset_scenes()["collision"]
    next(b for b in scene.bodies if b.body_type == "dynamic").vx = -5
    with TestClient(app) as c:
        r = c.post("/api/v1/theory", json=scene.model_dump(mode="json"))
        assert "unavailable" in r.json()
    model = cloud()
    req = ExplainRequest(scene=scene, changed_param="让第一个球向左")
    assert "不会发生" in asyncio.run(explain_parameter_change(req, client=model)).explanation
    model.chat.completions.create.assert_not_awaited()


def test_open_switch_walkthrough():
    scene = get_preset_scenes()["circuit"]
    scene.circuit_netlist = scene.circuit_netlist.replace("0 0 false", "0 1 false")
    with TestClient(app) as c:
        acts = c.post("/api/v1/walkthrough", json=scene.model_dump(mode="json")).json()["acts"]
    assert acts[0]["metrics"]["total_current_a"] == 0
    assert acts[1]["metrics"]["total_current_a"] == pytest.approx(.04)


@pytest.mark.parametrize("bad", [{}, {"explanation": "周期为 99 s", "next_suggestion": "调摆长"},
                                  {"explanation": "绳张力为 8 N", "next_suggestion": "调摆长"}])
def test_tutor_repairs(bad):
    model = cloud(bad, {"explanation": "小角度周期随摆长增加而增大", "next_suggestion": "调摆长"})
    req = ExplainRequest(scene=get_preset_scenes()["pendulum"], changed_param="调节摆长")
    reply = asyncio.run(explain_parameter_change(req, client=model))
    assert reply.explanation.startswith("小角度")
    assert model.chat.completions.create.await_count == 2


@pytest.mark.parametrize("case,text,key,value", [
    ("pulley", "定滑轮 A 质量为 300 g，B 质量为 2 kg", "m_a_kg", .3),
    ("collision", "碰撞，m_A=4kg，m_B=1kg，恢复系数为0.5", "restitution_e", .5),
    ("circuit", "电源电压24V，电阻R₁=4Ω，R₂=6Ω", "total_current_a", 2.4),
])
def test_explicit_values_on_retry_and_local_fallback(case, text, key, value):
    wrong = get_preset_scenes()[case]
    fake = cloud(wrong.model_dump(mode="json"))
    scene = asyncio.run(analyze_physics_problem(hint_text=text, client=fake, max_retries=0))
    assert any("降级" in n for n in scene.validation_notes)
    with TestClient(app) as c:
        r = c.post("/api/v1/theory", json=scene.model_dump(mode="json"))
        assert r.json()[key] == pytest.approx(value)


def test_mentor_next_step_uses_available_controls():
    req = ExplainRequest(scene=get_preset_scenes()["pendulum"], changed_param="周期")
    model = cloud({"explanation": "小角度下周期随摆长增加而增大。", "next_suggestion": "增加初始偏角。"})
    answer = asyncio.run(explain_parameter_change(req, client=model))
    assert "只调整摆长" in answer.next_suggestion


@pytest.mark.parametrize("bad", ["符合两物块受力平衡与运动协同的预期。", "张力平衡了各自净力差。"])
def test_tutor_catches_unbalanced_pulley(bad):
    req = ExplainRequest(scene=get_preset_scenes()["pulley"], changed_param="比较两侧合力")
    model = cloud({"explanation": bad, "next_suggestion": "调节质量"},
                  {"explanation": "物块受力不平衡，A 向上加速。", "next_suggestion": "调节质量"})
    reply = asyncio.run(explain_parameter_change(req, client=model))
    assert "向上" in reply.explanation and "向下" in reply.explanation
    assert reply.next_suggestion == "调节质量"
    assert model.chat.completions.create.await_count == 2


def test_model_client_scoped_to_lifespan(monkeypatch):
    from app.vlm_service import _get_client, model_lifespan
    monkeypatch.setenv("VLM_API_KEY", "test-only")
    def fake(**kwargs):
        return SimpleNamespace(close=AsyncMock())
    monkeypatch.setattr("app.vlm_service.AsyncOpenAI", fake)
    async def run():
        async with model_lifespan(app):
            client = _get_client()
            assert client is _get_client()
            assert _get_client(api_key="request-only") is not client
            client.close.assert_not_awaited()
        client.close.assert_awaited_once()
    asyncio.run(run())
