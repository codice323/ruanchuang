from types import SimpleNamespace
from fastapi.testclient import TestClient
import pytest

from app import main, vlm_service as vlm


@pytest.mark.parametrize("hint", ["", "请按要求识图"])
@pytest.mark.parametrize(("status", "code", "source", "message"), [
    (400, "Arrearage", "billing", "欠费"),
    (402, "Insufficient Balance", "billing", "余额不足"),
    (401, "Authentication Fails", "authentication", "身份验证"),
])
def test_provider_error_is_not_a_bad_picture_or_sample(monkeypatch, hint, status, code, source, message):
    calls = []
    async def denied(**kwargs):
        calls.append(1)
        err = RuntimeError("never print this provider diagnostic")
        err.status_code = status
        err.body = {"code": code}
        raise err

    class Client:
        chat = SimpleNamespace(completions=SimpleNamespace(create=denied))
        async def close(self):
            pass

    monkeypatch.setattr(vlm, "_get_client", lambda: Client())
    with TestClient(main.app) as web:
        result = web.post("/api/v1/analyze", files={"image": ("q.jpg", b"\xff\xd8\xff12345\xff\xd9", "image/jpeg")},
                          data={"hint_text": hint})
    assert len(calls) == 1
    assert result.status_code == 503
    assert result.headers['x-physsnap-source'] == source
    assert message in result.json()["detail"]
    assert "diagnostic" not in result.text
    assert "bodies" not in result.text


def test_thinking_switch_is_scoped_to_provider(monkeypatch):
    monkeypatch.delenv("VLM_ENABLE_THINKING", raising=False)
    assert vlm._provider_options("https://api.deepseek.com") == {"extra_body": {"thinking": {"type": "disabled"}}}
    assert vlm._provider_options("https://dashscope.aliyuncs.com/compatible-mode/v1") == {"extra_body": {"enable_thinking": False}}
    assert vlm._provider_options("https://example.org/api.deepseek.com") == {}
    monkeypatch.setenv("VLM_ENABLE_THINKING", "true")
    assert vlm._provider_options("https://api.deepseek.com/v1") == {"extra_body": {"thinking": {"type": "enabled"}}}
