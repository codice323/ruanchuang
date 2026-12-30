"""Conservative checks for explicit givens. Do not solve unknowns from a preset."""
import math
import re
import unicodedata

from app.schemas import PhysicsSceneDSL

NUMBER = r"(\d+(?:\.\d+)?)"
ASSIGN = r"(?:等于|为|是|=|:|取|约为)?"


def normalize(text: str) -> str:
    compact = re.sub(r"\s+", "", unicodedata.normalize("NFKC", text).lower())
    return re.sub(r"(?<=\d)[·∙](?=\d)", ".", compact)


def extract_givens(text: str, category: str) -> dict[str, float]:
    s = normalize(text)
    values = {}

    def capture(name, pattern, scales=None):
        matches = list(re.finditer(pattern, s))
        if len(matches) == 1:
            m = matches[0]
            value = float(m[1]) * (scales[m[2]] if scales else 1)
            if math.isfinite(value):
                values[name] = value

    if category != "circuit":
        capture("gravity", rf"(?:重力加速度g?|(?<![a-z0-9])g[=:]){ASSIGN}{NUMBER}")
    if category == "pendulum":
        capture("length", rf"(?:摆长l?|绳长|length|l[=:]){ASSIGN}{NUMBER}(厘米|毫米|米|cm|mm|m)(?!/)",
                {"厘米": .01, "毫米": .001, "米": 1, "cm": .01, "mm": .001, "m": 1})
        capture("angle", rf"(?:摆角|偏角|偏离竖直方向|与竖直方向夹角|拉开|偏转|θ[₀0]?){ASSIGN}{NUMBER}(?:°|度|。)")
    if category == "inclined_plane":
        capture("angle_deg", rf"(?:倾角|斜面角度|斜面){ASSIGN}{NUMBER}(?:°|度)")
        capture("friction", rf"(?:动?摩擦[因系]数μ?|μ){ASSIGN}{NUMBER}")
    if category in ("projectile", "spring"):
        lengths = {"厘米": .01, "毫米": .001, "米": 1, "cm": .01, "mm": .001, "m": 1}
        if category == "projectile":
            capture("height_m", rf"(?:高度?h?|离地|h[=:]){ASSIGN}{NUMBER}(厘米|毫米|米|cm|mm|m)(?!/)", lengths)
            capture("speed_ms", rf"(?:初速[度]?|水平速度|v[0₀]?[=:]){ASSIGN}{NUMBER}(km/h|m/s)(?![²2])",
                    {"km/h": 1/3.6, "m/s": 1})
        else:
            capture("stiffness_n_m", rf"(?:劲度系数k?|k[=:]){ASSIGN}{NUMBER}(?:n/m|牛/米)")
            capture("amplitude_m", rf"(?:振幅a?|a[=:]|拉开|压缩){ASSIGN}{NUMBER}(厘米|毫米|米|cm|mm|m)(?!/)", lengths)
            capture("mass_kg", rf"(?:质量m?|m[=:]){ASSIGN}{NUMBER}(千克|公斤|克|kg|g)",
                    {"千克": 1, "公斤": 1, "克": .001, "kg": 1, "g": .001})
    if category in ("inclined_plane", "pendulum"):
        capture("mass", rf"(?:质量m?|m[=:]){ASSIGN}{NUMBER}(千克|公斤|克|kg|g)",
                {"千克": 1, "公斤": 1, "克": .001, "kg": 1, "g": .001})
    if category in ("pulley", "collision"):
        for label in ("a", "b"):
            capture("mass_"+label, rf"(?:m_?{label}|{label}(?:的)?质量|{label}\(){ASSIGN}{NUMBER}(千克|公斤|克|kg|g)",
                    {"千克": 1, "公斤": 1, "克": .001, "kg": 1, "g": .001})
    if category == "collision":
        capture("restitution", rf"(?:恢复系数e?|(?<![a-z])e[=:]){ASSIGN}{NUMBER}")
        if "完全弹性碰撞" in s and "非完全弹性碰撞" not in s:
            values.setdefault("restitution", 1.0)
        elif "完全非弹性碰撞" in s:
            values.setdefault("restitution", 0.0)
    if category == "circuit":
        capture("voltage", rf"(?:电源电压u?|电源为|u[=:]){ASSIGN}{NUMBER}(?:v|伏)")
        for index in range(1, 17):
            capture(f"r{index}", rf"r_?{index}(?:的?阻值)?{ASSIGN}{NUMBER}(?:ω|欧姆)")
    return values


