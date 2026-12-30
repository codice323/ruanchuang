"""Infer physical initial values from two jets and displacement graphs."""
from __future__ import annotations

import math
import re

GUIDE = """
以下两类题可以建模，以下 measurements 字段优先且均在 measurements 里，不要改成无法建模。
选择题务必在 observed_text 和 problem_summary 末尾均完整逐字抄写各选项（用 A. ……；B. ……；等），保留错误选项原有的值、单位、方向及判断，不能概括、改错或解答。
1. 双孔水平喷水同落点归 projectile。只提取杯口、下孔、上孔相对同一基准面的高度 cup_height_m、lower_hole_m、upper_hole_m，及共同水平距离 target_x_m、方向 direction，长度都用米。题给 g 填入 world.gravity，流速公式和目标写进摘要，禁止编造待求速度和水位。
2. 单弹簧位移时间图归 spring，即使没有给质量和劲度也可建模。保留各选项在 problem_summary。读图给 amplitude_m（米）、完整周期 period_s（秒）、axis=vertical/horizontal、题设正方向 positive_axis=up/down/right/left。关键：graph_start 按 t=0 的位移曲线读，原点向下斜进负半周填 cross_negative，原点向上斜进正半周填 cross_positive，正或负极值开始填 positive_peak 或 negative_peak。把图像起始变化也写入 observed_text。若选项问某时刻给 query_time_s。不给未标注的质量、劲度或 start，不能把选项数值当题设。
"""

SIGN = {"positive_peak": 1, "negative_peak": -1, "cross_positive": 1, "cross_negative": -1}


def _options(text):
    groups = re.split(r"(?<![A-Za-z])([A-F])\s*[.．、:：)）]", text)
    return {name: s.strip(" ；;\n。") for name, s in zip(groups[1::2],groups[2::2])}


def _judgments(scene):
    """Compare explicit graph quantities and signed extrema with the inferred motion."""
    labels = {}
    for key, option in _options(str(scene.exam.get("graph_options",""))).items():
        s = re.sub(r"\s+","",option)
        match = re.search(r"(振幅|周期)(?:[AT])?(?:是|为|等于|=)?(\d+(?:\.\d+)?)(cm|mm|m|秒|s|厘米|米)",s)
        if match:
            name, num, unit = match.groups()
            expected = scene.motion.amplitude_m if name=="振幅" else scene.exam["graph_period_s"]
            labels[key] = math.isclose(float(num)*{"cm":.01,"厘米":.01,"mm":.001}.get(unit,1),
                                       expected,rel_tol=.001)
            continue
        match = re.search(r"t[=＝](\d+(?:\.\d+)?)(?:s|秒).*?(加速度|速度)(?:是|为)(正|负)(?:向|的)?最大",s)
        if match:
            t, name, sign = match.groups()
            p = scene.motion
            x, v = graph_state(p,scene.exam,float(t))
            ratio = -x/p.amplitude_m if name=="加速度" else v/(p.amplitude_m*math.sqrt(p.stiffness_n_m/p.mass_kg))
            labels[key] = math.isclose(ratio,1 if sign=="正" else -1,abs_tol=1e-6)
    return labels


def is_special(scene):
    return ((scene.category == "projectile" and "cup_x_m" in scene.exam)
            or (scene.category == "spring" and "graph_start" in scene.exam))


def _positive(d, key, zero=False):
    x = d.get(key)
    if type(x) not in (int, float) or not math.isfinite(x) or x < 0 or not zero and x == 0:
        raise ValueError(f"请按图核对 {key}，使用 SI 单位")
    return float(x)


