from __future__ import annotations

import asyncio
import json
import math
from types import SimpleNamespace

from app.presets import get_preset_scenes
from app.schemas import ExplainRequest, ParameterControl, PhysicsBody, PhysicsJoint, PhysicsSceneDSL
from app.validator import compute_theoretical_metrics, validate_and_repair_scene
from app.vlm_service import (
    analyze_physics_problem,
    explain_parameter_change,
    extract_json_payload,
    get_model_routing_info,
)


def test_presets_pass_validation_cleanly():
    presets = get_preset_scenes()
    assert len(presets) == 6
    for category, scene in presets.items():
        validated = validate_and_repair_scene(scene.model_copy(deep=True))
        assert validated.category == category
        assert validated.validation_notes == [], (
            f"Preset {category} unexpectedly triggered repair notes: {validated.validation_notes}"
        )


def test_validator_repairs_invalid_mechanics_and_geometry():
    broken = PhysicsSceneDSL(
        scene_id="broken_pulley",
        title="损坏滑轮测试",
        category="pulley",
        problem_summary="测试自动修复",
        bodies=[
            PhysicsBody(
                id="block_a",
                label="A",
                shape="box",
                body_type="dynamic",
                x=-2.5,  # misaligned from ground_anchor_a (-0.75)
                y=1.0,
                mass=0.0,  # invalid for dynamic
                color="invalid_color",
            ),
            PhysicsBody(
                id="block_b",
                label="B",
                shape="box",
                body_type="dynamic",
                x=2.5,
                y=1.0,
                mass=3.0,
            ),
        ],
        joints=[
            PhysicsJoint(
                id="pulley_rope",
                type="pulley",
                body_a="block_a",
                body_b="block_b",
                ground_anchor_a=(-0.75, 3.2),
                ground_anchor_b=(0.75, 3.2),
            ),
            PhysicsJoint(
                id="bad_joint",
                type="distance",
                body_a="block_a",
                body_b="missing_body",
            ),
        ],
        controls=[
            ParameterControl(
                id="bad_ctrl",
                label="无效滑块",
                target_id="missing_body",
                property="mass",
                min_value=1.0,
                max_value=5.0,
                current_value=2.0,
            )
        ],
    )

    repaired = validate_and_repair_scene(broken)
    a = next(b for b in repaired.bodies if b.id == "block_a")
    b = next(b for b in repaired.bodies if b.id == "block_b")
    assert a.mass == 1.0
    assert a.color == "#3B82F6"
    assert math.isclose(a.x, -0.75, abs_tol=1e-3)
    assert math.isclose(b.x, 0.75, abs_tol=1e-3)
    assert len(repaired.joints) == 1
    assert len(repaired.controls) == 0
    assert len(repaired.validation_notes) >= 5


def test_validator_repairs_pendulum_distance_and_circuit_netlist():
    pendulum = get_preset_scenes()["pendulum"].model_copy(deep=True)
    bob = next(b for b in pendulum.bodies if b.id == "bob")
    bob.x, bob.y = 3.0, 0.0  # distance 4.24m != 2.5m
    repaired_p = validate_and_repair_scene(pendulum)
    repaired_bob = next(b for b in repaired_p.bodies if b.id == "bob")
    assert math.isclose(math.hypot(repaired_bob.x - 0.0, repaired_bob.y - 3.0), 2.5, abs_tol=0.01)

    broken_circuit = PhysicsSceneDSL(
        scene_id="broken_circuit",
        title="损坏电路",
        category="circuit",
        engine="mechanics_2d",
        problem_summary="测试电路自愈",
        circuit_netlist="r 100 100 200 100 0 0",  # missing voltage source & zero ohms
    )
    repaired_c = validate_and_repair_scene(broken_circuit)
    assert repaired_c.engine == "circuit_js"
    assert repaired_c.circuit_netlist is not None
    assert "v 160 320 160 160" in repaired_c.circuit_netlist


