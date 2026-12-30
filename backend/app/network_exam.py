"""Two independent circuit configurations, or a branch with variable contact resistance."""

import math
import re
import unicodedata


GUIDE = """
以下两种电路题仍用 category=circuit，但特殊 network 直接写已知读数，代替 topology 和 stages_ohm，不能杜撰阻值：
① 同一对未知定值电阻，图甲并联给干路电流和一支路电流，图乙串联给总电压和其中一个电压：
network 用 kind="dual_circuit", parallel_total_a, parallel_i1_a（若只已知 R2 电流，改用 parallel_i2_a）,
series_voltage_v, series_u2_v（若只已知 R1 电压，改用 series_u1_v）。沿电压表两个端点确认并联在哪个电阻上。
两图供电独立。只填已知原始量，不填空格答案。题中有电表读数时按开关已闭合处理。
② 两负载并联，只有其中一支串入虚接点或可变接触电阻，求总电阻范围及该支负载功率：
network 用 kind="contact_range", voltage_v, a_ohm（独立支路负载）, b_ohm（与接触点串联的负载）,
min_ohm, max_ohm（接触电阻下限和上限）, at_ohm（题目求功率时指定的接触阻值）。接触点示意放大框不是额外元件。
以上字段使用数字，单位依次按 A、V、Ω 换算。其余电路沿用常规格式。
""".strip()


def _get(raw, key, low=0.0, high=1e12):
    v = raw.get(key)
    if type(v) not in (int, float) or not low <= v <= high:
        raise ValueError(f"请核实电路的 {key}，只填原图中给出的非负数值并换算单位")
    return float(v)


def _pair(raw, total, k1, k2):
    present = [key for key in [k1, k2] if raw.get(key) is not None]
    if len(present) != 1:
        raise ValueError(f"只填写已知的 {k1} 或 {k2} 之一，不要填写待求值")
    key = present[0]
    x = _get(raw, key)
    if not 0 < x < total:
        raise ValueError(f"请核实 {key}，分量应小于总量且大于零")
    return (x, total - x, k2) if key == k1 else (total - x, x, k1)


def _dual(raw):
    total = _get(raw, "parallel_total_a")
    voltage = _get(raw, "series_voltage_v", high=240)
    i1, i2, ask_i = _pair(raw, total, "parallel_i1_a", "parallel_i2_a")
    u1, u2, ask_u = _pair(raw, voltage, "series_u1_v", "series_u2_v")
    # The series voltages and parallel branch currents determine the same resistance ratio.
    if not math.isclose(i1*u1, i2*u2, rel_tol=1e-6):
        raise ValueError("同一对定值电阻的并联电流比应等于串联分压比的倒数。请确认表的两端接在哪个电阻上")
    # The scale is not identified. Pick a series current for demonstration only.
    series_i = min(1., u1, u2)
    r1, r2 = u1/series_i, u2/series_i
    vp = i1*r1
    if vp > 240 or max(r1, r2) > 1e12:
        raise ValueError("示例参数超出了仿真允许范围，请核对单位")
    return dict(kind="dual_circuit", parallel_total_a=total, parallel_i1_a=i1,
                parallel_i2_a=i2, series_voltage_v=voltage, series_u1_v=u1, series_u2_v=u2,
                ask_i=ask_i, ask_u=ask_u, r1_ohm=r1, r2_ohm=r2,
                parallel_voltage_v=vp, demo_series_current_a=series_i)


def _contact(raw):
    a = _get(raw, "a_ohm", 1)
    b = _get(raw, "b_ohm", 1)
    u = _get(raw, "voltage_v", high=240)
    lo, hi = _get(raw, "min_ohm"), _get(raw, "max_ohm")
    at = _get(raw, "at_ohm")
    if not (u > 0 and lo < hi and lo <= at <= hi):
        raise ValueError("请核实电源电压、接触电阻变化范围和求负载功率时的指定阻值")
    if 0 < at < 1:
        raise ValueError("当前网表的非零电阻须至少为 1 Ω")

    def equivalent(c):
        # A zero contact is an ideal wire in this expression, not a zero-valued resistor.
        return a * (b+c)/(a+b+c)

    return dict(kind="contact_range", a_ohm=a, b_ohm=b, voltage_v=u, at_ohm=at,
                min_ohm=lo, max_ohm=hi, range_min_ohm=equivalent(lo),
                range_max_ohm=equivalent(hi), b_power_w=(u/(b+at))**2*b)


def is_special(scene):
    return scene.category == "circuit" and scene.exam.get("kind") in ("dual_circuit", "contact_range")


