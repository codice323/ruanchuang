"""Tests for two-sided horizontal statics."""
import pytest

from app.schemas import PhysicsSceneDSL, WorldConfig
from app.validator import compute_theoretical_metrics, validate_and_repair_scene
from app.lever_inverse import balance_guidance, expand_balance


@pytest.fixture
def lever():
    return PhysicsSceneDSL(scene_id="trial", title="水平杠杆", category="lever",
                           problem_summary="反求满足平衡条件的负载或位置", world=WorldConfig(gravity=10))


@pytest.mark.parametrize("data,expected", [
    (dict(left_weight_n=90, left_arm_m=1.5, right_arm_m=.9), [9, 1.5, 15, .9]),
    (dict(left_arm_m=1.5, right_arm_m=.9, right_kg=15), [9, 1.5, 15, .9]),
    (dict(left_kg=9, left_arm_m=1.5, right_kg=15), [9, 1.5, 15, .9]),
    (dict(left_weight_n=90, right_arm_m=.9, right_kg=15), [9, 1.5, 15, .9]),
    (dict(left_arm_m=1.5, right_arm_m=.9, reaction_n=260, beam_weight_n=20), [9, 1.5, 15, .9]),
    (dict(left_weight_n=90, left_arm_m=1.5, reaction_n=260, beam_weight_n=20), [9, 1.5, 15, .9]),
    (dict(right_weight_n=150, right_arm_m=.9, reaction_n=240), [9, 1.5, 15, .9]),
    (dict(left_kg=9, right_kg=15, left_arm_m=1.5, right_arm_m=.9), [9, 1.5, 15, .9]),
])
def test_balance_and_live_controls(lever, data, expected):
    expand_balance(lever, data)
    scene = validate_and_repair_scene(lever)
    a, b = [body for body in scene.bodies if body.id.startswith("load_")]
    assert [a.mass, -a.x, b.mass, b.x] == pytest.approx(expected)
    theory = compute_theoretical_metrics(scene)
    assert theory["net_torque_nm"] == 0
    assert theory["tilt_direction"] == "水平平衡"
    assert theory["load_1_torque_nm"] == -theory["load_2_torque_nm"] == 135
    assert sorted(c.current_value for c in scene.controls if c.property == "mass") == pytest.approx([9,15])
    guidance = balance_guidance(PhysicsSceneDSL.model_validate_json(scene.model_dump_json()), theory)
    assert "135 N·m" in guidance and "90 N" in guidance and "150 N" in guidance
    if data.get("beam_weight_n"):
        assert next(b for b in scene.bodies if b.id == "beam").mass == 2
        assert "260 N" in guidance and "20 N" in guidance
        assert not any("轻杆仿真质量" in n for n in scene.validation_notes)
    else:
        assert "240 N" in guidance
    a.mass *= .9
    assert balance_guidance(scene, compute_theoretical_metrics(scene)) == ""


@pytest.mark.parametrize("data", [
    {"left_arm_m":1, "right_arm_m":2},
    {"left_kg":1, "right_kg":3, "reaction_n":40},
    {"left_kg":1, "right_kg":3, "left_arm_m":2, "right_arm_m":1},
    {"left_kg":1, "right_kg":3, "left_arm_m":2, "reaction_n":41},
    {"right_weight_n":60, "left_arm_m":1, "reaction_n":59},
    {"left_kg":1, "left_weight_n":10, "right_kg":3, "left_arm_m":1},
    {"left_kg":2, "right_kg":1, "left_arm_m":3},
    {"left_kg":1, "right_kg":3, "left_arm_m":-2},
    {"left_kg":1, "right_kg":True, "left_arm_m":2},
    {"left_kg":1, "right_kg":"2", "left_arm_m":2},
    {"left_kg":1, "right_kg":2, "left_arm_m":float("nan")},
    {"left_kg":1, "right_kg":2, "left_arm_m":2, "unknown":1},
])
def test_invalid_or_nonunique(lever, data):
    with pytest.raises(ValueError):
        expand_balance(lever, data)
    assert not lever.bodies


def test_no_gravity_no_static_weight_inference(lever):
    lever.world.gravity=0
    with pytest.raises(ValueError):
        expand_balance(lever,dict(left_kg=1, right_kg=2, left_arm_m=1))


def test_forces_at_other_gravity(lever):
    lever.world.gravity = 9.81
    expand_balance(lever,dict(left_weight_n=70, left_arm_m=2, right_arm_m=1))
    theory=compute_theoretical_metrics(lever)
    assert theory["load_1_weight_n"] == 70
    assert theory["load_2_weight_n"] == 140
    assert theory["net_torque_nm"] == 0
