"""Extra givens for single-source resistor questions. No changes to ordinary networks."""
import math
import re
from collections import defaultdict

from app.circuit import circuit_metrics, expand_network
from app.schemas import PhysicsSceneDSL


CIRCUIT_PROMPT = """
若只给电阻网络的总输入电流而未给端电压，network 用 total_current_a（安培）代替 voltage_v。
按电流进入、离开的两个端点沿线追踪所有支路，不能猜电压。串联电池组电压按极性相加。
按文字指定的开关状态建模，未指定则看图；无开关填 switch_closed=null。
理想电流表是导线。若问支路电流表示数，network 增加 ammeter_ohms，列出在表处汇合的各路各一个电阻的欧姆数值；
判断表位置：假想将表断开，仍可独自流通的路径全部排除。只保留必须经表的各路，选取沿导线直接接到表的电阻。
同一串联路径只能选一个，不能把不经过该表的支路算入。标称值须能唯一定位。干路表读总电流，无需加字段。
保留原题所有已知量、所求量和开关状态，不能把推导值当作已知。
""".strip()


def loop_topology(raw, transcript):
    """Follow both P-to-N paths of a single ring. Reject branches, gaps and stray cycles."""
    edges = raw.get("edges", [])
    neighbours = defaultdict(list)
    if not 3 <= len(edges) <= 16:
        raise ValueError("端点数量超出单环网络范围")
    labels = {float(v) for v in re.findall(r"(\d+(?:\.\d+)?)\s*(?:Ω|欧姆)", transcript)}
    inventory = set()
    for index, (a, b, value) in enumerate(edges):
        if a == b or not _positive(value) or value < 1:
            raise ValueError("请核对电阻端点及单位")
        neighbours[a].append((b, index, value))
        neighbours[b].append((a, index, value))
        inventory.add(value)
    if labels and labels != inventory:
        raise ValueError("独立复读与题面欧姆数值不一致，请重新核实各个标注")
    if not {"P","N"}.issubset(neighbours) or any(len(n)!=2 for n in neighbours.values()):
        raise ValueError("不符合单环两端接线条件")
    used = set()
    paths = []
    for entry in neighbours["P"]:
        chain = []
        node, edge, value = entry
        while True:
            if edge in used:
                raise ValueError("支路没有通向输出端")
            used.add(edge)
            chain.append(value)
            if node == "N":
                break
            node, edge, value = next(x for x in neighbours[node] if x[1] != edge)
        paths.append(chain[0] if len(chain) == 1 else {"series":chain})
    if len(used) != len(edges):
        raise ValueError("存在未连接到端口的元件")
    return {"parallel":paths}


def _positive(value):
    return type(value) in (int, float) and 0 < value <= 1e12


def _meter_indices(scene, ohms):
    if (not isinstance(ohms, list) or not 1 <= len(ohms) <= 36
            or not all(_positive(x) for x in ohms) or len(set(ohms)) != len(ohms)):
        raise ValueError("ammeter_ohms 需要一组互不重复的正阻值")
    values = [float(p[6]) for line in scene.circuit_netlist.splitlines()
              if (p := line.split()) and p[0].lower() == "r"]
    indices = []
    for value in ohms:
        matches = [i for i, r in enumerate(values, 1) if math.isclose(value, r, rel_tol=5e-6)]
        if len(matches) != 1 or matches[0] in indices:
            raise ValueError("电流表对应的阻值不存在或有同值电阻，无法唯一定位支路")
        indices.append(matches[0])
    return indices


def _check_paths(raw, indices):
    # Both expand_network variants emit resistor IDs in depth-first, left-to-right order.
    # Two marked leaves must diverge at a parallel split, never a series junction.
    tree = raw.get("topology")
    if tree is None:
        tree = {"series": [{"parallel": group} for group in raw["stages_ohm"]]}
    cursor = 0

    def visit(node):
        nonlocal cursor
        if not isinstance(node, dict):
            cursor += 1
            return cursor in indices
        op, children = next(iter(node.items()))
        count = sum(visit(child) for child in children)
        if op == "series" and count > 1:
            raise ValueError("电流表重复计入同一串联路径，每路仅选一个电阻")
        return count > 0

    visit(tree)


def exam_circuit_metrics(scene: PhysicsSceneDSL, theory: dict) -> dict:
    """Use solved branch currents, including live telemetry or an open switch."""
    info = getattr(scene, "exam", {}) or {}
    if not info.get("ammeter_ohms") or "total_current_a" not in theory:
        return {}
    indices = _meter_indices(scene, info["ammeter_ohms"])
    reading = math.fsum(theory[f"r{i}_current_a"] for i in indices)
    if reading > theory["total_current_a"] * (1 + 1e-7):
        raise ValueError("支路电流表示数超过干路电流，请核对接线")
    return {"ammeter_current_a": reading, "ammeter_indices": indices}


