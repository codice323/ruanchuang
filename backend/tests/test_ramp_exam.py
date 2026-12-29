"""Tests use different angles and ratios than the original image examples."""
import pytest
from app import inverse, ramp_exam as r
from app.measurements import expand_mechanics
from app.schemas import PhysicsSceneDSL
from app.validator import compute_theoretical_metrics


def run(cat, summary, **measures):
    scene = PhysicsSceneDSL(scene_id="x", title="test", category=cat, problem_summary=summary, world={"gravity":10})
    data = {"measurements": measures, "observed_text":summary}
    r.prepare(scene, data)
    expand_mechanics(scene, inverse.resolve(scene, data["measurements"]))
    return scene, r.adjust_metrics(scene, compute_theoretical_metrics(scene))


def test_incline_from_rest_given_sine():
    scene, m = run("inclined_plane","从静止下滑，sin53°=0.8，求重力冲量和机械能损失。",
                   angle_deg=53, friction=.5, mass_kg=2, distance_m=10, speed_ms=0)
    assert scene.exam["speed_ms"] == 0
    assert m['sliding_accel_ms2'] == pytest.approx(5)
    assert m['gravity_impulse_ns'] == pytest.approx(40)
    assert m['energy_loss_j'] == pytest.approx(60)
    assert not r.issue(scene,"重力冲量 40 N·s，方向竖直向下。机械能损失 60 J。",m)
    assert r.issue(scene,"冲量40 N·s 沿斜面，60 J。",m)
    assert r.issue(scene,"冲量40 N·s 竖直向下，损失55 J。",m)


def test_angle_change():
    scene, m = run("inclined_plane","由静止开始，cos53°=0.6",angle_deg=53,friction=0,mass_kg=1)
    assert m['sliding_accel_ms2'] == pytest.approx(8)
    assert r.adjust_metrics(scene,dict(m,angle_deg=30))["sliding_accel_ms2"] == pytest.approx(5)


@pytest.mark.parametrize("bad",[.1,1,2,True,float("inf")])
def test_reject_bad_sin(bad):
    with pytest.raises(ValueError):
        run("inclined_plane","由静止下滑",angle_deg=53,friction=.5,mass_kg=1,sin_theta=bad)


def test_unrelated_angle():
    scene, m = run("inclined_plane","由静止下滑，sin37°=0.6",angle_deg=53,friction=.5,mass_kg=1)
    assert 'sin_theta' not in scene.exam
    assert m['sliding_accel_ms2'] != 5


@pytest.mark.parametrize('args', [dict(left_kg=2,right_kg=6),dict(left_factor=2,right_factor=6,drop_symbol="h")])
def test_symbolic_pulley(args):
    scene, m = run("pulley","定滑轮两端质量为2m和6m，由静止下落高度h，求速度。",**args)
    assert scene.exam['symbolic_mass'] and m['acceleration_ratio'] == pytest.approx(.5)
    assert not r.issue(scene,"由静止 v=√(gh)，绳张力向上、重力向下。",m)
    assert r.issue(scene,"左侧2kg，v=√(gh)。",m)
    assert r.issue(scene,"右侧重力向上，v=√(gh)。",m)
    assert r.issue(scene,"v=√(2gh)",m)


def test_other_ratio():
    scene, m = run("pulley","定滑轮两端质量为4m和m，由静止下落高度h，求速度。",left_factor=4,right_factor=1)
    assert m["speed_formula"] == "√((6/5)gh)"
    assert not r.issue(scene,"v=√((6/5)gh)",m)


def test_regular_numeric_pulley():
    scene, m = run("pulley","定滑轮两端质量为2 kg、4 kg，下落高度 h 后求速率。",left_kg=2,right_kg=4)
    assert not r.is_special(scene)
    assert 'speed_formula' not in m
