from __future__ import annotations

import math
import re

from app.circuit import circuit_metrics
from app.circuit_exam import exam_circuit_metrics
from app import motion
from app import network_exam, ramp_exam
from app.scene_checks import check_structure, sync_controls
from app.schemas import PhysicsSceneDSL

_HEX_COLOR_RE = re.compile(r"^#([0-9A-Fa-f]{6}|[0-9A-Fa-f]{8})$")

DEFAULT_CIRCUIT_NETLIST = "\n".join(
    [
        "$ 1 0.000005 10.20027730826997 50 5 43 5e-11",
        "v 160 320 160 160 0 0 40 12 0 0 0.5",
        "s 160 160 288 160 0 0 false",
        "r 288 160 416 160 0 100",
        "r 416 160 416 320 0 200",
        "w 416 320 160 320 0",
    ]
)


def _validate_and_repair_circuit_netlist(
    netlist: str | None, notes: list[str]
) -> str:
    if not netlist or not netlist.strip():
        notes.append("自动修复：电路网表为空，已回退至默认 12V 串并联欧姆定律网表")
        return DEFAULT_CIRCUIT_NETLIST

    repaired_lines: list[str] = []
    has_header = False
    has_voltage_source = False
    valid_component_count = 0

    for raw_line in netlist.splitlines():
        line = raw_line.strip()
        if not line:
            continue
        if line.startswith("$"):
            has_header = True
            repaired_lines.append(line)
            continue
        if line.startswith("#"):
            continue

        parts = line.split()
        if len(parts) < 5:
            notes.append(f"已忽略格式不完整的电路网表行：{line}")
            continue

        code = parts[0].lower()
        try:
            coords = [float(parts[i]) for i in range(1, 5)]
        except ValueError:
            notes.append(f"已忽略坐标非法的电路网表行：{line}")
            continue

        if coords[0] == coords[2] and coords[1] == coords[3]:
            notes.append(f"已忽略起终点重合的退化电路元件：{line}")
            continue

        if code == "v":
            has_voltage_source = True
            valid_component_count += 1
            if len(parts) <= 8:
                parts = [
                    "v",
                    parts[1],
                    parts[2],
                    parts[3],
                    parts[4],
                    "0",
                    "0",
                    "40",
                    "12",
                    "0",
                    "0",
                    "0.5",
                ]
                notes.append("自动修复：直流电源缺少电压字段，已补全默认 12V")
            else:
                try:
                    voltage = float(parts[8])
                    if voltage <= 0 or voltage > 240:
                        parts[8] = str(max(1.0, min(240.0, abs(voltage) or 12.0)))
                        notes.append(f"自动修复：直流电源电压越界，已修正为 {parts[8]}V")
                except ValueError:
                    parts[8] = "12"
                    notes.append("自动修复：直流电源电压非法，已重置为 12V")
            repaired_lines.append(" ".join(parts))
        elif code == "r":
            valid_component_count += 1
            if len(parts) <= 6:
                parts = ["r", parts[1], parts[2], parts[3], parts[4], "0", "100"]
                notes.append("自动修复：电阻缺少阻值字段，已补全默认 100Ω")
            else:
                try:
                    ohms = float(parts[6])
                    if ohms < 1.0:
                        parts[6] = "10"
                        notes.append("自动修复：电阻阻值过小（易短路），已修正为 10Ω")
                except ValueError:
                    parts[6] = "100"
                    notes.append("自动修复：电阻阻值非法，已重置为 100Ω")
            repaired_lines.append(" ".join(parts))
        elif code == "s":
            valid_component_count += 1
            if len(parts) <= 6:
                parts = ["s", parts[1], parts[2], parts[3], parts[4], "0", "0", "false"]
            repaired_lines.append(" ".join(parts))
        elif code == "w":
            valid_component_count += 1
            if len(parts) < 6:
                parts = ["w", parts[1], parts[2], parts[3], parts[4], "0"]
            repaired_lines.append(" ".join(parts))
        else:
            notes.append(f"已忽略端侧 MNA 暂不支持的电路元件类型：{code}")

    if not has_voltage_source or valid_component_count < 2:
        notes.append("自动修复：电路网表缺少有效电源或未形成完整元件结构，已回退默认电路")
        return DEFAULT_CIRCUIT_NETLIST

    if not has_header:
        repaired_lines.insert(0, "$ 1 0.000005 10.20027730826997 50 5 43 5e-11")

    return "\n".join(repaired_lines)