def prepare(scene, data):
    if scene.category != "circuit":
        return
    raw = data.get("network")
    if not isinstance(raw, dict):
        return
    kind = raw.get("kind")
    if kind == "dual_circuit":
        info = _dual(raw)
        data["network"] = dict(voltage_v=info["parallel_voltage_v"], switch_closed=True,
                               topology={"parallel":[info["r1_ohm"], info["r2_ohm"]]})
        scene.validation_notes.append(
            "图甲和图乙分别为并联、串联，不能合并接线。题目仅能确定电阻比。"
            f"仿真示例取串联电流 {info['demo_series_current_a']:g} A，"
            f"对应 R1={info['r1_ohm']:g} Ω、R2={info['r2_ohm']:g} Ω，"
            f"并联示例电压 {info['parallel_voltage_v']:g} V，以上均非题给值。")
    elif kind == "contact_range":
        info = _contact(raw)
        b, c = info["b_ohm"], info["at_ohm"]
        branch = {"series":[b,c]} if c else b
        data["network"] = dict(voltage_v=info["voltage_v"], switch_closed=None,
                               topology={"parallel":[info["a_ohm"],branch]})
        scene.validation_notes.append(
            f"接触点在第二条支路，接触电阻从 {info['min_ohm']:g} Ω 至 {info['max_ohm']:g} Ω。"
            f"初始状态按求功率时的 {c:g} Ω 计算，零阻接触按理想导线处理。")
    else:
        # Ask for a structured re-read instead of accepting one invented merged network.
        text = str(data.get("observed_text") or scene.problem_summary)
        if all(t in text for t in ("并联", "串联", "图甲", "图乙", "电压表", "电流表", "再将")):
            raise ValueError("两个独立接线图禁止拼成一个电路。按 network.kind=dual_circuit 分别提取已知读数")
        if re.search("接触电阻|虚接", text) and "并联" in text and "范围" in text and "功率" in text:
            raise ValueError("接触电阻可变。按 network.kind=contact_range 保留上下限及求功率的指定阻值")
        return
    scene.exam = info


def adjust_metrics(scene, metrics):
    """Preserve live readings and include distinctly named original-exercise values."""
    if not is_special(scene):
        return metrics
    info = scene.exam
    if info["kind"] == "contact_range":
        values = _contact(info)
    else:
        values = _dual({key: val for key, val in info.items() if key not in (info.get("ask_i"), info.get("ask_u"))})
    return {**metrics, **{k:v for k,v in values.items() if isinstance(v,float)}}


def guidance(scene, theory):
    if not is_special(scene):
        return ""
    e = scene.exam
    if e["kind"] == "dual_circuit":
        return (f"先按图甲并联 I总=I₁+I₂，电流总和 {e['parallel_total_a']:.7g} A，"
                f"I₁={e['parallel_i1_a']:.7g} A，I₂={e['parallel_i2_a']:.7g} A。"
                f"再按图乙串联 U=U₁+U₂，电压总和 {e['series_voltage_v']:.7g} V，"
                f"U₁={e['series_u1_v']:.7g} V，U₂={e['series_u2_v']:.7g} V。"
                "两图分别列减法并带单位答全所求。题给读数对应闭合开关。"
                "不引用仿真示例阻值或示例电源，不假设两图同电压。")
    return (f"电阻 A 与串联的 B、C 并联。按 R=A(B+C)/(A+B+C) 求范围，总电阻随接触电阻增大而增大。"
            f"C={e['min_ohm']:.7g} Ω 时 R={e['range_min_ohm']:.7g} Ω，"
            f"C={e['max_ohm']:.7g} Ω 时 R={e['range_max_ohm']:.7g} Ω。"
            f"写明总电阻范围 {e['range_min_ohm']:.7g} Ω 至 {e['range_max_ohm']:.7g} Ω。"
            f"再代 C={e['at_ohm']:.7g} Ω，I_B=U/(B+C)，P_B=I_B²B={e['b_power_w']:.9g} W，"
            "遵照题意保留有效数字。仅算 B 消耗的功率，不能包含 C。")


def _mentions(text, value, unit):
    for n in re.findall(r"(?<![\d.])(\d+(?:\.\d+)?)" + unit + r"(?![A-Za-z/])", text):
        tolerance = min(.5 * 10**(-len(n.partition(".")[2])), abs(value)*.005)
        if abs(float(n)-value) <= tolerance + 1e-10:
            return True
    return False


def issue(scene, text, theory):
    if not is_special(scene):
        return ""
    e = scene.exam
    s = re.sub(r"\s+", "", unicodedata.normalize("NFKC",text))
    if e["kind"] == "dual_circuit":
        if (not _mentions(s, e[e["ask_i"]], "(?:A|安培)") or
                not _mentions(s, e[e["ask_u"]], "(?:V|伏特)") or
                "并联" not in s or "串联" not in s):
            return "请按两幅图分别作答。" + guidance(scene,theory)
    else:
        s = re.sub(r"(\d)(?=至|到|~|～|—|≤R)", r"\1Ω", s)
        if (not _mentions(s, e["range_min_ohm"], "(?:Ω|欧姆)") or
                not _mentions(s, e["range_max_ohm"], "(?:Ω|欧姆)") or
                not _mentions(s, e["b_power_w"], "(?:W|瓦)") or
                re.search(r"(?:总电阻|等效电阻|R)[^。;]{0,25}单调(?:减|降)", s)):
            return "校验两个端点的等效电阻，并核对目标负载功率。" + guidance(scene,theory)
    return ""