def test_theoretical_metrics_accuracy():
    presets = get_preset_scenes()
    incline_m = compute_theoretical_metrics(presets["inclined_plane"])
    expected_a = 9.8 * (math.sin(math.radians(30)) - 0.25 * math.cos(math.radians(30)))
    assert math.isclose(incline_m["theoretical_accel_ms2"], expected_a, abs_tol=0.01)

    pulley_m = compute_theoretical_metrics(presets["pulley"])
    assert math.isclose(pulley_m["theoretical_accel_ms2"], (3 - 2) * 9.8 / 5, abs_tol=0.01)

    pendulum_m = compute_theoretical_metrics(presets["pendulum"])
    assert math.isclose(
        pendulum_m["small_angle_period_s"], 2 * math.pi * math.sqrt(2.5 / 9.8), abs_tol=0.01
    )


def test_extract_json_payload_handles_markdown_fences():
    raw = '好的，以下是建模结果：\n```json\n{"scene_id": "s1"}\n```\n请查收。'
    assert json.loads(extract_json_payload(raw)) == {"scene_id": "s1"}


class _FakeCompletions:
    def __init__(self, responses: list[str]):
        self._responses = list(responses)
        self.calls = 0
        self.models_called: list[str] = []

    async def create(self, **kwargs):
        idx = min(self.calls, len(self._responses) - 1)
        self.calls += 1
        self.models_called.append(kwargs.get("model", ""))
        return SimpleNamespace(
            choices=[SimpleNamespace(message=SimpleNamespace(content=self._responses[idx]))]
        )


def test_vlm_self_repair_retry_loop():
    valid_json = get_preset_scenes()["pendulum"].model_dump_json()
    fake_completions = _FakeCompletions(
        responses=[
            '{"scene_id": "bad"}',  # Missing required fields -> triggers ValidationError
            f"```json\n{valid_json}\n```",  # Repaired on second attempt
        ]
    )
    fake_client = SimpleNamespace(
        chat=SimpleNamespace(completions=fake_completions)
    )

    scene = asyncio.run(
        analyze_physics_problem(
            hint_text="单摆实验",
            fallback_category="pendulum",
            client=fake_client,
            max_retries=2,
        )
    )
    assert fake_completions.calls == 2
    assert scene.category == "pendulum"
    assert any("自愈闭环" in note for note in scene.validation_notes)


def test_explain_local_fallback_includes_theory(monkeypatch):
    monkeypatch.delenv("VLM_API_KEY", raising=False)
    req = ExplainRequest(
        scene=get_preset_scenes()["inclined_plane"],
        changed_param="将斜面倾角从 30° 调整为 45°",
        telemetry={"primary_accel_ms2": 5.1},
    )
    reply = asyncio.run(explain_parameter_change(req, client=None))
    assert "30°" in reply.explanation
    assert "解析公式参考" in reply.explanation


def test_qwen_dual_model_routing(monkeypatch):
    monkeypatch.delenv("VLM_MODEL", raising=False)
    monkeypatch.delenv("MENTOR_MODEL", raising=False)
    monkeypatch.delenv("VLM_BASE_URL", raising=False)
    routing = get_model_routing_info()
    assert routing["vlm_model"] == "qwen3-vl-plus"
    assert routing["mentor_model"] == "qwen-flash"

    fake_completions = _FakeCompletions(
        responses=['{"explanation": "倾角增大导致下滑分力增大。", "next_suggestion": "尝试调节摩擦因数。"}']
    )
    fake_client = SimpleNamespace(chat=SimpleNamespace(completions=fake_completions))
    req = ExplainRequest(
        scene=get_preset_scenes()["inclined_plane"],
        changed_param="将斜面倾角从 30° 调整为 45°",
        telemetry={"primary_accel_ms2": 5.1},
    )
    reply = asyncio.run(explain_parameter_change(req, client=fake_client))
    assert fake_completions.models_called == ["qwen-flash"]
    assert "下滑分力" in reply.explanation