def compute_theoretical_metrics(scene: PhysicsSceneDSL, telemetry: dict | None = None) -> dict[str, float | str]:
    """根据标准解析物理公式计算理论预期值，供 AI 导师与校验闭环交叉核对。"""
    if scene.category in motion.MODELS:
        return motion.metrics(scene)
    if scene.category == "circuit":
        try:
            result = circuit_metrics(scene, telemetry)
            result.update(exam_circuit_metrics(scene, result))
            return network_exam.adjust_metrics(scene, result) if network_exam.is_special(scene) else result
        except ValueError as exc:
            return {"unavailable": str(exc)}
    g = scene.world.gravity
    body_map = {b.id: b for b in scene.bodies}

    if scene.category == "inclined_plane":
        ramp = next((b for b in scene.bodies if b.body_type == "static" and b.shape == "polygon"), None)
        block = next((b for b in scene.bodies if b.body_type == "dynamic"), None)
        if ramp and block:
            theta = math.radians(ramp.angle_deg)
            mu = max(0.0, block.friction)
            raw_a = g * (math.sin(theta) - mu * math.cos(theta))
            weight = block.mass * g
            normal = weight * math.cos(theta)
            result = {
                "angle_deg": round(ramp.angle_deg, 2),
                "friction_mu": round(mu, 3),
                "critical_mu_tan_theta": round(math.tan(theta), 3),
                "theoretical_accel_ms2": round(max(0.0, raw_a), 3),
                "sliding_accel_ms2": round(raw_a, 3),
                "weight_n": round(weight, 3),
                "normal_force_n": round(normal, 3),
                "kinetic_friction_n": round(mu * normal, 3),
                "gravity_parallel_n": round(weight * math.sin(theta), 3),
                # 下滑时沿斜面向下为正。减速时保留负号。
                "sliding_net_force_n": round(block.mass * raw_a, 3),
                "will_slide": "仅凭动摩擦因数无法判定能否从静止起滑",
            }
            return ramp_exam.adjust_metrics(scene, result) if ramp_exam.is_special(scene) else result

    if scene.category == "pulley":
        dynamics = [b for b in scene.bodies if b.body_type == "dynamic"]
        if any(j.type == "pulley" and j.ratio != 1 for j in scene.joints):
            return {"unavailable": "定滑轮公式仅适用于绳长倍率 1"}
        if len(dynamics) >= 2:
            m_a, m_b = dynamics[0].mass, dynamics[1].mass
            total_m = m_a + m_b
            if total_m > 0:
                accel = abs(m_b - m_a) * g / total_m
                tension = 2.0 * m_a * m_b * g / total_m
                result = {
                    "m_a_kg": round(m_a, 2),
                    "m_b_kg": round(m_b, 2),
                    "theoretical_accel_ms2": round(accel, 3),
                    "theoretical_tension_n": round(tension, 3),
                    "weight_a_n": round(m_a*g, 3),
                    "weight_b_n": round(m_b*g, 3),
                    # Both masses use the same vertical axis, positive upward.
                    "net_force_a_n": round(tension - m_a*g, 3),
                    "net_force_b_n": round(tension - m_b*g, 3),
                }
                return ramp_exam.adjust_metrics(scene, result) if ramp_exam.is_special(scene) else result

    if scene.category == "pendulum":
        dist_joint = next((j for j in scene.joints if j.type == "distance"), None)
        if not dist_joint or not dist_joint.length or dist_joint.length <= 0 or g <= 0:
            return {"unavailable": "小角度单摆需要正摆长及正有效重力，失重时无回复力"}
        period = 2.0 * math.pi * math.sqrt(dist_joint.length / g)
        metrics = {
            "length_m": dist_joint.length,
            "gravity_ms2": g,
            "small_angle_period_s": round(period, 3),
            "small_angle_frequency_hz": round(1 / period, 3),
        }
        pivot = body_map.get(dist_joint.body_a)
        bob = body_map.get(dist_joint.body_b)
        if not pivot or not bob:
            return metrics
        dx = bob.x - (pivot.x + dist_joint.anchor_a[0])
        down = pivot.y + dist_joint.anchor_a[1] - bob.y
        distance = math.hypot(dx, down)
        if distance < 1e-9:
            return metrics
        sine, cosine = dx / distance, down / distance
        weight = bob.mass * g
        metrics.update(weight_n=round(weight, 3),
                       initial_angle_deg=round(math.degrees(math.atan2(dx, down)), 3),
                       initial_tangential_force_n=round(-weight*sine, 3))
        # The point bob must stay on a taut string. Project velocity on the tangent.
        v0 = bob.vx*cosine + bob.vy*sine
        if (math.hypot(bob.vx, bob.vy) < 1e-9 and
                0 < abs(metrics["initial_angle_deg"]) <= 15):
            metrics["first_bottom_time_s"] = round(period / 4, 5)
        tension = weight*cosine + bob.mass*v0**2 / dist_joint.length
        if tension < 0 or abs(bob.vx*sine - bob.vy*cosine) > 1e-6:
            metrics["tension_note"] = "初始状态不符合绷紧的理想摆绳约束"
            return metrics
        metrics["initial_tension_n"] = round(tension, 3)
        bottom_v2 = v0**2 + 2*g*dist_joint.length*max(0, 1-cosine)
        if bottom_v2 <= 2*g*dist_joint.length or v0*sine <= 0 and cosine >= 0:
            metrics["bottom_speed_ms"] = round(math.sqrt(bottom_v2), 3)
            metrics["bottom_tension_n"] = round(weight + bob.mass*bottom_v2/dist_joint.length, 3)
            metrics.update(bottom_angular_speed_rad_s=math.sqrt(bottom_v2)/dist_joint.length,
                           bottom_radial_accel_ms2=bottom_v2/dist_joint.length,
                           initial_tangential_accel_ms2=-g*sine,
                           initial_radial_accel_ms2=v0**2/dist_joint.length)
        if math.hypot(bob.vx, bob.vy) < 1e-9 and 0 < abs(sine) and cosine > 0:
            # K(sin(theta0/2)) = pi/(2 AGM(1, cos(theta0/2))).
            a, b = 1., math.sqrt((1+cosine)/2)
            for _ in range(8):
                a, b = (a+b)/2, math.sqrt(a*b)
            metrics["nonlinear_period_s"] = period/a
            metrics["nonlinear_first_bottom_time_s"] = period/(4*a)
        return metrics

    if scene.category == "collision":
        dynamics = [b for b in scene.bodies if b.body_type == "dynamic"]
        if len(dynamics) >= 2:
            b1, b2 = dynamics[0], dynamics[1]
            m1, m2 = b1.mass, b2.mass
            v1, v2 = b1.vx, b2.vx
            if (b2.x - b1.x) * (v1 - v2) <= 0:
                return {"unavailable": "两球没有相向接近，按当前速度不会发生追碰或正碰，请检查位置和初速度"}
            e = max(0.0, min(1.0, b1.restitution))
            if m1 + m2 > 0:
                v1_after = (m1 * v1 + m2 * v2 - m2 * e * (v1 - v2)) / (m1 + m2)
                v2_after = (m1 * v1 + m2 * v2 + m1 * e * (v1 - v2)) / (m1 + m2)
                before = (m1*v1**2 + m2*v2**2) / 2
                after = (m1*v1_after**2 + m2*v2_after**2) / 2
                return {
                    "initial_momentum_kgms": round(m1 * v1 + m2 * v2, 3),
                    "final_momentum_kgms": round(m1*v1_after + m2*v2_after, 3),
                    "initial_kinetic_energy_j": round(before, 3),
                    "final_kinetic_energy_j": round(after, 3),
                    "kinetic_energy_loss_j": round(max(0, before-after), 3),
                    "impulse_a_ns": round(m1*(v1_after-v1), 3),
                    "impulse_b_ns": round(m2*(v2_after-v2), 3),
                    "restitution_e": round(e, 2),
                    "theoretical_v1_after_ms": round(v1_after, 3),
                    "theoretical_v2_after_ms": round(v2_after, 3),
                }

    if scene.category == "lever":
        pivot = next((j for j in scene.joints if j.type == "revolute" and j.body_b == "beam"), None)
        if not pivot or pivot.body_a not in body_map:
            return {"unavailable": "缺少支点"}
        pivot_x = body_map[pivot.body_a].x + pivot.anchor_a[0]
        left = right = 0.0
        loads = {}
        index = 0
        for b in scene.bodies:
            if b.body_type == "dynamic":
                # Positive torque = counter-clockwise (left side down)
                torque = (pivot_x - b.x) * (b.mass * g)
                if b.id != "beam":
                    index += 1
                    key = f"load_{index}"
                    loads[key + "_id"] = b.id
                    loads[key + "_weight_n"] = round(b.mass*g, 3)
                    loads[key + "_arm_m"] = round(abs(b.x-pivot_x), 3)
                    loads[key + "_torque_nm"] = round(torque, 3)
                left += max(0, torque)
                right += max(0, -torque)
        net_torque = left - right
        return {
            **loads,
            "counterclockwise_nm": round(left, 3),
            "clockwise_nm": round(right, 3),
            "net_torque_nm": round(net_torque, 3),
            "tilt_direction": (
                "水平平衡"
                if abs(net_torque) < 1e-8
                else ("向左倾斜" if net_torque > 0 else "向右倾斜")
            ),
        }

    return {}


