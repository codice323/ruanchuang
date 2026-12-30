"""Offline checks for measured graph phases and projectile inverse data."""
import math

import pytest

from app import motion_exam, inverse, motion
from app.schemas import PhysicsSceneDSL


def build(cat, **measurements):
    scene = PhysicsSceneDSL(scene_id="a", title="a", category=cat, problem_summary="试题")
    scene.world.gravity = 10
    data = {"measurements": measurements}
    motion_exam.prepare(scene, data)
    p = inverse.resolve(scene, data["measurements"])
    scene.motion = motion.MODELS[cat].model_validate(p)
    motion.prepare_motion(scene)
    return scene


def test_two_jets():
    scene = build("projectile", cup_height_m=.1, lower_hole_m=.3, upper_hole_m=.55, target_x_m=.3)
    assert scene.motion.height_m == pytest.approx(.2)
    assert scene.motion.speed_ms == pytest.approx(1.5)
    assert scene.exam["water_level_m"] == pytest.approx(.75)
    assert scene.exam["upper_speed_ms"] == pytest.approx(1)
    assert scene.exam["flow_factor"] == pytest.approx(.5)
    assert motion_exam.issue(scene, "水面高度 80 cm", {})
    assert not motion_exam.issue(scene, "初速 1.5 m/s，水面距桌面高度 75 cm", {})
    assert motion_exam.issue(scene, "初速 1.5 m/s，水面到杯口高度 75 cm，水面到桌面高度为 85 cm", {})


def test_invalid_order():
    with pytest.raises(ValueError):
        build("projectile", cup_height_m=.1, lower_hole_m=.05, upper_hole_m=.55, target_x_m=.3)


@pytest.mark.parametrize("start,sign", [("cross_negative",-1),("cross_positive",1)])
def test_graph_crossing(start, sign):
    scene = build("spring", axis="vertical", positive_axis="up", graph_start=start,
                  period_s=4, amplitude_m=.1, query_time_s=2)
    assert scene.bodies[0].vy == pytest.approx(sign*.05*math.pi)
    assert scene.bodies[0].y == 0
    assert scene.exam["demo_scale"]
    assert motion.metrics(scene)["period_s"] == pytest.approx(4)
    points = motion.trajectory(scene, 5)["points"]
    assert points[1]["displacement_m"] == pytest.approx(sign*.1)
    assert points[2]["velocity_ms"] == pytest.approx(-sign*.05*math.pi)
    assert points[2]["accel_ms2"] == pytest.approx(0,abs=1e-12)
    assert "向上" in motion_exam.guidance(scene,{})


def test_peak_with_derived_mass():
    scene = build("spring", axis="horizontal", positive_axis="left", graph_start="negative_peak",
                  period_s=math.tau, amplitude_m=.1, stiffness_n_m=2)
    assert scene.motion.mass_kg == 2 and scene.bodies[0].x == pytest.approx(.1)
    assert not scene.exam["demo_scale"]


def test_graph_ambiguity():
    with pytest.raises(ValueError):
        build("spring", positive_axis="up", graph_start="unknown", period_s=.2, amplitude_m=.1)


def test_compare_actual_option_text():
    s=build("spring", positive_axis="up", graph_start="cross_positive", period_s=4, amplitude_m=.03)
    s.exam["graph_options"]="A.振幅为3cm；B.周期为5s；C.t=2s时速度为负的最大值；D.t=2s时加速度为正的最大值"
    assert motion_exam._judgments(s)==dict(A=True,B=False,C=True,D=False)
    assert motion_exam.issue(s,"A项正确，B项正确，C项错误，D项错误",{})
    assert not motion_exam.issue(s,"故选AC",{})
