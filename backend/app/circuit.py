"""Single DC source with ideal wires/switches. Coordinates identify junctions as in Dart."""
import math
import re
import unicodedata

from pydantic import BaseModel, Field, StrictBool

from app.schemas import PhysicsSceneDSL


class SeriesCircuit(BaseModel):
    voltage_v: float = Field(gt=0, le=240)
    resistors_ohm: list[float] = Field(min_length=1, max_length=6)
    switch_closed: StrictBool | None


class ResistorNetwork(BaseModel, extra="forbid"):
    voltage_v: float = Field(gt=0, le=240)
    stages_ohm: list[list[float]] | None = Field(default=None, min_length=1, max_length=6)
    topology: dict | None = None
    switch_closed: StrictBool | None


def _expand_tree(scene, net):
    """Each subtree has two top terminals. Inset rails keep nested junctions separate."""
    lines = ["$ 1 0.000005 10.20027730826997 50 5 43 5e-11",
             f"v 160 448 160 160 0 0 40 {net.voltage_v:.12g} 0 0 0.5"]
    count = 0

    def wire(x, y, end, bottom):
        lines.append(f"w {x} {y} {end} {bottom} 0")

    def draw(node, left, right, top, bottom, depth):
        nonlocal count
        if depth > 6 or right-left < 4 or bottom-top < 4:
            raise ValueError("电路嵌套过密，无法生成可靠的网表")
        if type(node) in (int, float) and 1 <= node <= 1e12:
            count += 1
            if count > 16:
                raise ValueError("嵌套网络最多支持 16 个电阻")
            lines.append(f"r {left} {top} {right} {top} 0 {node:.12g}")
            return node
        if not isinstance(node, dict) or set(node) not in ({"series"}, {"parallel"}):
            raise ValueError("节点必须是 ≥1Ω 数字、series 或 parallel")
        mode, children = next(iter(node.items()))
        if not isinstance(children, list) or not 2 <= len(children) <= 16:
            raise ValueError("每个串并联分组需要 2 至 16 项")
        n = len(children)
        if mode == "series":
            xs = [left + (right-left)*i//n for i in range(n+1)]
            return sum(draw(child, xs[i], xs[i+1], top, bottom, depth+1)
                       for i, child in enumerate(children))
        a, b = left+4, right-4
        wire(left, top, a, top)
        wire(b, top, right, top)
        ys = [top + (bottom-top)*i//n for i in range(n+1)]
        conductance = 0
        for i, child in enumerate(children):
            if i:
                for x in (a, b):
                    wire(x, ys[i-1], x, ys[i])
            conductance += 1/draw(child, a, b, ys[i], ys[i+1], depth+1)
        return 1/conductance

    expected = draw(net.topology, 160, 480, 160, 432, 0)
    wire(480, 160, 480, 448)
    lines.append("w 480 448 160 448 0" if net.switch_closed is None
                 else f"s 480 448 160 448 0 {int(not net.switch_closed)} false")
    scene.circuit_netlist = "\n".join(lines)
    scene.bodies, scene.joints, scene.controls = [], [], []
    scene.key_formulas = ["并联 1/R = Σ(1/Rᵢ)", "串联 R = ΣRᵢ", "I = U/R", "P = UI"]
    solved = circuit_metrics(scene, {"switch_closed": True})
    if solved["state"] != "通路" or not math.isclose(
            expected, solved["equivalent_resistance_ohm"], rel_tol=1e-7):
        raise ValueError("串并联化简与节点分析不一致，请检查电路")
    scene.validation_notes.append("按嵌套串并联生成网表，已核对闭合时等效电阻")


def expand_network(scene: PhysicsSceneDSL, raw):
    """Series of stages, each a parallel bank. All junctions are wire endpoints."""
    net = ResistorNetwork.model_validate(raw)
    stages = net.stages_ohm
    if (stages is None) == (net.topology is None):
        raise ValueError("stages_ohm 和 topology 必须二选一")
    if stages is None:
        return _expand_tree(scene, net)
    if any(not 1 <= len(stage) <= 6 for stage in stages):
        raise ValueError("每段需要 1 至 6 条电阻支路")
    if any(not 1 <= r <= 1e12 for stage in stages for r in stage):
        raise ValueError("电阻须为有限的正阻值且不小于 1 Ω")
    if all(len(stage) == 1 for stage in stages):
        expand_series_circuit(scene, dict(voltage_v=net.voltage_v,
                              resistors_ohm=[stage[0] for stage in stages], switch_closed=net.switch_closed))
        return
    # Keep adjacent parallel banks on separate rails to avoid drawing wires twice.
    lines = ["$ 1 0.000005 10.20027730826997 50 5 43 5e-11",
             f"v 160 448 160 160 0 0 40 {net.voltage_v:.12g} 0 0 0.5"]
    step = 288 / len(stages)
    end = 160
    for i, stage in enumerate(stages):
        start = 176 + round(i*step)
        lines.append(f"w {end} 160 {start} 160 0")
        end = 176 + round((i+1)*step) - 12
        for j, r in enumerate(stage):
            y = 160 + 48*j
            if j:
                for x in (start, end):
                    lines.append(f"w {x} {y-48} {x} {y} 0")
            lines.append(f"r {start} {y} {end} {y} 0 {r:.12g}")
    lines.extend([f"w {end} 160 480 160 0", "w 480 160 480 448 0"])
    lines.append("w 480 448 160 448 0" if net.switch_closed is None
                 else f"s 480 448 160 448 0 {int(not net.switch_closed)} false")
    scene.circuit_netlist = "\n".join(lines)
    scene.bodies, scene.joints, scene.controls = [], [], []
    scene.key_formulas = ["并联 1/R = Σ(1/Rᵢ)", "串联 R总 = ΣR段", "闭合时 I = U/R总"]
    scene.validation_notes.append("按同节点并联支路分组生成电路网表")


def voltage_profile(network: PhysicsSceneDSL):
    """Normalized branch readings, independent of netlist order and source voltage."""
    m = circuit_metrics(network, {"switch_closed": True, "total_voltage_v": 1})
    if m["state"] != "通路":
        raise ValueError("节点复核未形成通路，请追踪电池 P、N 端的导线")
    values = [float(line.split()[6]) for line in network.circuit_netlist.splitlines()
              if line.strip() and line.split()[0].lower() == "r"]
    return sorted((r, round(abs(m[f"r{i}_voltage_v"]), 9)) for i, r in enumerate(values, 1))


def verify_terminal_map(scene: PhysicsSceneDSL, raw: dict) -> None:
    """Check the constructed network against a separate reading of wire endpoints.

    Compare each resistor's voltage magnitude under a unit source. An equal
    equivalent resistance alone does not guarantee the same branch currents.
    """
    edges = raw.get("edges") if isinstance(raw, dict) else None
    if not isinstance(edges, list) or not 1 <= len(edges) <= 16:
        raise ValueError("请按题图列出各个电阻的两个端点")
    points = {"P": 1, "N": 0}
    lines = ["v 0 0 1 0 0 0 40 1 0 0 0.5"]
    for e in edges:
        if (not isinstance(e, list) or len(e) != 3 or
                not all(isinstance(x, str) and re.fullmatch(r"[A-Za-z0-9_]{1,12}", x) for x in e[:2]) or
                e[0] == e[1] or type(e[2]) not in (float, int) or not 1 <= e[2] <= 1e12):
            raise ValueError("端点表应包含两个不同节点名及以欧姆计的有效阻值")
        a, b = (points.setdefault(x, len(points)) for x in e[:2])
        lines.append(f"r {a} 0 {b} 0 0 {e[2]:.12g}")
    probe = scene.model_copy(update={"circuit_netlist": "\n".join(lines)})

    if voltage_profile(scene) != voltage_profile(probe):
        raise ValueError("独立读图的节点表与分支电压不符。请沿导线复核每个端点，特别是中途汇合的局部并联。"
                         "P、N 表示电池两端，第三项为欧姆值：" + str(edges))


def verify_branch_text(scene, text):
    """Independent cross-check for explicitly enumerated branches across the source."""
    if not text:
        return False
    s = re.sub(r"\s+", "", unicodedata.normalize("NFKC", text))
    if not re.search(r"(?:两|二|2)条并联支路", s):
        return False
    chunks = re.split(r"第?[一二12]条支路|支路[一二12]", s)
    if len(chunks) != 3 or "串联" in chunks[0]:
        return False
    branches, values = [], []
    for chunk in chunks[1:]:
        chunk = re.split(r"[。?？]|求|计算", chunk)[0]
        rs = [float(v) for v in re.findall(r"(\d+(?:\.\d+)?)(?:Ω|欧姆)", chunk)]
        if not rs or "并联" in chunk or (len(rs) > 1 and "串联" not in chunk):
            return False
        values.extend(rs)
        branches.append(rs[0] if len(rs) == 1 else {"series": rs})
    parts = [l.split() for l in scene.circuit_netlist.splitlines() if l.strip()]
    if any(p[0].lower() == "s" for p in parts):
        return False
    actual = [float(p[6]) for p in parts if p[0].lower() == "r"]
    if sorted(values) != sorted(actual):
        raise ValueError("逐支路核对电阻个数和阻值，不能合并或漏读")
    if any(c in s for c in ("编号", "R1", "R2")):
        return False
    measurements = circuit_metrics(scene)
    rebuilt = scene.model_copy(deep=True)
    expand_network(rebuilt, dict(voltage_v=measurements["total_voltage_v"],
                                 switch_closed=None, topology={"parallel": branches}))
    target = circuit_metrics(rebuilt)
    def signature(metrics, resistors):
        return sorted((r, round(metrics[f"r{i}_voltage_v"], 8)) for i, r in enumerate(resistors, 1))
    if signature(target, values) == signature(measurements, actual):
        return False
    scene.circuit_netlist = rebuilt.circuit_netlist
    scene.key_formulas = rebuilt.key_formulas
    scene.validation_notes.append("按明确列出的两条并联支路重新接线，已核对电阻清单与分压")
    return True


def check_network_description(scene, description):
    """Check independent textual claims against the actual connected network, switch closed."""
    # An ideal ammeter in series with the main wire is not a series resistor.
    description = re.sub(r"串联(?:在|于)?(?:干路|主路|干线|主干路)(?:上)?的?(?:电流表|安培表)", "", description)
    description = re.sub(r"(?:电流表|安培表)(?:[A-Za-z])?串联(?:在|于)?(?:干路|主路|干线|主干路)", "", description)
    if "并联" not in description and "混联" not in description and "串联" not in description:
        return
    parts = [line.split() for line in scene.circuit_netlist.splitlines() if line.strip()]
    resistors = [float(p[6]) for p in parts if p[0].lower() == "r"]
    if len(resistors) < 2 or sum(p[0].lower()=="s" for p in parts) > 1:
        return
    metrics = circuit_metrics(scene, {"switch_closed": True})
    if metrics["state"] != "通路":
        raise ValueError("闭合后电路仍不连通，请按节点核对网表")
    req = metrics["equivalent_resistance_ohm"]
    series = math.isclose(req, sum(resistors))
    parallel = math.isclose(req, 1/sum(1/r for r in resistors))
    says_p = "并联" in description or "混联" in description
    says_s = "串联" in description or "混联" in description
    if says_p and not says_s and not parallel:
        raise ValueError("摘要描述纯并联，但并非所有支路均承受电源电压。请追踪每个电阻的两个端点，纯并联输出 network.stages_ohm 的单个内层数组，不要直接生成坐标。若有串联段请明确写为混联")
    if says_s and not says_p and not series:
        raise ValueError("摘要描述纯串联但电阻之和与等效电阻不符。请按节点分组，区分纯串联与混联")
    if (series and says_p) or (parallel and says_s):
        raise ValueError("网表与题干的串并联描述冲突。按导线追踪节点，将同一对节点间的电阻放在 stages_ohm 的同一组")
    for i in range(1,len(resistors)+1):
        if says_p and not says_s and not math.isclose(metrics[f"r{i}_voltage_v"], metrics["total_voltage_v"]):
            raise ValueError("纯并联各支路的电压必须等于电源电压，请检查悬空端点")


def expand_series_circuit(scene: PhysicsSceneDSL, description: dict):
    """Create a single return path. In particular, never place a wire across the switch."""
    series = SeriesCircuit.model_validate(description)
    parts = ["$ 1 0.000005 10.20027730826997 50 5 43 5e-11",
             f"v 160 352 160 160 0 0 40 {series.voltage_v:g} 0 0 0.5"]
    start = 160
    for i, ohms in enumerate(series.resistors_ohm, 1):
        if not 1 <= ohms <= 1e12:
            raise ValueError("请核对电阻单位及数值")
        end = 160 + round(i*320 / len(series.resistors_ohm))
        parts.append(f"r {start} 160 {end} 160 0 {ohms:g}")
        start = end
    parts.append("w 480 160 480 352 0")
    if series.switch_closed is None:
        parts.append("w 480 352 160 352 0")
    else:
        parts.append(f"s 480 352 160 352 0 {int(not series.switch_closed)} false")
    scene.circuit_netlist = "\n".join(parts)
    scene.bodies, scene.joints, scene.controls = [], [], []
    scene.key_formulas = ["R总 = ΣRᵢ", "闭合时 I = U/R总"]
    scene.validation_notes.append("根据图中串联元件生成单回路网表")


def _positive(value):
    return isinstance(value, (float, int)) and not isinstance(value, bool) and 0 < value <= 1e12


def _reduction(resistors, root, terminals, steps):
    """Reduce parallel edges and degree-two internal nodes, retaining netlist IDs."""
    edges = [(frozenset((root(a), root(b))), f"R{i}({r:g}Ω)")
             for i, (a, b, r) in enumerate(resistors, 1)]
    ohms = {expr: r for (_, expr), (_, _, r) in zip(edges, resistors)}

    def combine(names, parallel):
        values = [ohms[name] for name in names]
        symbol = " ∥ " if parallel else " + "
        expr = "(" + symbol.join(names) + ")"
        value = 1 / sum(1/r for r in values) if parallel else sum(values)
        ohms[expr] = value
        steps.append({"operation":"并联" if parallel else "串联",
                      "inputs_ohm":values, "result_ohm":value})
        return expr

    while len(edges) > 1:
        groups = {}
        for ends, expr in edges:
            groups.setdefault(ends, []).append(expr)
        if len(groups) < len(edges):
            edges = [(ends, names[0] if len(names) == 1 else combine(names, True))
                     for ends, names in groups.items()]
            continue
        incident = {}
        for i, (ends, _) in enumerate(edges):
            for x in ends - terminals:
                incident.setdefault(x, []).append(i)
        pair = next((ids for ids in incident.values() if len(ids) == 2), None)
        if not pair:
            return ""
        i, j = pair
        b, right = edges.pop(j)
        a, left = edges[i]
        edges[i] = (a ^ b, combine([left, right], False))
    return edges[0][1] if edges[0][0] == terminals else ""


def circuit_metrics(scene: PhysicsSceneDSL, telemetry: dict | None = None) -> dict:
    """Solve only the energized component. Never infer a result for an unsupported netlist."""
    data = telemetry or {}
    lines = [line.split() for line in (scene.circuit_netlist or "").splitlines()
             if line.strip() and not line.lstrip().startswith(("#", "$"))]
    if not lines or len(lines) > 128:
        raise ValueError("需要 1 至 128 个直流元件")
    switches = sum(p[0].lower() == "s" for p in lines)
    parents = {}

    def root(point):
        while point in parents:
            point = parents[point]
        return point

    source = None
    resistors = []
    for parts in lines:
        code = parts[0].lower()
        try:
            coords = tuple(map(float, parts[1:5]))
            a, b = coords[:2], coords[2:]
            if len(coords) != 4 or a == b or not all(map(math.isfinite, coords)):
                raise ValueError
            if code == "v":
                if source or float(parts[6]) != 0:
                    raise ValueError
                voltage = data.get("total_voltage_v", float(parts[8]))
                if not _positive(voltage) or voltage > 240:
                    raise ValueError
                source = a, b, voltage
            elif code == "r":
                ohms = float(parts[6])
                values = data.get("resistors")
                entry = values.get(f"R{len(resistors)+1}") if isinstance(values, dict) else None
                if isinstance(entry, dict):
                    ohms = entry.get("ohms", ohms)
                if not _positive(ohms) or ohms < 1:
                    raise ValueError
                resistors.append((a, b, ohms))
            elif code in ("w", "s"):
                closed = True
                if code == "s":
                    if parts[6] not in ("0", "1"):
                        raise ValueError
                    closed = parts[6] == "0"
                    if switches == 1 and isinstance(data.get("switch_closed"), bool):
                        closed = data["switch_closed"]
                if closed and root(a) != root(b):
                    parents[root(a)] = root(b)
            else:
                raise ValueError
        except (IndexError, ValueError, OverflowError) as exc:
            raise ValueError("检查 v/r/s/w 网表坐标、电压、开关和阻值，仅支持单直流源及 ≥1Ω 电阻") from exc

    if not source or not resistors:
        raise ValueError("电路至少需要一个直流电源和一个电阻")
    neg, pos, voltage = source
    neg, pos = root(neg), root(pos)
    if neg == pos:
        raise ValueError("电源被短接，无法计算理想短路电流")
    graph = {}
    for a, b, ohms in resistors:
        a, b = root(a), root(b)
        if a != b:
            graph.setdefault(a, []).append((b, 1 / ohms))
            graph.setdefault(b, []).append((a, 1 / ohms))
    reachable = {pos}
    pending = [pos]
    while pending:
        for other, _ in graph.get(pending.pop(), []):
            if other not in reachable:
                reachable.add(other)
                pending.append(other)
    def component_metrics(volts):
        # Passive components disconnected from the source have no current.
        result = {}
        for i, (a, b, ohms) in enumerate(resistors, 1):
            drop = abs(volts.get(root(a), 0.0) - volts.get(root(b), 0.0))
            result[f"r{i}_voltage_v"] = drop
            result[f"r{i}_current_a"] = drop / ohms
            result[f"r{i}_power_w"] = drop**2 / ohms
        return result

    if neg not in reachable:
        return {"state": "断路", "total_voltage_v": voltage, "total_current_a": 0.0,
                **component_metrics({}),
                "total_power_w": 0.0, "equivalent_resistance_ohm": "∞"}

    # Kirchhoff current equations with known potentials at the two terminals.
    nodes = sorted(reachable - {pos, neg})
    indices = {node: i for i, node in enumerate(nodes)}
    n = len(nodes)
    rows = [[0.0] * (n + 1) for _ in nodes]
    for i, node in enumerate(nodes):
        for other, conductance in graph[node]:
            rows[i][i] += conductance
            if other == pos:
                rows[i][-1] += conductance * voltage
            elif other != neg:
                rows[i][indices[other]] -= conductance
    for i in range(n):
        pivot = max(range(i, n), key=lambda k: abs(rows[k][i]))
        rows[i], rows[pivot] = rows[pivot], rows[i]
        if abs(rows[i][i]) < 1e-15:
            raise ValueError("电路方程无稳定解")
        rows[i] = [v / rows[i][i] for v in rows[i]]
        for k in range(n):
            if k != i and rows[k][i]:
                rows[k] = [v - rows[k][i] * x for v, x in zip(rows[k], rows[i])]
    volts = {pos: voltage, neg: 0.0, **{node: rows[i][-1] for i, node in enumerate(nodes)}}
    current = sum((voltage - volts[b]) * c for b, c in graph[pos])
    if current <= 0 or not math.isfinite(current):
        raise ValueError("无法稳定求解电流")
    parts = component_metrics(volts)
    if not math.isclose(sum(parts[f"r{i+1}_power_w"] for i in range(len(resistors))),
                        voltage * current, rel_tol=1e-6):
        raise ValueError("各电阻耗散功率之和与电源功率不符，请检查数量级")
    steps = []
    reduction = (_reduction(resistors, root, {neg, pos}, steps) if all(
        root(a) != root(b) and root(a) in reachable for a, b, _ in resistors) else "")
    return {"state": "通路", "total_voltage_v": voltage, "total_current_a": current,
            "connection": reduction, "reduction_steps": steps if reduction else [],
            **parts,
            "total_power_w": voltage * current, "equivalent_resistance_ohm": voltage / current}
