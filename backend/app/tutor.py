"""Deterministic reference explanations, prerequisite trees and replayable lesson acts."""
import math

from app.schemas import ExplainRequest, ExplainResponse, PhysicsSceneDSL
from app.validator import compute_theoretical_metrics, validate_and_repair_scene

# Goal, principle, prerequisites, experiment prompt.
LESSONS = {
    "projectile": ("平抛射程", "t = √(2h/g)，射程 = v₀t", ["运动分解", "水平匀速运动", "竖直自由落体"],
                   "固定高度，改变水平初速，比较射程和落地时间。"),
    "spring": ("弹簧振子周期", "T = 2π√(m/k)", ["平衡位置", "胡克定律", "简谐运动"],
               "保持质量和振幅不变，改变劲度系数，观察周期。"),
    "pendulum": ("单摆周期", "小角度下 T = 2π√(L/g)", ["重力的切向分量", "小角度近似", "周期与频率"],
                 "只改变摆长，记录十次全振动的时间再除以十。"),
    "inclined_plane": ("沿斜面加速度", "下滑时 a = g(sinθ − μcosθ)", ["重力分解", "摩擦力", "牛顿第二定律"],
                       "保持倾角不变，比较下滑时动摩擦因数对加速度的影响。"),
    "pulley": ("定滑轮加速度", "a = |m₂ − m₁|g/(m₁ + m₂)", ["受力分析", "轻绳约束", "牛顿第二定律"],
               "固定一侧的质量，改变另一侧质量，比较运动方向和加速度。"),
    "collision": ("碰撞后的速度", "总动量守恒，分离速率等于 e 倍接近速率", ["动量", "恢复系数", "相对速度"],
                  "只改变第一颗球的初速度，比较碰撞前后的总动量。"),
    "lever": ("杠杆平衡", "合力矩 τ = Σ(力 × 有向力臂)", ["重力", "力臂", "力矩方向"],
              "保持支点和力臂不动，改变一个砝码的质量，观察转动方向。"),
    "circuit": ("直流总电流", "欧姆定律 I = U/R，P = UI", ["通路与断路", "节点电流守恒", "等效电阻"],
                "保持电源电压不变，增大一个电阻，比较总电流。"),
}


