"""Non-default values to check that the measured period is inferred from data."""
import math
import pytest
from app import pendulum_exam as lab
from app.schemas import PhysicsSceneDSL
from app.measurements import expand_mechanics
from app.validator import compute_theoretical_metrics
from app.vlm_service import _exam_plugin


def sample(**overrides):
    scene = PhysicsSceneDSL(scene_id="test", title="摆线与摆长", category="pendulum", problem_summary="单摆测 g")
    values = dict(first_pass=3, last_pass=43, elapsed_s=40, string_m=.99, zero_mm=-.01,
                  clamped_mm=19.99, dial_shift="down", dial_deg=4)
    data = {"measurements":dict(values, **overrides)}
    lab.prepare(scene,data)
    expand_mechanics(scene,data["measurements"])
    return scene


def test_timing():
    s=sample()
    assert _exam_plugin(s) is lab
    assert s.exam["diameter_mm"] == pytest.approx(20)
    assert s.exam["measured_length_m"] == pytest.approx(1)
    assert s.world.gravity == pytest.approx(math.pi**2)
    assert compute_theoretical_metrics(s)["small_angle_period_s"] == pytest.approx(2)
    assert "小于" in lab.guidance(s,{})
    assert lab.issue(s,"长度为 99 cm。",{})
    assert not lab.issue(s,"−0.010 mm，19.990 mm，直径20 mm，实际角小于4°，摆长1 m，周期2 s，g约9.87 m/s²。",{})
    assert lab.issue(s,"−0.010 mm，19.990 mm，直径20 mm，弧长变小，实际角小于4°，摆长1 m，周期2 s，g约9.87 m/s²。",{})
    assert "更靠近零刻线" in lab.guidance(sample(dial_shift='up'),{})


@pytest.mark.parametrize("bad",[dict(last_pass=3),dict(zero_mm=.1,clamped_mm=.03),
                                 dict(elapsed_s=0),dict(string_m=float('inf')),dict(first_pass=50)])
def test_invalid_measurements(bad):
    with pytest.raises(ValueError):
        sample(**bad)


def test_non_experiment():
    s=PhysicsSceneDSL(scene_id="demo",title="示例",category="pendulum",problem_summary="摆长 1 m")
    data={"measurements":{"angle_deg":5,"length_m":1}}
    lab.prepare(s,data)
    assert not s.exam and not lab.is_special(s)


def test_cross_reference_scale_with_sleeve():
    assert lab._ordered_labels([0,5,10],[26,14,13])==[10,5,0]
    assert lab._ordered_labels([15,20,25],[25,28,24])==[15,20,25]
    assert lab._ordered_labels([5,0,45],[])==[5,0,45]
    assert lab._interpolate([5,0,45],[-5.4,-.4,4.6],zero=True)==-.004
    assert lab._interpolate([15,10,5],[-6.3,-1.3,3.7],zero=False)==.087
    assert lab._interpolate([0,5,10],[-4.4,.6,5.6],zero=False)==.044
    with pytest.raises(ValueError):
        lab._interpolate([15,10,5],[-6.3,2,3.7],zero=False)
    with pytest.raises(ValueError):
        lab._interpolate([4,3],[-1,4],zero=True)
