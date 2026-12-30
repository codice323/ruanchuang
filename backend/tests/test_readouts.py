"""Offline theory API checks for the interactive examples."""
import math

import pytest
from fastapi.testclient import TestClient

from app.circuit import expand_series_circuit
from app.lever import expand_lever
from app.main import app
from app.presets import get_preset_scenes


@pytest.mark.parametrize("category,expected", [
    ("pulley", "合力"), ("pendulum", "初始张力"), ("lever", "初始合力矩"),
    ("collision", "冲量"), ("circuit", "R1 两端电压"),
])
def test_offline_explanation_uses_metrics(category, expected, monkeypatch):
    monkeypatch.setenv("VLM_API_KEY", "")
    scene = get_preset_scenes()[category].model_dump(mode="json")
    with TestClient(app) as client:
        res = client.post("/api/v1/explain", json={"scene": scene, "changed_param": "核对读数"})
    assert res.status_code == 200, res.text
    assert expected in res.json()["explanation"]


def theory(scene):
    with TestClient(app) as client:
        res = client.post("/api/v1/theory", json=scene.model_dump(mode="json"))
    assert res.status_code == 200, res.text
    return res.json()


@pytest.mark.parametrize("a,b", [(3, 5), (5, 3), (4, 4)])
def test_pulley_force_balance(a, b):
    scene = get_preset_scenes()["pulley"]
    scene.world.gravity = 9.8
    first, second = [x for x in scene.bodies if x.body_type == "dynamic"]
    first.mass, second.mass = a, b
    m = theory(scene)
    assert m["weight_a_n"] == pytest.approx(a*9.8)
    assert m["weight_b_n"] == pytest.approx(b*9.8)
    assert m["net_force_a_n"] == pytest.approx(m["theoretical_tension_n"] - a*9.8)
    assert m["net_force_b_n"] == pytest.approx(m["theoretical_tension_n"] - b*9.8)
    assert m["net_force_a_n"]/a == pytest.approx(-m["net_force_b_n"]/b)


@pytest.mark.parametrize("angle", [0, 5, -10])
def test_pendulum_extremes(angle):
    scene = get_preset_scenes()["pendulum"]
    scene.world.gravity = 9.8
    rope = scene.joints[0]
    bodies = {b.id: b for b in scene.bodies}
    pivot, bob = bodies[rope.body_a], bodies[rope.body_b]
    rope.length, bob.mass = .2, .5
    r = math.radians(angle)
    bob.x = pivot.x + rope.anchor_a[0] + .2*math.sin(r)
    bob.y = pivot.y + rope.anchor_a[1] - .2*math.cos(r)
    m = theory(scene)
    assert m["small_angle_frequency_hz"] == pytest.approx(7/(2*math.pi), abs=.00051)
    assert m["weight_n"] == 4.9
    assert m["initial_tension_n"] == pytest.approx(4.9*math.cos(r), abs=.00051)
    assert m["initial_tangential_force_n"] == pytest.approx(-4.9*math.sin(r), abs=.00051)
    assert m["bottom_tension_n"] == pytest.approx(4.9*(3-2*math.cos(r)), abs=.00051)
    assert m["bottom_speed_ms"] == pytest.approx(math.sqrt(3.92*(1-math.cos(r))), abs=.00051)


@pytest.mark.parametrize("right", [2, 1.5, 1])
def test_lever_loads(right):
    scene = get_preset_scenes()["lever"]
    scene.world.gravity = 9.8
    expand_lever(scene, [dict(label="A", arm_m=-1, mass_kg=3),
                         dict(label="B", arm_m=right, mass_kg=2)])
    m = theory(scene)
    assert m["load_1_weight_n"] == 29.4 and m["load_2_weight_n"] == 19.6
    assert m["load_1_torque_nm"] == 29.4
    assert m["load_2_torque_nm"] == pytest.approx(-19.6*right)
    assert m["net_torque_nm"] == pytest.approx(29.4-19.6*right)


@pytest.mark.parametrize("e", [0, .5, 1])
def test_collision_invariants(e):
    scene = get_preset_scenes()["collision"]
    a, b = [x for x in scene.bodies if x.body_type == "dynamic"]
    a.mass, b.mass, a.vx, b.vx = 3, 1, 4, 0
    a.restitution = b.restitution = e
    m = theory(scene)
    assert m["impulse_a_ns"] == -m["impulse_b_ns"] == -3*(1+e)
    assert m["initial_momentum_kgms"] == m["final_momentum_kgms"] == 12
    assert m["initial_kinetic_energy_j"] == 24
    assert m["final_kinetic_energy_j"] == 24-6*(1-e**2)
    assert m["kinetic_energy_loss_j"] == 6*(1-e**2)


@pytest.mark.parametrize("closed", [True, False])
def test_series_readings(closed):
    scene = get_preset_scenes()["circuit"]
    expand_series_circuit(scene, dict(voltage_v=24, resistors_ohm=[4, 6], switch_closed=closed))
    m = theory(scene)
    assert m["r1_voltage_v"] == pytest.approx(9.6 if closed else 0)
    assert m["r2_voltage_v"] == pytest.approx(14.4 if closed else 0)
    assert m["r1_current_a"] == pytest.approx(m["total_current_a"])
    assert m["r1_power_w"] + m["r2_power_w"] == pytest.approx(m["total_power_w"])


def test_parallel_and_isolated_resistors():
    scene = get_preset_scenes()["circuit"]
    scene.circuit_netlist = ("v 0 0 1 0 0 0 40 12\nr 0 0 1 0 0 100\n"
                             "r 1 0 0 0 0 200\nr 2 0 3 0 0 10")
    m = theory(scene)
    assert m["r1_voltage_v"] == m["r2_voltage_v"] == 12
    assert m["r1_current_a"] == pytest.approx(.12)
    assert m["r2_current_a"] == pytest.approx(.06)
    assert m["r3_power_w"] == 0