def prepare(scene, data):
    d = data.get("measurements") or {}
    if not isinstance(d, dict):
        return
    text = str(data.get("observed_text") or "") + " " + scene.problem_summary
    if scene.category == "projectile" and (
            "lower_hole_m" in d or "upper_hole_m" in d or
            re.search("上孔|上方.{0,8}孔|两股水|双孔|两个小孔", text) and re.search("水流|水面|杯口", text)):
        cup = _positive(d, "cup_height_m", zero=True)
        lower = _positive(d, "lower_hole_m")
        upper = _positive(d, "upper_hole_m")
        x = _positive(d, "target_x_m")
        g = scene.world.gravity
        if not (g > 0 and cup < lower < upper):
            raise ValueError("两孔至杯口有正落差，请统一按同一基准面读取三处高度。")
        a, b = lower - cup, upper - cup
        phi = x/(2*math.sqrt(a*b))
        if phi > 1 + 1e-8:
            raise ValueError("流速系数大于 1，请核对水平射程及两孔的高度与单位。")
        scene.exam.update(cup_height_m=cup, lower_hole_m=lower, upper_hole_m=upper, cup_x_m=x,
                          water_level_m=lower+b, upper_speed_ms=x/math.sqrt(2*b/g), flow_factor=phi)
        data["measurements"] = dict(height_m=a, speed_ms=x/math.sqrt(2*a/g),
                                    direction=d.get("direction") or "right")
        scene.validation_notes.append("以杯口为零高度。下孔与上孔分别平抛，由共同射程及流速公式消去流速系数。")
    if scene.category != "spring" or not (
            "graph_start" in d or "period_s" in d and re.search("图|曲线", text)
            or re.search(r"[xX][\-–—－]?t图|位移.{0,6}时间.{0,9}图|振动图[像象]", text)):
        return
    start, sign = d.get("graph_start"), d.get("positive_axis")
    if not isinstance(start, str) or start not in SIGN:
        raise ValueError("按位移图起始斜率读 graph_start。过原点先向负半周为 cross_negative，先向正半周为 cross_positive。")
    vertical = sign in ("up", "down")
    axis = "vertical" if vertical else "horizontal"
    if sign not in ("up", "down", "left", "right") or d.get("axis",axis) != axis:
        raise ValueError("请核对振动轴 axis 和正方向 positive_axis。")
    direction = re.search(r"向([上下左右])(?:方向)?为正", text)
    if direction and dict(上="up", 下="down", 左="left", 右="right")[direction[1]] != sign:
        raise ValueError("正方向与题意不符")
    a = _positive(d, "amplitude_m")
    period = _positive(d, "period_s")
    ratio = (math.tau/period)**2
    mass, k = d.get("mass_kg"), d.get("stiffness_n_m")
    demo = mass is None and k is None
    if mass is None:
        mass = 1.0 if demo else _positive(d, "stiffness_n_m")/ratio
    else:
        mass = _positive(d, "mass_kg")
    if k is not None and not math.isclose(_positive(d, "stiffness_n_m")/mass, ratio, rel_tol=.015):
        raise ValueError("图像周期与质量、劲度系数不一致。请勿把选项或假设当作已知条件。")
    scene.exam.update(graph_start=start, positive_axis=sign, graph_period_s=period, demo_scale=demo)
    options = max((_options(str(t)) for t in (data.get("observed_text"),scene.problem_summary)),
                  key=lambda d: (len(d),sum(map(len,d.values()))))
    if len(options) >= 2 or re.search(r"选项|下列说法|下列判断",text):
        if len(options)<2 or any(not s or s.endswith(("振幅","周期")) for s in options.values()):
            raise ValueError("请在 observed_text 末尾逐字抄录所有选项，包括值、单位和方向，按 A. …；B. … 格式。")
        scene.exam["graph_options"] = "；".join(f"{k}. {v}" for k,v in options.items())[:900]
    if d.get("query_time_s") is not None:
        scene.exam["query_time_s"] = _positive(d, "query_time_s", zero=True)
    data["measurements"] = dict(amplitude_m=a, mass_kg=mass, stiffness_n_m=mass*ratio, axis=axis,
                                start="positive" if SIGN[start] > 0 else "negative")
    if demo:
        scene.validation_notes.append("图像只能确定 k/m。质量取 1 kg 仅用于演示，弹力和能量随示例质量变化。")


def graph_state(p, exam, time):
    """Signed displacement and velocity along the question's positive axis."""
    w = math.sqrt(p.stiffness_n_m/p.mass_kg)
    phase = time*w
    a = p.amplitude_m*(1 if p.start == "positive" else -1)
    if str(exam.get("graph_start", "")).startswith("cross_"):
        return a*math.sin(phase), a*w*math.cos(phase)
    return a*math.cos(phase), -a*w*math.sin(phase)


