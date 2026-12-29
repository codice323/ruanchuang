"""Extra observations for textbook inclines and mass-ratio Atwood questions."""
import math
import re
from fractions import Fraction

from app.conditions import normalize

GUIDE = """
补充斜面及定滑轮识图规则（优先）：
斜面由静止下滑时 measurements.speed_ms=0，斜面路程为 distance_m，题面指定 sin/cos 数值则按原文填 sin_theta、cos_theta，勿自行按角度估值。摘要保留三角值和所有小问。
若定滑轮两端质量为同一符号 m 的倍数、由静止下降符号高度 h 求速度，保留符号题干，measurements 只给按图左右排列的倍数 left_factor、right_factor（m 的系数为 1）及 drop_symbol="h"。不要将 m 视为米或千克，不填 left_kg、right_kg。绝对质量以千克给出时仍用原格式。
"""


def _num(x):
    if type(x) not in (float, int) or not math.isfinite(x):
        raise ValueError("请核对物理量，数值必须有限")
    return float(x)


def _incline(scene, d, text):
    rest = bool(re.search(r"(?:由|从)静止|初速(?:度)?为零|fromrest", text))
    if rest or d.get("speed_ms") == 0:
        if d.pop("speed_ms", None) not in (None, 0) or d.get("constant_speed"):
            raise ValueError("从静止开始下滑的初速度应为零")
        scene.exam["speed_ms"] = 0.0
    # Never transfer a sine supplied for another angle to the incline.
    sin, cos = d.pop("sin_theta", None), d.pop("cos_theta", None)
    if d.get("angle_deg") is None:
        return
    angle = _num(d["angle_deg"])
    for fn, arg, val in re.findall(r"(sin|cos)\(?(\d+(?:\.\d+)?|θ)(?:°|度)?\)?[=≈]([01]\.\d+)", text):
        if arg != "θ" and float(arg) != angle:
            continue
        if fn == "sin":
            sin = float(val)
        else:
            cos = float(val)
    if sin is None and cos is None:
        return
    if not 0 < angle < 90:
        raise ValueError("斜面角度必须在 0 到 90 度之间")
    for value, fn in ((sin, math.sin), (cos, math.cos)):
        if value is not None and (not 0 < _num(value) < 1 or abs(value - fn(math.radians(angle))) > .01):
            raise ValueError("校对题给三角函数值与对应的角度")
    if sin is None:
        sin = math.sqrt(1 - cos*cos)
    if cos is None:
        cos = math.sqrt(1 - sin*sin)
    if abs(sin*sin + cos*cos - 1) > .01:
        raise ValueError("题给正弦余弦不一致")
    scene.exam.update(sin_theta=sin, cos_theta=cos, trig_angle_deg=angle)
    scene.validation_notes.append(f"原倾角按题设近似 sinθ={sin:g}、cosθ={cos:g} 计算。")


def _symbolic(scene, d, text):
    # Require evidence of a symbolic fall height and mass, not just the letter m in m/s.
    factor_request = any(k in d for k in ("left_factor", "right_factor", "drop_symbol"))
    if not re.search(r"(?:高度|下落|下降|距离)(?:为)?h(?![a-z\d=])", text) or re.search(r"\d(?:kg|千克)", text):
        if factor_request:
            raise ValueError("符号倍数仅适用于两端均为符号质量且下落高度为 h 的题目")
        return
    factors = [float(x or 1) for x in re.findall(r"(?<![a-z0-9.])(\d+(?:\.\d+)?)?m(?![/a-z\d=])", text)]
    if not factor_request and len(factors) != 2:
        return
    if not factors or d.get("drop_symbol", "h") != "h":
        raise ValueError("请核实题干中的质量倍数及符号高度")
    left, right = (_num(d.get(k+"_factor", d.get(k+"_kg"))) for k in ("left", "right"))
    if not 0 < min(left, right) <= max(left, right) <= 100 or left == right:
        raise ValueError("题设下落要求两侧质量倍数为不同正数")
    if len(factors) == 2 and sorted(factors) != sorted([left, right]):
        raise ValueError("请保留题给符号质量的原始系数")
    scene.exam.update(symbolic_mass=True, left_factor=left, right_factor=right, drop_symbol="h")
    for key in ("left_factor", "right_factor", "drop_symbol"):
        d.pop(key, None)
    d.update(left_kg=left, right_kg=right)
    scene.validation_notes.append("题设为质量比。画面中取 m=1 kg 仅供演示，原题保留 m、g、h。")


def prepare(scene, data):
    d = data.get("measurements")
    if scene.category not in ("inclined_plane", "pulley") or not isinstance(d, dict):
        return
    text = normalize(str(data.get("observed_text") or scene.problem_summary))
    if scene.category == "inclined_plane":
        _incline(scene, d, text)
    else:
        _symbolic(scene, d, text)


def is_special(scene):
    o = scene.exam
    return ((scene.category == "pulley" and o.get("symbolic_mass") is True) or
            (scene.category == "inclined_plane" and not o.get("constant_speed")
             and ("sin_theta" in o or o.get("speed_ms") == 0)))


