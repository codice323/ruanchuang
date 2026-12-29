"""Deterministic Atwood checks. Keep inferred gravity distinct from stated givens."""
import pytest
from app.inverse import resolve, guidance
from app.schemas import PhysicsSceneDSL
from app.measurements import expand_mechanics
from app.validator import compute_theoretical_metrics


def pulley(summary, transcript="", **measurements):
    scene = PhysicsSceneDSL(category="pulley", scene_id="exercise",
                            title="Atwood", problem_summary=summary)
    if not measurements:
        measurements = dict(left_kg=4, right_kg=3)
    values = resolve(scene, measurements, transcript=transcript)
    expand_mechanics(scene, values)
    metrics = compute_theoretical_metrics(scene)
    return scene, values, metrics, guidance(scene, metrics)


@pytest.mark.parametrize("summary,transcript", [
    ("求加速度大小（证明为10/7 m/s²）及张力", ""),
    ("求加速度及张力", "Show that the magnitude of the acceleration is 10/7 m s^-2."),
    ("证明加速度为1.429 m/s²", ""),
])
def test_proof_compares_two_conventions(summary, transcript):
    s, _, m, advice = pulley(summary, transcript)
    assert s.world.gravity == 10
    assert m["theoretical_accel_ms2"] == pytest.approx(10/7, abs=.001)
    assert m["theoretical_tension_n"] == pytest.approx(240/7, abs=.001)
    assert s.exam["pulley_proof_matches"]
    assert "假设" in advice and "消去张力" in advice


def test_explicit_g_cannot_be_changed_to_match_a_conclusion():
    s, _, _, advice = pulley("证明加速度为 10/7 m/s²", "Take g = 9.81 m/s².")
    assert s.world.gravity == 9.81
    assert not s.exam["pulley_proof_matches"]
    assert "矛盾" in advice and "明确给出" in advice


def test_do_not_fit_an_arbitrary_gravity_or_change_an_ordinary_task():
    s, _, _, advice = pulley("证明加速度为 18/7 m/s²")
    assert s.world.gravity == 9.8
    assert "矛盾" in advice
    s, _, _, _ = pulley("求加速度，备选 10/7 m/s²")
    assert s.world.gravity == 9.8
    assert not s.exam
    s, _, _, _ = pulley("证明加速度为 1.40 m/s²")
    assert s.world.gravity == 9.8
    assert s.exam["pulley_proof_matches"]


@pytest.mark.parametrize("summary,expected_g,word", [
    ("已知重力加速度为 12 m/s²，求上升侧质量", 12, "明确给出"),
    ("求上升侧质量", 9.8, "假设"),
])
def test_unknown_mass_names_the_assumption(summary, expected_g, word):
    s, v, m, advice = pulley(summary, left_kg=8, descending="left", impact_speed_ms=6, fall_time_s=3)
    assert s.world.gravity == expected_g
    assert v["right_kg"] == pytest.approx(8*(expected_g-2)/(expected_g+2))
    assert m["theoretical_tension_n"] == pytest.approx(8*(expected_g-2))
    assert word in advice and "a=v/t" in advice and "T=M(g−a)=m(g+a)" in advice