def reference(category, m):
    if not m or "unavailable" in m:
        return m.get("unavailable", "请补全题目条件后再计算")
    if category == "projectile":
        return (f"忽略空气阻力，竖直下落时间 {m['flight_time_s']:.5g} s，与水平初速度无关。"
                f"水平射程 {m['range_m']:.5g} m，落地速率 {m['impact_speed_ms']:.5g} m/s，"
                f"速度与水平线夹角 {m['impact_angle_deg']:.5g}°，斜向下")
    if category == "spring":
        return (f"从平衡位置量位移，理想振子周期 {m['period_s']:.5g} s，频率 {m['frequency_hz']:.5g} Hz。"
                f"过平衡点时速率最大 {m['max_speed_ms']:.5g} m/s，端点处回复力最大 "
                f"{m['max_restoring_force_n']:.5g} N，振动能量 {m['energy_j']:.5g} J")
    if category == "pendulum":
        forces = ""
        if "bottom_tension_n" in m:
            forces = (f"。按场景摆球质量计算，初始张力 {m['initial_tension_n']:g} N，"
                      f"最低点张力 {m['bottom_tension_n']:g} N")
        return (f"摆长 {m['length_m']:g} m，重力加速度 {m['gravity_ms2']:g} m/s²，"
                f"小角度周期约为 {m['small_angle_period_s']:g} s，与摆球质量无关{forces}")
    if category == "inclined_plane":
        return (f"倾角 {m['angle_deg']:g}°，沿斜面向下取正，已在下滑的物块"
                f"加速度约为 {m['sliding_accel_ms2']:g} m/s²，负值表示下滑减速")
    if category == "pulley":
        def force(side):
            net = m[f"net_force_{side}_n"]
            direction = "向上" if net > 0 else "向下" if net < 0 else ""
            return f"{m[f'm_{side}_kg']:g} kg 物块的合力为 {abs(net):g} N{direction}"
        return (f"轻绳两端张力相同，均为 {m['theoretical_tension_n']:g} N。"
                f"将向上的张力与向下的重力相抵，{force('a')}，{force('b')}。"
                f"绳长不变，两端加速度大小相同，均为 {m['theoretical_accel_ms2']:g} m/s²")
    if category == "lever":
        return (f"逆时针为正，初始合力矩为 {m['counterclockwise_nm']:g} − "
                f"{m['clockwise_nm']:g} = {m['net_torque_nm']:g} N·m，{m['tilt_direction']}")
    if category == "collision":
        return (f"一维对心碰撞后两球速度分别为 {m['theoretical_v1_after_ms']:g} m/s、"
                f"{m['theoretical_v2_after_ms']:g} m/s，正号指向右方。冲量分别为 "
                f"{m['impulse_a_ns']:g} 和 {m['impulse_b_ns']:g} N·s，"
                f"动能损失 {m['kinetic_energy_loss_j']:g} J")
    if m["state"] == "断路":
        return "电源两极之间没有导通路径，总电流为 0 A"
    parts = [f"R{i} 两端电压 {m[f'r{i}_voltage_v']:g} V，电流 {m[f'r{i}_current_a']:g} A，功率 {m[f'r{i}_power_w']:g} W"
             for i in range(1, 129) if f"r{i}_voltage_v" in m]
    total = (f"电压 {m['total_voltage_v']:g} V，等效电阻 {m['equivalent_resistance_ohm']:g} Ω，"
             f"总电流 {m['total_current_a']:g} A，功率 {m['total_power_w']:g} W")
    return "。".join([total, *parts])


def local_explanation(req: ExplainRequest, theory: dict) -> ExplainResponse:
    category = req.scene.category
    _, law, _, suggestion = LESSONS[category]
    detail = reference(category, theory)
    compare = {
        "projectile": ("range_m", "range_m", "m"),
        "spring": ("period_s", "period_s", "s"),
        "pendulum": ("period_s", "small_angle_period_s", "s"),
        "pulley": ("primary_accel_ms2", "theoretical_accel_ms2", "m/s²"),
        "inclined_plane": ("primary_accel_ms2", "sliding_accel_ms2", "m/s²"),
        "circuit": ("total_current_a", "total_current_a", "A"),
    }.get(category)
    if compare and compare[1] in theory:
        field, key, unit = compare
        measured = req.telemetry.get(field)
        if type(measured) in (float, int) and abs(measured) < 1e12:
            delta = abs(measured - theory[key])
            detail += f"。端侧读数 {measured:g} {unit}，与理论值相差 {delta:.4g} {unit}"
    if theory.get("state") == "断路":
        suggestion = "检查开关和连接点，接通电路后再比较电流。"
    if "unavailable" in theory:
        suggestion = "先核对模型适用条件，再比较实验读数。"
    return ExplainResponse(explanation=f"操作「{req.changed_param}」。解析公式参考 {law}。{detail}。",
                           next_suggestion=suggestion)


def knowledge_tree(scene: PhysicsSceneDSL):
    goal, law, concepts, _ = LESSONS[scene.category]
    metrics = compute_theoretical_metrics(scene)
    nodes = [{"id": "goal", "label": goal, "detail": reference(scene.category, metrics)},
             {"id": "law", "label": law, "detail": "控制变量，比较理论值和实验读数"}]
    edges = [{"from": "goal", "to": "law"}]
    for i, title in enumerate(concepts):
        nodes.append({"id": f"concept{i}", "label": title, "detail": f"想一想，{title}怎样影响{goal}？"})
        edges.append({"from": "law", "to": f"concept{i}"})
    return {"scene_id": scene.scene_id, "nodes": nodes, "edges": edges, "metrics": metrics}


