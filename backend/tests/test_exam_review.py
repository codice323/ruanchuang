"""Integrity checks for independent reads and numerical validation of exam responses."""
import pytest
from app import vlm_service as v
from app.circuit_exam import _strip_singletons, loop_topology


@pytest.mark.parametrize('failure,code,source,word', [
    ('budget',504,'timeout','超时'), ('sdk',504,'timeout','超时'), ('connect',503,'connection','网络')
])
def test_upload_distinguishes_service_failures(monkeypatch, failure, code, source, word):
    import httpx
    from types import SimpleNamespace
    from fastapi.testclient import TestClient
    from app import main

    async def interrupted(**kwargs):
        if failure == 'budget':
            raise TimeoutError("private diagnostic")
        error = v.APITimeoutError if failure == 'sdk' else v.APIConnectionError
        raise error(request=httpx.Request("POST","https://private.example.org"))

    class Client:
        chat = SimpleNamespace(completions=SimpleNamespace(create=interrupted))
        async def close(self):
            pass

    monkeypatch.setattr(v, "_get_client", lambda: Client())
    with TestClient(main.app) as client:
        reply = client.post("/api/v1/analyze", data={"hint_text":"仅根据这张图识别一道完整物理题"},
                            files={"image": ("q.jpg", b"\xff\xd8\xff12345\xff\xd9", "image/jpeg")})
    assert reply.status_code == code and reply.headers["x-physsnap-source"] == source
    assert word in reply.json()["detail"] and 'private' not in reply.text and "bodies" not in reply.text


@pytest.mark.parametrize("text,ok",[
    ("小角近似周期为2.837 s。非线性周期为3.046 s。", True),
    ("小角近似周期为2.837 s。真实周期为2.837 s。", False),
    ("实际周期为5 s。", False),
])
def test_period_models_are_not_interchangeable(text, ok):
    data=dict(initial_angle_deg=60, nonlinear_period_s=3.046, small_angle_period_s=2.837)
    assert (not v._numeric_issue("pendulum",text,data))==ok


def test_small_amplitude_with_nonlinear_correction():
    metrics=dict(initial_angle_deg=-6,small_angle_period_s=2.84,nonlinear_period_s=2.842)
    assert not v._numeric_issue("pendulum","小角周期为2.84 s，非线性修正后周期约为2.842 s。",metrics)
    assert v._numeric_issue("pendulum","周期为2.852 s。",metrics)


def test_local_resistance_is_checked_against_its_group():
    metrics=dict(equivalent_resistance_ohm=16,reduction_steps=[dict(operation='并联',result_ohm=6)])
    assert not v._numeric_issue("circuit","并联电阻的等效电阻为6Ω，总等效电阻为16Ω",metrics)
    assert v._numeric_issue("circuit","并联电阻的等效电阻为5Ω",metrics)
    assert v._numeric_issue("circuit","总等效电阻为6Ω",metrics)


@pytest.mark.parametrize("text,ok", [
    ("串联为 14 Ω＋6 Ω＝20 Ω，再与另一电阻串联为 20 Ω + 5 Ω = 25 Ω。", True),
    ("串联为14Ω＋6Ω＝21Ω。", False),
    ("串联得19Ω。", False),
    ("并联为25Ω∥25Ω≈12.5Ω。", True),
])
def test_circuit_reduction_checks_result_instead_of_first_operand(monkeypatch, text, ok):
    from types import SimpleNamespace
    scene = SimpleNamespace(category="circuit", problem_summary="求总功率")
    req = SimpleNamespace(changed_param="原题", scene=scene)
    steps = [dict(operation="串联",result_ohm=20), dict(operation="串联",result_ohm=25),
             dict(operation="并联",result_ohm=12.5)]
    monkeypatch.setattr(v, "_branch_targets", lambda *args: [])
    monkeypatch.setattr(v, "_mentor_guidance", lambda *args: "")
    assert (not v._answer_issue(req, SimpleNamespace(explanation=text), {"reduction_steps":steps})) == ok


def test_redundant_outer_group_does_not_change_connections():
    raw={"series":[{"parallel":[20,35]}]}
    assert _strip_singletons(raw)==raw["series"][0]
    assert "series" in raw
    assert _strip_singletons({"series":[3,{"parallel":[10,25]}]})=={"series":[3,{"parallel":[10,25]}]}


@pytest.mark.parametrize('bad',['', 'null','0','[]','{}','[["A",10]]','[[-1,90]]','[[2,65],[2,65]]',
                                '[[true,10]]','[[3,101]]','[[4,2.2]]','[[1,1,1]]'])
def test_meter_positions_constrained(bad):
    assert v.decode_meter_positions(bad)==[]


def test_accept_valid_positions():
    assert v.decode_meter_positions('[[1, 25], [2, 22]]')==[[1,25],[2,22]]


def test_ring_can_have_adjacent_terminals():
    raw = dict(edges=[["N","P",14],["N","J2",5],["P","J1",4],["J2","J1",2]])
    assert loop_topology(raw,"14Ω 5Ω 4Ω 2Ω")=={"parallel":[14,{"series":[4,2,5]}]}
    with pytest.raises(ValueError):
        loop_topology(raw,"14Ω 5Ω 4Ω 20Ω")


def test_ring_opposite_terminals_and_dangling_node():
    raw = dict(edges=[["N","A",2],["A","P",3],["P","B",7],["N","B",11]])
    assert loop_topology(raw,"")=={"parallel":[{"series":[3,2]},{"series":[7,11]}]}
    raw["edges"].pop()
    with pytest.raises(ValueError):
        loop_topology(raw,"")


def test_stray_loop_rejected():
    raw = dict(edges=[["P","N",2],["N","P",3],["A","B",7],["B","A",11]])
    with pytest.raises(ValueError):
        loop_topology(raw,"")


@pytest.mark.parametrize('text', ['本题不能说受力平衡','物体并未受力平衡','本物块并非合力为零'])
def test_negative_equilibrium_language(text):
    assert not v._claims_balance(text)
    assert v._claims_balance(text + "。物体受力平衡。")


@pytest.mark.parametrize('wall,start,side', [('left','negative','左'), ('right','positive','右')])
def test_direction_of_horizontal_compression(wall,start,side):
    from app.schemas import PhysicsSceneDSL, Spring
    opposite = '右' if side == '左' else '左'
    s = PhysicsSceneDSL(scene_id="spring", title="压缩", category="spring",
                        problem_summary=f"将物块向{opposite}压缩再松手", exam={"fixed_end":wall},
                        motion=Spring(mass_kg=2,stiffness_n_m=50,amplitude_m=.1,
                                      start='negative' if start=='positive' else 'positive'))
    assert v._compression_conflict(s)
    v._apply_wall(s,wall)
    assert s.motion.start==start and f"向{side}压缩" in s.problem_summary
    assert not v._compression_conflict(s)
    s.motion.axis="vertical"
    assert not v._compression_conflict(s)