def _strip_singletons(node, depth=0):
    """An outer series/parallel group with only one child changes no connections."""
    if not isinstance(node, dict) or len(node) != 1 or depth > 20:
        return node
    op, children = next(iter(node.items()))
    if op not in ("series", "parallel") or not isinstance(children, list):
        return node
    items = [_strip_singletons(child, depth+1) for child in children]
    return items[0] if len(items) == 1 and isinstance(items[0], dict) else {op: items}


def expand_exam_network(scene: PhysicsSceneDSL, raw: dict):
    """Validate and solve the optional current constraints before publishing a scene."""
    if isinstance(raw, dict) and "topology" in raw:
        raw = {**raw, "topology": _strip_singletons(raw["topology"])}
    if not isinstance(raw, dict) or not ({"total_current_a", "ammeter_ohms"} & raw.keys()):
        return expand_network(scene, raw)
    net = dict(raw)
    given = net.pop("total_current_a", None)
    meter = net.pop("ammeter_ohms", None)
    candidate = scene.model_copy(deep=True)
    info = {}
    if "total_current_a" in raw:
        if not _positive(given) or net.get("switch_closed") is False:
            raise ValueError("给定总电流须为正数，且电路必须连通")
        info["total_current_a"] = given
        if net.get("voltage_v") is None:
            probe = scene.model_copy(deep=True)
            expand_network(probe, {**net, "voltage_v": 1.0})
            resistance = circuit_metrics(probe)["equivalent_resistance_ohm"]
            voltage = given * resistance
            if not 0 < voltage <= 240:
                raise ValueError("总电流和电阻反算的电压超出 0 至 240 V 支持范围，请核对单位")
            net["voltage_v"] = voltage
            info["derived_voltage_v"] = voltage
            candidate.validation_notes.append(
                f"原题总电流 {given:g} A，等效电阻 {resistance:.7g} Ω，反算端电压 {voltage:.7g} V。"
                "等效电压只适用于原始工作点，调阻时仿真保持电压不变。")
    expand_network(candidate, net)
    solved = circuit_metrics(candidate)
    if given is not None and not math.isclose(solved["total_current_a"], given, rel_tol=1e-5):
        raise ValueError("总电流与电源电压、等效电阻不一致，请核对原始数据")
    if "ammeter_ohms" in raw:
        indices = _meter_indices(candidate, meter)
        _check_paths(net, indices)
        info["ammeter_ohms"] = list(meter)
        candidate.exam = info
        info.update(exam_circuit_metrics(candidate, solved))
        labels = "、".join(f"R{i}" for i in indices)
        candidate.validation_notes.append(
            f"理想电流表测 {labels} 所在各路电流之和，原题示数 {info['ammeter_current_a']:.7g} A。")
    for key in ("circuit_netlist", "bodies", "joints", "controls", "key_formulas", "validation_notes"):
        setattr(scene, key, getattr(candidate, key))
    scene.exam = info


def exam_circuit_guidance(scene: PhysicsSceneDSL, theory: dict) -> str:
    info = getattr(scene, "exam", {}) or {}
    if scene.category != "circuit" or not info or "total_current_a" not in theory:
        return ""
    parts = []
    if "derived_voltage_v" in info:
        parts.append(f"题给总电流 {info['total_current_a']:.7g} A，未给电压。"
                     f"原题先化简电阻，用 U = I总 R总 反算两端电压 {info['derived_voltage_v']:.7g} V。"
                     "不要把推导的电压说成题给条件，调阻时仿真保持电压不变。")
    reading = exam_circuit_metrics(scene, theory)
    if reading:
        ids = reading["ammeter_indices"]
        currents = " + ".join(f"I(R{i})" for i in ids)
        values = " + ".join(f"{theory[f'r{i}_current_a']:.7g}" for i in ids)
        parts.append(f"电流表只计经过它的电流，按原图在汇合处用节点电流守恒。"
                     f"示数 = {currents} = ({values}) A = {reading['ammeter_current_a']:.7g} A。"
                     f"干路总电流为 {theory['total_current_a']:.7g} A，注意区分。")
    if not parts:
        return ""
    return "".join(parts) + "逐项解答所有设问并注明单位，有选择题时列出匹配选项。"