def apply_givens(scene: PhysicsSceneDSL, text: str, *, verify: bool):
    """Verify model output, or bind an unambiguous subset of text to a local example."""
    values = extract_givens(text, scene.category)
    if scene.category in ("projectile", "spring"):
        for key, value in values.items():
            target = scene.world if key == "gravity" else scene.motion
            if verify and not math.isclose(getattr(target, key), value, rel_tol=1e-5):
                raise ValueError(f"图文数值冲突，请核对 {key}={value:g}")
            if not verify:
                if value <= 0 or (key == "gravity" and value > 30):
                    raise ValueError("运动参数超出范围")
                setattr(target, key, value)
        if not verify:
            type(scene.motion).model_validate(scene.motion.model_dump())
            scene.problem_summary = text.strip()[:500] or scene.problem_summary
            scene.validation_notes.append("本地示例仅代入明确数值，方向与缺失条件请核对")
        return
    if not values:
        return
    if scene.category == "circuit":
        lines = scene.circuit_netlist.splitlines()
        index = 0
        for i, line in enumerate(lines):
            parts = line.split()
            if not parts or parts[0].lower() not in ("v", "r"):
                continue
            if parts[0].lower() == "r":
                index += 1
                key, column = f"r{index}", 6
            else:
                key, column = "voltage", 8
            if key not in values:
                continue
            value = values[key]
            if not (0 < value <= 240 if key == "voltage" else 1 <= value <= 1e12):
                raise ValueError(f"请检查 {key} 数值及单位")
            if verify and not math.isclose(float(parts[column]), value, rel_tol=1e-5):
                raise ValueError(f"题干与电路冲突，请检查 {key}={value:g}")
            if not verify:
                parts[column] = str(value)
                lines[i] = " ".join(parts)
        if not verify:
            scene.circuit_netlist = "\n".join(lines)
            scene.problem_summary = text.strip()[:500]
            scene.validation_notes.append("仅从文字提取电气数值，连接方式和开关采用示例，请核对")
        return
    dynamic = next((b for b in scene.bodies if b.body_type == "dynamic"), None)
    fixed = next((b for b in scene.bodies if b.body_type == "static" and
                  (scene.category != "inclined_plane" or b.shape == "polygon")), None)
    rope = next((j for j in scene.joints if j.type == "distance"), None)
    targets = {"gravity": scene.world, "length": rope, "angle_deg": fixed,
               "friction": dynamic, "mass": dynamic}
    limits = {"gravity": (0, 30), "angle_deg": (0.001, 89.999), "friction": (0, 2),
              "angle": (0, 180), "length": (1e-6, 1e6), "mass": (1e-6, 1e9)}
    moving = [b for b in scene.bodies if b.body_type == "dynamic"]
    for label in ("a", "b"):
        key = "mass_" + label
        if key not in values:
            continue
        matches = [b for b in moving if re.search(rf"(?<![a-z]){label}(?![a-z])",
                   (b.id + " " + b.label).lower())]
        if len(matches) != 1:
            scene.validation_notes.append(f"无法唯一匹配 {label.upper()}，请核对物体质量")
            continue
        obj = matches[0]
        value = values[key]
        if not 0 < value <= 1e9 or (verify and not math.isclose(obj.mass, value, rel_tol=1e-5)):
            raise ValueError(f"题干与场景冲突，请核对 {key}={value:g} kg")
        if not verify:
            obj.mass = value
            obj.label = f"{label.upper()} ({value:g} kg)"
    if "restitution" in values:
        e = values["restitution"]
        if not 0 <= e <= 1 or (verify and not math.isclose(moving[0].restitution, e)):
            raise ValueError(f"请核对碰撞恢复系数 e={e:g}")
        if not verify:
            for body in moving:
                body.restitution = e
    for name, value in values.items():
        if name in ("mass_a", "mass_b", "restitution"):
            continue
        low, high = limits[name]
        if not low <= value <= high:
            raise ValueError(f"请确认 {name} 的数值或单位，超出当前建模范围")
        if name == "angle":
            continue
        obj = targets[name]
        if verify:
            if not math.isclose(getattr(obj, name), value, rel_tol=1e-5, abs_tol=1e-8):
                raise ValueError(f"题干与场景冲突，请按国际单位制设置 {name}={value:g}")
        else:
            setattr(obj, name, value)
    if scene.category == "pendulum" and (not verify or "angle" in values):
        pivot = next(b for b in scene.bodies if b.id == rope.body_a)
        ax, ay = pivot.x + rope.anchor_a[0], pivot.y + rope.anchor_a[1]
        angle = math.radians(values.get("angle", 5))
        side = -1 if dynamic.x < ax else 1
        dynamic.x = ax + side * rope.length * math.sin(angle)
        dynamic.y = ay - rope.length * math.cos(angle)
        if "angle" not in values:
            scene.validation_notes.append("未提取初始偏角，示例采用 5°")
    if not verify:
        scene.problem_summary = text.strip()[:500]
        if "mass" in values:
            dynamic.label = f"{'摆球' if rope else '物块'} ({dynamic.mass:g}kg)"
        if "angle_deg" in values:
            fixed.label = f"{fixed.angle_deg:g}° 斜面"
        scene.validation_notes.append("仅按文字提取 " + "、".join(values) + "，其余条件使用示例值")