def validate_and_repair_scene(scene: PhysicsSceneDSL) -> PhysicsSceneDSL:
    """
    多层物理合法性校验与自愈修复器：
    1. 刚体物理属性校验（质量、尺寸、角度、颜色、摩擦/恢复系数）
    2. 关节引用与参数一致性校验
    3. 场景几何自动对齐（滑轮竖直对齐、单摆精确摆长、碰撞贴地防穿模）
    4. 参数滑块与电路网表自愈修复
    """
    if scene.category in motion.MODELS:
        return motion.prepare_motion(scene)
    notes: list[str] = list(scene.validation_notes)

    if scene.category == "circuit":
        scene.engine = "circuit_js"
        scene.circuit_netlist = _validate_and_repair_circuit_netlist(
            scene.circuit_netlist, notes
        )
        scene.validation_notes = notes
        return scene

    check_structure(scene)
    scene.engine = "mechanics_2d"
    body_map = {b.id: b for b in scene.bodies}

    # 1. Rigid-body physical bounds
    for body in scene.bodies:
        if body.body_type == "dynamic" and body.mass <= 0:
            body.mass = 1.0
            notes.append(f"自动修复：动态刚体 {body.id} 质量不能为 0，已重置为 1.0kg")
        if body.shape == "circle" and body.radius <= 0:
            body.radius = 0.35
            notes.append(f"自动修复：圆形刚体 {body.id} 半径过小，已重置为 0.35m")
        if body.shape in ("box", "polygon"):
            if body.width <= 0.1:
                body.width = 0.8
                notes.append(f"自动修复：刚体 {body.id} 宽度过小，已重置为 0.8m")
            if scene.category == "pendulum" and body.body_type == "static" and body.height < 0.2:
                body.height = 0.2
                notes.append("按端侧最小尺寸设置单摆支架高度为 0.2m")
            elif body.height <= 0.1:
                body.height = 0.6
                notes.append(f"自动修复：刚体 {body.id} 高度过小，已重置为 0.6m")
        if not _HEX_COLOR_RE.match(body.color):
            body.color = "#3B82F6"
            notes.append(f"自动修复：刚体 {body.id} 颜色格式非法，已重置为默认蓝色")

    # 2. Joint reference & parameter checks
    valid_joints = []
    for joint in scene.joints:
        if joint.body_a not in body_map or joint.body_b not in body_map:
            notes.append(f"已移除无效关节 {joint.id}（引用了不存在的刚体）")
            continue
        if joint.body_a == joint.body_b:
            raise ValueError("关节不能自连接")
        valid_joints.append(joint)
    scene.joints = valid_joints

    # 3. Category-specific geometric consistency repairs
    if scene.category == "pulley":
        for j in scene.joints:
            if j.type == "pulley" and j.ground_anchor_a and j.ground_anchor_b:
                ba = body_map[j.body_a]
                bb = body_map[j.body_b]
                for body, field in ((ba, "anchor_a"), (bb, "anchor_b")):
                    if body.shape == "box" and getattr(j, field)[1] < 0:
                        setattr(j, field, (0.0, body.height / 2))
                        notes.append(f"几何对齐：悬挂物块 {body.id} 的绳端移到上沿")
                if abs(ba.x - j.ground_anchor_a[0]) > 0.05:
                    ba.x = j.ground_anchor_a[0]
                    notes.append(f"几何对齐：物块 {ba.id} 已与左侧定滑轮切点竖直对齐")
                if abs(bb.x - j.ground_anchor_b[0]) > 0.05:
                    bb.x = j.ground_anchor_b[0]
                    notes.append(f"几何对齐：物块 {bb.id} 已与右侧定滑轮切点竖直对齐")

    elif scene.category == "pendulum":
        for j in scene.joints:
            if j.type == "distance" and j.length:
                pivot = body_map[j.body_a]
                bob = body_map[j.body_b]
                ax = pivot.x + j.anchor_a[0]
                ay = pivot.y + j.anchor_a[1]
                dx = bob.x - ax
                dy = bob.y - ay
                dist = math.hypot(dx, dy)
                if dist < 1e-9:
                    dx, dy, dist = math.sin(math.radians(5)), -math.cos(math.radians(5)), 1
                    notes.append("摆球与悬点重合，按示例初始偏角 5° 放置")
                if not math.isclose(dist, j.length, abs_tol=1e-10) or (bob.x == ax and bob.y == ay):
                    bob.x = ax + j.length * dx / dist
                    bob.y = ay + j.length * dy / dist
                    notes.append(f"几何对齐：摆球中心到悬点距离已校正为 {j.length:g}m")
                if bob.radius > j.length * 0.3:
                    bob.radius = j.length * 0.25
                    notes.append("按摆长缩小示意摆球，保持摆长及质量")
                # The Dart engine enforces a 0.15 m minimum collision radius.
                # Move the support, keeping the world-space pivot and bob fixed.
                if (pivot.shape == "box" and pivot.angle_deg == 0 and bob.y < ay
                        and bob.y + max(bob.radius, 0.15) >= pivot.y - pivot.height / 2
                        and j.anchor_a[1] > -pivot.height / 2):
                    pivot.y = ay + pivot.height / 2
                    j.anchor_a = (j.anchor_a[0], -pivot.height / 2)
                    notes.append("将支架移至悬点上方，保留悬点位置和摆长")
                if j.length <= 0.1:
                    notes.append("摆长不超过 0.1m，端侧依赖初始几何距离，请核对仿真精度")

    elif scene.category == "collision":
        ground = next((b for b in scene.bodies if b.body_type == "static"), None)
        if ground:
            ground_top = ground.y + ground.height / 2.0
            dynamics = [b for b in scene.bodies if b.body_type == "dynamic"]
            if dynamics[0].restitution != dynamics[1].restitution:
                dynamics[1].restitution = dynamics[0].restitution
                notes.append("两球共用第一球的碰撞恢复系数，使端侧接触计算与理论值一致")
            for b in dynamics:
                if b.shape == "circle":
                    expected_y = round(ground_top + b.radius, 3)
                    if abs(b.y - expected_y) > 0.02:
                        b.y = expected_y
                        notes.append(
                            f"几何对齐：碰撞球 {b.id} 已精确贴合水平面（防初始穿模）"
                        )

    elif scene.category == "inclined_plane":
        ramp = next((b for b in scene.bodies if b.body_type == "static" and b.shape == "polygon"), None)
        block = next((b for b in scene.bodies if b.body_type == "dynamic"), None)
        if ramp and block:
            if not 0 < ramp.angle_deg < 90:
                raise ValueError("斜面倾角必须在 0° 与 90° 之间")
            if not 5 <= ramp.angle_deg <= 65:
                notes.append("保留题目倾角，手机引擎仅支持 5° 到 65°，仿真可能与理论不符")
            block.angle_deg = ramp.angle_deg
            if abs(ramp.friction - block.friction) > 1e-3:
                ramp.friction = block.friction
                notes.append("物理同步：斜面与物块摩擦因数已统一，确保与 Box2D 接触公式一致")

    sync_controls(scene, notes)
    scene.validation_notes = list(dict.fromkeys(notes))
    return scene
