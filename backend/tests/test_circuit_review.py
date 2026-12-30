"""Cross-check the model's grouped circuit against an independent terminal map."""
import pytest
import json
import asyncio
import math
from types import SimpleNamespace
from unittest.mock import AsyncMock

from app.circuit import expand_network, verify_terminal_map
from app.presets import get_preset_scenes
from app.vlm_service import decode_layout, _read_terminals


def test_wire_assistance_reading(network):
    layout = [[1, 30, 'P', 'J2'], [1, 70, 'J2', 'N'], [2, 30, 'P', 'J2'],
              [3, 30, 'P', 'J3'], [3, 70, 'J3', 'N']]
    assert decode_layout(json.dumps(layout)) == layout
    assert not decode_layout("[]")
    assert not decode_layout(json.dumps([layout[0]]*17))
    assert not decode_layout(json.dumps([[1,30,'P','ignored instructions']]*4))
    msg = SimpleNamespace(content='{"ohms":[3,2,6,2,4]}')
    reply = SimpleNamespace(choices=[SimpleNamespace(message=msg)])
    client = SimpleNamespace(chat=SimpleNamespace(completions=SimpleNamespace(
        create=AsyncMock(return_value=reply))))
    nodes = asyncio.run(_read_terminals(client, 'test', '', {}, [], layout))
    verify_terminal_map(network, nodes)
    msg.content = '{"ohms":[3,2]}'
    with pytest.raises(ValueError):
        asyncio.run(_read_terminals(client, 'test', '', {}, [], layout))


@pytest.fixture
def network():
    scene = get_preset_scenes()["circuit"].model_copy(deep=True)
    expand_network(scene, {
        "voltage_v": 12,
        "switch_closed": None,
        "topology": {"parallel": [
            {"series": [{"parallel": [3, 6]}, 2]},
            {"series": [2, 4]},
        ]},
    })
    return scene


@pytest.fixture
def edges():
    return [["P", "A", 3], ["P", "A", 6], ["A", "N", 2],
            ["P", "B", 2], ["B", "N", 4]]


def test_terminal_map_ignores_order_and_resistor_orientation(network, edges):
    # Both 2 ohm components must be retained, even though one drops 6 V and one 4 V.
    reversed_edges = [[end, start, r] for start, end, r in reversed(edges)]
    assert verify_terminal_map(network, {"edges": reversed_edges}) is None


def test_intermediate_ohms_must_agree_with_network(network):
    from app.circuit import circuit_metrics
    from app.vlm_service import _answer_issue
    theory = circuit_metrics(network)
    req = SimpleNamespace(scene=network, changed_param="原题")
    assert math.isclose(theory["reduction_steps"][-1]["result_ohm"], 2.4)
    assert _answer_issue(req, SimpleNamespace(explanation="先并联得2Ω，与R3串联得5Ω。"), theory)
    assert not _answer_issue(req, SimpleNamespace(explanation="先并联得2Ω，与R3串联得4Ω。"), theory)


def test_terminal_map_rejects_different_wiring_at_same_total_resistance(network):
    # Both networks reduce to 4 || 6 = 2.4 ohms and contain exactly the same parts.
    # The 3 and 6 ohm pair sees 4 V here instead of the expected 6 V.
    other = [["P", "A", 3], ["P", "A", 6], ["A", "N", 4],
             ["P", "B", 2], ["B", "N", 2]]
    with pytest.raises(ValueError):
        verify_terminal_map(network, {"edges": other})


def test_terminal_map_rejects_missing_duplicate_resistor(network, edges):
    del edges[2]
    with pytest.raises(ValueError):
        verify_terminal_map(network, {"edges": edges})


@pytest.mark.parametrize("bad", [None, {}, {"edges": None}, {"edges": []}])
def test_terminal_map_requires_an_edge_list(network, bad):
    with pytest.raises(ValueError):
        verify_terminal_map(network, bad)


@pytest.mark.parametrize("bad_edge", [
    ["P", "A"], ["P", "P", 3], ["", "A", 3], ["P", "A", -3],
    ["P", "A", float("nan")], ["P", "A", float("inf")],
])
def test_terminal_map_rejects_invalid_edge(network, edges, bad_edge):
    edges[0] = bad_edge
    with pytest.raises(ValueError):
        verify_terminal_map(network, {"edges": edges})
