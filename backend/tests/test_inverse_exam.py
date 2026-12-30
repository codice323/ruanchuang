"""Offline coverage for reconstructing mechanics from quantities visible in an exam."""
import math

import pytest

from app.inverse import guidance, resolve
from app.schemas import PhysicsSceneDSL, WorldConfig


def scene(category):
    return PhysicsSceneDSL(scene_id="exam", title="反求条件", category=category,
                           problem_summary="由图示量反求初态", world=WorldConfig(gravity=10))


def test_projectile_mark_is_not_landing():
    item = scene("projectile")
    givens = dict(flight_time_s=3, target_time_s=2, target_x_m=14, direction="left")
    assert resolve(item, givens) == dict(height_m=45, speed_ms=7, direction="left")
    restored = PhysicsSceneDSL.model_validate_json(item.model_dump_json())
    assert restored.exam == dict(flight_time_s=3, target_time_s=2, target_x_m=14)
    assert "14 m" in guidance(restored, {"range_m": 21})


def test_projectile_legacy_time_uses_custom_gravity():
    item = scene("projectile")
    item.world.gravity = 1.6
    result = resolve(item, dict(time_s=2, height_m=None, speed_ms=3))
    assert result == dict(height_m=3.2, speed_ms=3)
    assert item.exam == {"flight_time_s": 2}


def test_spring_energy_and_relaxed_length_are_independent():
    item = scene("spring")
    result = resolve(item, dict(mass_kg=1, axis="vertical", stiffness_n_m=50,
                                energy_j=1, rest_length_m=.4))
    assert result == dict(mass_kg=1, axis="vertical", stiffness_n_m=50, amplitude_m=.2)
    assert item.exam == dict(energy_j=1, rest_length_m=.4)


@pytest.mark.parametrize("side, angle", [("left", -60), ("right", 60)])
def test_pendulum_from_height(side, angle):
    item = scene("pendulum")
    result = resolve(item, dict(length_m=1.6, rise_m=.8, side=side))
    assert result["angle_deg"] == pytest.approx(angle)
    assert item.exam == dict(rise_m=.8, side=side)


def test_incline_from_kinetic_friction():
    item = scene("inclined_plane")
    result = resolve(item, dict(friction=.75, mass_kg=5, constant_speed=True,
                                speed_ms=.15, distance_m=2))
    assert result["angle_deg"] == pytest.approx(math.degrees(math.atan(.75)))
    assert item.exam == dict(speed_ms=.15, distance_m=2, constant_speed=True)
    metrics = {"angle_deg": result["angle_deg"], "weight_n": 50}
    assert "-60 J" in guidance(item, metrics)


def test_incline_without_constant_speed_does_not_infer_friction():
    data = dict(angle_deg=30, mass_kg=1)
    item = scene("inclined_plane")
    assert resolve(item, data) == data
    assert item.exam == {}
    assert resolve(item, dict(**data, constant_speed=True))["friction"] == pytest.approx(1 / math.sqrt(3))


@pytest.mark.parametrize("side, known", [
    ("left", {"left_kg": 6}), ("left", {"right_kg": 4}),
    ("right", {"left_kg": 4}), ("right", {"right_kg": 6}),
])
def test_atwood_mass_from_fall(side, known):
    item = scene("pulley")
    result = resolve(item, dict(**known, descending=side, fall_time_s=2, impact_speed_ms=4))
    assert result == (dict(left_kg=6, right_kg=4) if side == "left" else dict(left_kg=4, right_kg=6))


@pytest.mark.parametrize("known", [{"left_vx": 3}, {"right_vx": -1}])
def test_equal_masses_exchange_velocities_from_final_energies(known):
    item = scene("collision")
    result = resolve(item, dict(**known, left_kg=2, right_kg=2, left_after_j=1, right_after_j=9,
                                left_after_direction="left", right_after_direction="right"))
    assert result == dict(left_kg=2, right_kg=2, left_vx=3, right_vx=-1, restitution=1)


@pytest.mark.parametrize("known", [{"left_after": 1}, {"right_after": 3}])
def test_one_final_velocity_suffices_for_restitution(known):
    result = resolve(scene("collision"), dict(**known, left_kg=1, right_kg=1, left_vx=4, right_vx=0))
    assert result["restitution"] == pytest.approx(.5)


@pytest.mark.parametrize("category, data", [
    ("projectile", dict(flight_time_s=2, height_m=10)),
    ("projectile", dict(height_m=10, target_time_s=2, target_x_m=12)),
    ("projectile", dict(height_m=10, target_time_s=1, target_x_m=12, speed_ms=9)),
    ("projectile", dict(flight_time_s=float("inf"))),
    ("spring", dict(energy_j=2, stiffness_n_m=0)),
    ("spring", dict(energy_j=-2, stiffness_n_m=40)),
    ("spring", dict(axis="vertical", fixed_end="left")),
    ("pendulum", dict(length_m=.5, rise_m=.6, side="left")),
    ("pendulum", dict(length_m=.5, rise_m=.1)),
    ("inclined_plane", dict(constant_speed=True, friction=.1, angle_deg=45)),
    ("pulley", dict(descending="right", left_kg=1, fall_time_s=2)),
    ("pulley", dict(descending="right", left_kg=1, fall_time_s=2, impact_speed_ms=20)),
    ("pulley", dict(descending="left", left_kg=2, right_kg=3, fall_time_s=2, impact_speed_ms=4)),
])
def test_inconsistent_or_ambiguous_observations(category, data):
    with pytest.raises(ValueError):
        resolve(scene(category), data)


@pytest.mark.parametrize("velocities", [
    dict(left_vx=2, right_vx=0, left_after_j=1),
    dict(left_vx=2, right_vx=0, left_after_j=1, left_after_direction="left", left_after=0),
    dict(left_vx=2, left_after=0),
    dict(left_vx=0, right_vx=2, left_after=2),
    dict(left_vx=2, right_vx=0, left_after=0, right_after=1),
    dict(left_vx=2, right_vx=0, left_after=0, restitution=.5),
    dict(left_vx=2, right_vx=0, left_after=-1),
])
def test_impossible_collision_or_missing_information(velocities):
    with pytest.raises(ValueError):
        resolve(scene("collision"), dict(left_kg=1, right_kg=1, **velocities))