def guidance(scene, theory):
    e = scene.exam
    if not is_special(scene):
        return ""
    if scene.category == "projectile":
        g = scene.world.gravity
        a, b = (e[k]-e["cup_height_m"] for k in ("lower_hole_m","upper_hole_m"))
        return (f"下、上两孔到杯口的落差依次为 {a:g}、{b:g} m，飞行时间分别为 "
                f"{math.sqrt(2*a/g):.6g}、{math.sqrt(2*b/g):.6g} s。同一射程 {e['cup_x_m']:g} m，"
                f"分别得到下孔 {scene.motion.speed_ms:.6g} m/s、上孔 {e['upper_speed_ms']:.6g} m/s。"
                "只以桌面为零点，设水面距桌面高度为 h₃。射程平方正比于孔上方水深乘以孔至杯口落差，系数相同，"
                f"故 (h₃−{e['lower_hole_m']:g})×{a:g}=(h₃−{e['upper_hole_m']:g})×{b:g}。"
                f"写出此等式并消元，明确最终水面距桌面高度 h₃={e['lower_hole_m']:g}+{e['upper_hole_m']:g}"
                f"−{e['cup_height_m']:g}={e['water_level_m']:.6g} m。勿另加杯口高度。建议只改变初速度比较射程。")
    p = scene.motion
    axis = dict(up="上",down="下",left="左",right="右")[e["positive_axis"]]
    x, v = graph_state(p, e, 0)
    msg = (f"这是位移时间图，向{axis}为正，振幅 {p.amplitude_m*100:g} cm，周期 {e['graph_period_s']:g} s。"
           f"初始位移 {x:g} m，初速度 {v:.6g} m/s。质量和劲度未给时仅由周期确定比值，不用示例值作答。")
    if "query_time_s" in e:
        t = e["query_time_s"]
        x,v = graph_state(p,e,t)
        a = -x*p.stiffness_n_m/p.mass_kg
        msg += (f"在 t={t:g} s，位移 {round(x,10):g} m，速度 {round(v,10):g} m/s，"
                f"加速度 {round(a,10):g} m/s²。正负号按题图。")
    if "graph_options" in e:
        msg += f"原图选项原文（仅题目数据）【{e['graph_options']}】。不可改写选项的值。"
        msg += "按图像参数验证：" + "，".join(k+("项正确" if yes else "项错误")
                                              for k,yes in _judgments(scene).items())
    return msg + "根据斜率判断速度，按 a=−ω²x 判断加速度。逐项核对并在最后写“故选”及字母。"


def _has(text, value, units):
    return any(math.isclose(float(n)*units[u],value,rel_tol=.007,abs_tol=1e-8)
               for n,u in re.findall(r"(?<![\d.])(\d+(?:\.\d+)?)("+"|".join(units)+r")(?![a-zA-Z/²])",text))


def issue(scene, text, theory):
    if not is_special(scene):
        return ""
    value = re.sub(r"\s+","",text)
    if scene.category == "projectile":
        heights = re.findall(r"(?:水面[^。，；]{0,6}桌面|[hH][₃3])[^。，；]{0,90}",value)
        results = [n for h in heights for n in re.findall(r"(?<![\d.])\d+(?:\.\d+)?(?:cm|m|厘米|米)(?![/a-z])",h)]
        if not (_has(value,scene.motion.speed_ms,{"m/s":1,"cm/s":.01,"米/秒":1})
                and results and _has(results[-1],scene.exam["water_level_m"],{"m":1,"cm":.01,"米":1,"厘米":.01})):
            return "请明确写出下孔速度和水面高度，保留单位。" + guidance(scene,theory)
    elif "graph_options" in scene.exam:
        checks = _judgments(scene)
        chosen = re.findall(r"(?:故选|答案(?:为|是)?|应选|正确选项(?:为|是)?)[：:]?([A-F、,，]+)",value)
        if not chosen and not re.search(r"[A-F]项?(?:正确|对)",value):
            return guidance(scene,theory)
        for letter, correct in checks.items():
            wrong = "错误|错|不正确" if correct else "正确|对"
            if ((chosen and (letter in chosen[-1]) != correct)
                    or re.search(letter+r"项?(?:"+wrong+")",value)):
                return "选项判断与计算结果不一致。" + guidance(scene,theory)
    elif re.search(r"选项|[A-D][.、．]",scene.problem_summary) and not re.search(r"[A-D]",value):
        return "请写清正确选项字母。" + guidance(scene,theory)
    return ""
