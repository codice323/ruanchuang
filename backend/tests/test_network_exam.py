"""Test independent diagrams, not merged placeholders, and limits of contact networks."""
import pytest

from app import network_exam as n
from app.circuit import circuit_metrics
from app.circuit_exam import expand_exam_network
from app.schemas import PhysicsSceneDSL


def make(net, statement="电路"):
    s = PhysicsSceneDSL(category="circuit",scene_id="case", title="网络",problem_summary=statement)
    raw = {"network":net}
    n.prepare(s,raw)
    expand_exam_network(s,raw["network"])
    return s,n.adjust_metrics(s,circuit_metrics(s))


def dual(**kw):
    return dict(kind="dual_circuit",parallel_total_a=.8,parallel_i1_a=.6,
                series_voltage_v=12,series_u2_v=9) | kw


def contact(**kw):
    return dict(kind="contact_range",a_ohm=20,b_ohm=5,at_ohm=15,
                min_ohm=0,max_ohm=15,voltage_v=40) | kw


def test_dual_non_unique_r():
    s,m = make(dual())
    assert m["parallel_i2_a"] == pytest.approx(.2)
    assert m["series_u1_v"] == 3
    assert m["r1_current_a"] == pytest.approx(.6)
    assert m["r2_current_a"] == pytest.approx(.2)
    assert m["total_voltage_v"] == pytest.approx(1.8)
    assert s.exam["series_voltage_v"] == 12
    assert not n.issue(s,"图甲并联得0.2 A；图乙串联得3 V",m)
    assert n.issue(s,"图甲并联得0.2 A；图乙串联得4 V",m)
    assert "示例" in str(s.validation_notes)


def test_opposite_pair_and_scaled_electric_potential():
    s,m = make(dual(parallel_i2_a=.2,parallel_i1_a=None,
                    series_u1_v=.5,series_u2_v=None,series_voltage_v=2))
    assert m["series_u2_v"] == pytest.approx(1.5)
    assert m["r1_current_a"] == pytest.approx(.6)
    assert m["r1_ohm"] >= 1
    assert not n.issue(s,"并联得0.6A，串联得1.5V",m)


def test_range():
    s,m = make(contact())
    assert m["range_min_ohm"] == 4
    assert m["range_max_ohm"] == 10
    assert m["r2_power_w"] == pytest.approx(20)
    assert m["equivalent_resistance_ohm"] == pytest.approx(10)
    assert not n.issue(s,"总电阻为4~10Ω，负载功率为20W",m)
    assert n.issue(s,"总电阻为4~12Ω，负载功率为20W",m)
    assert n.issue(s,"总电阻为4~10Ω，负载功率为40W",m)
    live = n.adjust_metrics(s,circuit_metrics(s,{"resistors":{"R3":{"ohms":5}}}))
    assert live["r2_power_w"] == pytest.approx(80)
    assert live["b_power_w"] == pytest.approx(20)


def test_contact_working_point_zero():
    s,m = make(contact(at_ohm=0))
    assert m["equivalent_resistance_ohm"] == pytest.approx(4)
    assert "r3_power_w" not in m
    assert m["b_power_w"] == pytest.approx(320)


@pytest.mark.parametrize('raw',[dual(parallel_i1_a=0),dual(series_u2_v=2),dual(parallel_i2_a=.1),
                               contact(min_ohm=-1),contact(at_ohm=18),contact(b_ohm=False),
                               contact(voltage_v=float("inf")),contact(max_ohm=0)])
def test_invalid_data(raw):
    with pytest.raises(ValueError):
        make(raw)


def test_ordinary_is_not_overridden():
    s,m = make({"voltage_v":5,"switch_closed":True,"topology":{"parallel":[10,20]}})
    assert not n.is_special(s) and not n.issue(s,"",m) and not n.guidance(s,m)
    assert m["total_current_a"] == pytest.approx(.75)


def test_refuse_to_merge_diagrams_or_drop_contact_range():
    regular = {"voltage_v":5,"switch_closed":True,"topology":{"series":[{"parallel":[1,1]},1]}}
    with pytest.raises(ValueError, match='dual_circuit'):
        make(regular,"图甲并联电流表再将电阻改接图乙串联电压表")
    with pytest.raises(ValueError, match='contact_range'):
        make(regular,"并联虚接总电阻范围及功率")