def _variation(scene):
    category = scene.category
    if category == "circuit":
        lines = scene.circuit_netlist.splitlines()
        if compute_theoretical_metrics(scene).get("state") == "断路":
            for i, line in enumerate(lines):
                parts = line.split()
                if parts and parts[0].lower() == "s" and parts[6] == "1":
                    candidate = scene.model_copy(deep=True)
                    parts[6] = "0"
                    candidate.circuit_netlist = "\n".join(lines[:i] + [" ".join(parts)] + lines[i+1:])
                    if compute_theoretical_metrics(candidate).get("state") == "通路":
                        scene.circuit_netlist = candidate.circuit_netlist
                        return "闭合开关，保持各电阻阻值不变"
            raise ValueError("电路断开，无法只闭合一个开关得到有效通路，请检查接线")
        for i, line in enumerate(lines):
            parts = line.split()
            if parts and parts[0].lower() == "r":
                old = float(parts[6])
                parts[6] = str(old * 2)
                lines[i] = " ".join(parts)
                scene.circuit_netlist = "\n".join(lines)
                return f"将 R1 从 {old:g} Ω 调至 {2*old:g} Ω"
        raise ValueError("需要可调电阻")

    objects = [b for b in scene.bodies if b.body_type == "dynamic" and b.id != "beam"]
    if category == "projectile":
        target = scene.motion
        prop, label, unit = "speed_ms", "水平初速大小", "m/s"
        new = target.speed_ms * (2 if target.speed_ms <= 5000 else .5)
    elif category == "spring":
        target = scene.motion
        prop, label, unit = "stiffness_n_m", "劲度系数", "N/m"
        new = target.stiffness_n_m * (2 if target.stiffness_n_m <= 5e8 else .5)
    elif category == "pendulum":
        target = next(j for j in scene.joints if j.type == "distance")
        prop, label, unit = "length", "摆长", "m"
        new = target.length * (2 if target.length <= 1.8 else 0.5)
    elif category == "inclined_plane":
        target = next(b for b in scene.bodies if b.body_type == "static" and b.shape == "polygon")
        prop, label, unit = "angle_deg", "倾角", "°"
        new = min(65, max(5, target.angle_deg + (10 if target.angle_deg <= 55 else -10)))
        target.label = f"{new:g}° 斜面"
    elif category == "collision":
        target = objects[0]
        prop, label, unit = "vx", "第一颗球初速度", "m/s"
        other = objects[1]
        new = target.vx * 0.5
        if new == target.vx or (other.x-target.x)*(new-other.vx) <= 0:
            new = other.vx + math.copysign(abs(target.vx-other.vx)+1, other.x-target.x)
    else:
        target = objects[0]
        prop, label, unit = "mass", target.id + " 质量", "kg"
        new = target.mass * 1.5
        target.label = f"{target.id} ({new:g} kg)"
    old = getattr(target, prop)
    setattr(target, prop, new)
    return f"将{label}从 {old:g} {unit} 调至 {new:g} {unit}"


def walkthrough(scene: PhysicsSceneDSL):
    goal, law, _, _ = LESSONS[scene.category]
    variant = scene.model_copy(deep=True)
    action = _variation(variant)
    variant.problem_summary = f"对照实验，{action}，其他独立变量不变。"
    validate_and_repair_scene(variant)
    before = compute_theoretical_metrics(scene)
    after = compute_theoretical_metrics(variant)
    return {"scene_id": scene.scene_id, "acts": [
        {"phase": "predict", "text": f"如果{action}，{goal}会怎样变化？", "scene": scene, "metrics": before},
        {"phase": "test", "text": f"{action}，记录变化。", "scene": variant, "metrics": after},
        {"phase": "explain", "text": f"{law}。原实验中{reference(scene.category, before)}。"
                                     f"对照实验中{reference(scene.category, after)}。",
         "scene": variant, "metrics": after},
    ]}
