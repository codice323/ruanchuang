"""Photo and text answers do not depend on a simulation scene."""
import base64
import json
from pathlib import Path
from types import SimpleNamespace
from unittest.mock import AsyncMock

import pytest
from fastapi.testclient import TestClient

from app import vlm_service as vlm
from app.main import app


SOLUTION = {
    "question": "小角度单摆的摆长为 1 m，取 g = 9.8 m/s²，求周期。",
    "steps": ["小角度下 T = 2π√(L/g)。", "代入得 T = 2π√(1/9.8) s ≈ 2.01 s。"],
    "answer": "周期约为 2.01 s。",
}


@pytest.fixture
def phone(monkeypatch):
    monkeypatch.setenv("VLM_API_KEY", "test-only")
    with TestClient(app) as client:
        yield client


def fake_model(monkeypatch, payload):
    message = SimpleNamespace(content=json.dumps(payload, ensure_ascii=False))
    create = AsyncMock(return_value=SimpleNamespace(choices=[SimpleNamespace(message=message)]))
    client = SimpleNamespace(chat=SimpleNamespace(completions=SimpleNamespace(create=create)), close=AsyncMock())
    monkeypatch.setattr(vlm, "_get_client", lambda *args, **kwargs: client)
    return create


def test_photo_and_hint_deliver_worked_answer(phone, monkeypatch):
    call = fake_model(monkeypatch, SOLUTION)
    image = (Path(__file__).parent / "fixtures" / "pendulum.png").read_bytes()
    response = phone.post("/api/v1/solve", files={"image": ("photo.png", image, "image/png")},
                          data={"hint_text": "求周期", "model_name": "test-model", "model_api_key": "phone-secret"})
    assert response.status_code == 200 and response.json() == SOLUTION
    call.assert_awaited_once()
    request = call.await_args.kwargs
    assert request["model"] == "test-model"
    messages = json.dumps(request["messages"], ensure_ascii=False)
    assert "求周期" in messages and "data:image/png;base64," + base64.b64encode(image).decode() in messages
    assert "phone-secret" not in messages and "phone-secret" not in response.text


def test_text_only_delivers_worked_answer(phone, monkeypatch):
    call = fake_model(monkeypatch, SOLUTION)
    response = phone.post("/api/v1/solve", data={"hint_text": SOLUTION["question"]})
    assert response.status_code == 200 and response.json() == SOLUTION
    messages = json.dumps(call.await_args.kwargs["messages"], ensure_ascii=False)
    assert SOLUTION["question"] in messages and "image_url" not in messages


def test_reject_invalid_input_before_model_call(phone, monkeypatch):
    call = fake_model(monkeypatch, SOLUTION)
    assert phone.post("/api/v1/solve", data={"hint_text": "  "}).status_code == 422
    assert phone.post("/api/v1/solve", files={"image": ("x.png", b"not a photo", "image/png")}).status_code == 415
    call.assert_not_awaited()


@pytest.mark.parametrize("payload,status", [
    ({"status": "unreadable"}, 422),
    ({**SOLUTION, "steps": []}, 502),
    ({**SOLUTION, "steps": ["  "]}, 502),
    ({**SOLUTION, "answer": ""}, 502),
    ({**SOLUTION, "question": ""}, 502),
])
def test_unusable_result_never_returns_a_sample(phone, monkeypatch, payload, status):
    fake_model(monkeypatch, payload)
    response = phone.post("/api/v1/solve", data={"hint_text": "求周期"})
    assert response.status_code == status
    assert "detail" in response.json() and "answer" not in response.json()


def test_timeout_does_not_echo_credentials(phone, monkeypatch):
    fake_model(monkeypatch, {}).side_effect = TimeoutError("phone-secret")
    response = phone.post("/api/v1/solve", data={"hint_text": "求周期", "model_api_key": "phone-secret"})
    assert response.status_code == 504 and "phone-secret" not in response.text


def test_no_model_never_returns_a_template(phone, monkeypatch):
    monkeypatch.setenv("VLM_API_KEY", "")
    monkeypatch.setattr(vlm, "_get_client", lambda *args, **kwargs: None)
    response = phone.post("/api/v1/solve", data={"hint_text": "求周期"})
    assert response.status_code == 503 and "answer" not in response.json()
