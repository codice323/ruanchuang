from __future__ import annotations

from app.main import app
from app.presets import get_preset_scenes
from app.vlm_service import _resolve_model_config
from fastapi.testclient import TestClient


def test_resolve_model_config_override_wins_over_env(monkeypatch):
    monkeypatch.setenv("VLM_BASE_URL", "http://env-url")
    monkeypatch.setenv("VLM_API_KEY", "sk-env")
    monkeypatch.setenv("VLM_MODEL", "env-model")
    monkeypatch.delenv("MENTOR_MODEL", raising=False)

    resolved = _resolve_model_config(
        model_base_url="http://ov:1",
        model_api_key="sk-ov",
        model_name="m-ov",
    )
    assert resolved["base_url"] == "http://ov:1"
    assert resolved["api_key"] == "sk-ov"
    assert resolved["vlm_model"] == "m-ov"
    # Non-dashscope base URL -> mentor falls back to the vlm model.
    assert resolved["mentor_model"] == "m-ov"


def test_resolve_model_config_override_ignores_env_mentor_model(monkeypatch):
    monkeypatch.setenv("VLM_MODEL", "env-model")
    monkeypatch.setenv("MENTOR_MODEL", "env-mentor")

    resolved = _resolve_model_config(
        model_base_url="http://ov:1",
        model_api_key="sk-ov",
        model_name="m-ov",
    )
    # Request override must not mix with the server's MENTOR_MODEL env.
    assert resolved["mentor_model"] == "m-ov"

    resolved_dashscope = _resolve_model_config(
        model_base_url="https://dashscope.aliyuncs.com/compatible-mode/v1",
        model_api_key="sk-ov",
        model_name="m-ov",
    )
    assert resolved_dashscope["mentor_model"] == "qwen-flash"


def test_resolve_model_config_empty_override_keeps_env_mentor_model(monkeypatch):
    monkeypatch.setenv("MENTOR_MODEL", "env-mentor")

    resolved = _resolve_model_config()
    assert resolved["mentor_model"] == "env-mentor"


def test_resolve_model_config_empty_falls_back_to_env(monkeypatch):
    monkeypatch.setenv("VLM_BASE_URL", "http://env-url")
    monkeypatch.setenv("VLM_API_KEY", "sk-env")
    monkeypatch.setenv("VLM_MODEL", "env-model")
    monkeypatch.delenv("MENTOR_MODEL", raising=False)

    resolved = _resolve_model_config()
    assert resolved["base_url"] == "http://env-url"
    assert resolved["api_key"] == "sk-env"
    assert resolved["vlm_model"] == "env-model"


def test_resolve_model_config_defaults_without_env(monkeypatch):
    monkeypatch.delenv("VLM_BASE_URL", raising=False)
    monkeypatch.delenv("VLM_API_KEY", raising=False)
    monkeypatch.delenv("VLM_MODEL", raising=False)
    monkeypatch.delenv("MENTOR_MODEL", raising=False)

    resolved = _resolve_model_config()
    assert resolved["base_url"] == "https://dashscope.aliyuncs.com/compatible-mode/v1"
    assert resolved["api_key"] == ""
    assert resolved["vlm_model"] == "qwen3-vl-plus"
    assert resolved["mentor_model"] == "qwen-flash"


def test_analyze_endpoint_passes_overrides(monkeypatch):
    captured: dict = {}

    async def fake_analyze(**kwargs):
        captured.update(kwargs)
        scene = get_preset_scenes()["inclined_plane"].model_copy(deep=True)
        return scene

    monkeypatch.setattr("app.main.analyze_physics_problem", fake_analyze)
    client = TestClient(app)
    resp = client.post(
        "/api/v1/analyze",
        data={
            "hint_text": "斜面",
            "model_base_url": "http://x:1",
            "model_api_key": "sk-1",
            "model_name": "m1",
        },
    )
    assert resp.status_code == 200
    assert captured["model_base_url"] == "http://x:1"
    assert captured["model_api_key"] == "sk-1"
    assert captured["model_name"] == "m1"


def test_analyze_endpoint_ignores_empty_overrides(monkeypatch):
    captured: dict = {}

    async def fake_analyze(**kwargs):
        captured.update(kwargs)
        scene = get_preset_scenes()["inclined_plane"].model_copy(deep=True)
        return scene

    monkeypatch.setattr("app.main.analyze_physics_problem", fake_analyze)
    client = TestClient(app)
    resp = client.post("/api/v1/analyze", data={"hint_text": "斜面"})
    assert resp.status_code == 200
    assert captured["model_base_url"] == ""
    assert captured["model_api_key"] == ""
    assert captured["model_name"] == ""


def test_explain_endpoint_carries_overrides(monkeypatch):
    captured: dict = {}

    async def fake_explain(req, **kwargs):
        captured.update(kwargs)
        captured["req"] = req
        from app.schemas import ExplainResponse

        return ExplainResponse(explanation="ok", next_suggestion="ok")

    monkeypatch.setattr("app.main.explain_parameter_change", fake_explain)
    client = TestClient(app)
    scene = get_preset_scenes()["inclined_plane"].model_dump(mode="json")
    resp = client.post(
        "/api/v1/explain",
        json={
            "scene": scene,
            "changed_param": "测试",
            "telemetry": {},
            "model_base_url": "http://y:2",
            "model_api_key": "sk-2",
            "model_name": "m2",
        },
    )
    assert resp.status_code == 200
    assert captured["model_base_url"] == "http://y:2"
    assert captured["model_api_key"] == "sk-2"
    assert captured["model_name"] == "m2"
    assert captured["req"].changed_param == "测试"