def _ratio(scene):
    a, b = (_num(scene.exam[k+"_factor"]) for k in ("left", "right"))
    if min(a,b) <= 0:
        raise ValueError("质量系数应为正数")
    return Fraction(abs(a-b)/(a+b)).limit_denominator(10000)


def adjust_metrics(scene, metrics):
    if not is_special(scene) or "unavailable" in metrics:
        return metrics
    result = metrics.copy()
    o = scene.exam
    if scene.category == "pulley":
        ratio = _ratio(scene)
        multiple = "" if ratio*2 == 1 else f"({ratio*2})"
        result.update(acceleration_ratio=float(ratio), speed_formula=f"√({multiple}gh)")
        return result
    if "angle_deg" not in metrics:
        return metrics
    angle = metrics["angle_deg"]
    if angle == o.get("trig_angle_deg"):
        sin, cos = _num(o["sin_theta"]), _num(o["cos_theta"])
        if not (0 < sin < 1 and 0 < cos < 1):
            raise ValueError("无效的斜面三角值")
    else:
        sin, cos = math.sin(math.radians(angle)), math.cos(math.radians(angle))
    g = scene.world.gravity
    w, mu = metrics["weight_n"], metrics["friction_mu"]
    a = g * (sin - mu*cos)
    result.update(critical_mu_tan_theta=round(sin/cos, 6), theoretical_accel_ms2=max(0., a),
                  sliding_accel_ms2=a, normal_force_n=w*cos, kinetic_friction_n=mu*w*cos,
                  gravity_parallel_n=w*sin, sliding_net_force_n=w*(sin-mu*cos))
    if o.get("speed_ms") == 0 and "distance_m" in o and a > 0:
        distance = _num(o["distance_m"])
        if distance > 0:
            t = math.sqrt(2*distance/a)
            result.update(descent_time_s=t, bottom_speed_ms=a*t, gravity_impulse_ns=w*t,
                          energy_loss_j=mu*w*cos*distance, will_slide="原题明确由静止开始下滑")
    return result


def guidance(scene, theory):
    if not is_special(scene) or "unavailable" in theory:
        return ""
    o = scene.exam
    if scene.category == "pulley":
        ratio = _ratio(scene)
        down = "左" if o["left_factor"] > o["right_factor"] else "右"
        return (f"只按符号解题。左侧质量 {o['left_factor']:g}m，右侧 {o['right_factor']:g}m。"
                f"{down}侧下降，轻侧上升。两物体重力均竖直向下，绳张力均向上。"
                f"用重力差除以总质量得 a=({ratio})g，由静止 v²=2ah，结论请原样写 v={theory['speed_formula']}。"
                "不代入具体重力加速度和质量，不报告数值力或数值速度；理论表内数值仅供演示。")
    intro = "按题目逐问解答，支持力垂直斜面，摩擦力沿斜面向上。"
    if "sin_theta" in o:
        intro += f"原倾角采用题给近似 sinθ={o['sin_theta']:g}，cosθ={o['cos_theta']:g}。"
    if "descent_time_s" in theory:
        intro += (f"静止下滑 a={theory['sliding_accel_ms2']:.6g} m/s²，"
                  f"t=√(2L/a)={theory['descent_time_s']:.6g} s。"
                  f"如问重力冲量，I_G=mgt={theory['gravity_impulse_ns']:.6g} N·s，方向竖直向下。"
                  f"如问机械能损失，ΔE=fL={theory['energy_loss_j']:.6g} J。")
    return intro + "实验建议只改变动摩擦因数，定性比较加速度，不讨论起滑临界点。"


def _quantity(text, value, units):
    return any(math.isclose(float(s), value, rel_tol=.01, abs_tol=.0005)
               for s in re.findall(r"(?<![\d.])(\d+(?:\.\d+)?)(?:" + units + r")(?![a-z])", text))


def issue(scene, text, theory):
    if not is_special(scene) or "unavailable" in theory:
        return ""
    t = normalize(text)
    if scene.category == "pulley":
        simple = re.sub(r"[(){}·×*]", "", t.replace(r"\sqrt", "√"))
        expected = re.sub(r"[()]", "", theory["speed_formula"])
        if (expected not in simple or re.search(
                r"\d(?:kg|千克)|重力[^。,;、]{0,9}向上|(?:张力|拉力)[^。,;、]{0,9}向下", t)):
            return guidance(scene, theory)
    elif "gravity_impulse_ns" in theory:
        q = scene.problem_summary
        if "冲量" in q and "重力" in q and (
            not _quantity(t, theory["gravity_impulse_ns"], r"n[·⋅*]?s|牛[顿]?[·⋅]?秒|kg[·⋅]?m/s")
            or not re.search(r"竖直向下|竖直朝下|垂直向下", t)
        ):
            return guidance(scene, theory)
        if "机械能" in q and not _quantity(t, theory["energy_loss_j"], r"j|焦耳"):
            return guidance(scene, theory)
    return ""
