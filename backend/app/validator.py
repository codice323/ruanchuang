from __future__ import annotations

import math
import re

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


def compute_theoretical_metrics(scene: PhysicsSceneDSL) -> dict[str, float | str]:
    """根据标准解析物理公式计算理论预期值，供 AI 导师与校验闭环交叉核对。"""
    g = scene.world.gravity
    body_map = {b.id: b for b in scene.bodies}

    if scene.category == "inclined_plane":
        ramp = next((b for b in scene.bodies if b.body_type == "static"), None)
        block = next((b for b in scene.bodies if b.body_type == "dynamic"), None)
        if ramp and block:
            theta = math.radians(max(5.0, min(65.0, ramp.angle_deg)))
            mu = max(0.0, block.friction)
            raw_a = g * (math.sin(theta) - mu * math.cos(theta))
            return {
                "angle_deg": round(ramp.angle_deg, 2),
                "friction_mu": round(mu, 3),
                "critical_mu_tan_theta": round(math.tan(theta), 3),
                "theoretical_accel_ms2": round(max(0.0, raw_a), 3),
                "will_slide": "是" if raw_a > 1e-4 else "否（静摩擦平衡）",
            }

    if scene.category == "pulley":
        dynamics = [b for b in scene.bodies if b.body_type == "dynamic"]
        if len(dynamics) >= 2:
            m_a, m_b = dynamics[0].mass, dynamics[1].mass
            total_m = m_a + m_b
            if total_m > 0:
                accel = abs(m_b - m_a) * g / total_m
                tension = 2.0 * m_a * m_b * g / total_m
                return {
                    "m_a_kg": round(m_a, 2),
                    "m_b_kg": round(m_b, 2),
                    "theoretical_accel_ms2": round(accel, 3),
                    "theoretical_tension_n": round(tension, 3),
                }

    if scene.category == "pendulum":
        dist_joint = next((j for j in scene.joints if j.type == "distance"), None)
        if dist_joint and dist_joint.length and g > 0:
            period = 2.0 * math.pi * math.sqrt(dist_joint.length / g)
            return {
                "length_m": round(dist_joint.length, 2),
                "gravity_ms2": round(g, 2),
                "small_angle_period_s": round(period, 3),
            }

    if scene.category == "collision":
        dynamics = [b for b in scene.bodies if b.body_type == "dynamic"]
        if len(dynamics) >= 2:
            b1, b2 = dynamics[0], dynamics[1]
            m1, m2 = b1.mass, b2.mass
            v1, v2 = b1.vx, b2.vx
            e = max(0.0, min(1.0, b1.restitution))
            if m1 + m2 > 0:
                v1_after = (m1 * v1 + m2 * v2 - m2 * e * (v1 - v2)) / (m1 + m2)
                v2_after = (m1 * v1 + m2 * v2 + m1 * e * (v1 - v2)) / (m1 + m2)
                return {
                    "initial_momentum_kgms": round(m1 * v1 + m2 * v2, 3),
                    "restitution_e": round(e, 2),
                    "theoretical_v1_after_ms": round(v1_after, 3),
                    "theoretical_v2_after_ms": round(v2_after, 3),
                }

    if scene.category == "lever":
        beam = body_map.get("beam")
        pivot_x = beam.x if beam else 0.0
        net_torque = 0.0
        for b in scene.bodies:
            if b.body_type == "dynamic" and b.id != "beam":
                # Positive torque = counter-clockwise (left side down)
                net_torque += (pivot_x - b.x) * (b.mass * g)
        return {
            "net_torque_nm": round(net_torque, 3),
            "tilt_direction": (
                "水平平衡"
                if abs(net_torque) < 0.1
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
    notes: list[str] = list(scene.validation_notes)

    if scene.category == "circuit":
        scene.engine = "circuit_js"
        scene.circuit_netlist = _validate_and_repair_circuit_netlist(
            scene.circuit_netlist, notes
        )
        scene.validation_notes = notes
        return scene

    scene.engine = "mechanics_2d"
    body_map = {b.id: b for b in scene.bodies}

    # 1. Rigid-body physical bounds
    for body in scene.bodies:
        if body.body_type == "dynamic" and body.mass <= 0:
            body.mass = 1.0
            notes.append(f"自动修复：动态刚体 {body.id} 质量不能为 0，已重置为 1.0kg")
        if body.shape == "circle" and body.radius <= 0.1:
            body.radius = 0.35
            notes.append(f"自动修复：圆形刚体 {body.id} 半径过小，已重置为 0.35m")
        if body.shape in ("box", "polygon"):
            if body.width <= 0.1:
                body.width = 0.8
                notes.append(f"自动修复：刚体 {body.id} 宽度过小，已重置为 0.8m")
            if body.height <= 0.1:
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
        if joint.type == "distance" and joint.length is not None and joint.length < 0.3:
            joint.length = 2.0
            notes.append(f"自动修复：距离关节 {joint.id} 绳长过短，已重置为 2.0m")
        valid_joints.append(joint)
    scene.joints = valid_joints
    joint_ids = {j.id for j in scene.joints}

    # 3. Category-specific geometric consistency repairs
    if scene.category == "pulley":
        for j in scene.joints:
            if j.type == "pulley" and j.ground_anchor_a and j.ground_anchor_b:
                ba = body_map[j.body_a]
                bb = body_map[j.body_b]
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
                if dist < 1e-3:
                    bob.x = ax + j.length * 0.6
                    bob.y = ay - j.length * 0.8
                    notes.append("几何对齐：单摆初始位置与悬点重合，已重置为标准偏角")
                elif abs(dist - j.length) > 0.02:
                    scale = j.length / dist
                    bob.x = round(ax + dx * scale, 3)
                    bob.y = round(ay + dy * scale, 3)
                    notes.append(
                        f"几何对齐：单摆摆球初始距离已精确校正为摆长 {j.length:.2f}m"
                    )

    elif scene.category == "collision":
        ground = next((b for b in scene.bodies if b.body_type == "static"), None)
        if ground:
            ground_top = ground.y + ground.height / 2.0
            dynamics = [b for b in scene.bodies if b.body_type == "dynamic"]
            for b in dynamics:
                if b.shape == "circle":
                    expected_y = round(ground_top + b.radius, 3)
                    if abs(b.y - expected_y) > 0.02:
                        b.y = expected_y
                        notes.append(
                            f"几何对齐：碰撞球 {b.id} 已精确贴合水平面（防初始穿模）"
                        )

    elif scene.category == "inclined_plane":
        ramp = next((b for b in scene.bodies if b.body_type == "static"), None)
        block = next((b for b in scene.bodies if b.body_type == "dynamic"), None)
        if ramp and block:
            if ramp.angle_deg < 5.0 or ramp.angle_deg > 65.0:
                ramp.angle_deg = max(5.0, min(65.0, ramp.angle_deg))
                notes.append(f"自动修复：斜面倾角已限制在合理范围 {ramp.angle_deg:.1f}°")
            if abs(ramp.friction - block.friction) > 1e-3:
                ramp.friction = block.friction
                notes.append("物理同步：斜面与物块摩擦因数已统一，确保与 Box2D 接触公式一致")

    # 4. Control slider sanity checks
    valid_controls = []
    for ctrl in scene.controls:
        valid_target = (
            ctrl.target_id == "world"
            or ctrl.target_id in body_map
            or ctrl.target_id in joint_ids
        )
        if not valid_target:
            notes.append(f"已移除无效参数滑块 {ctrl.id}（目标 {ctrl.target_id} 不存在）")
            continue
        if ctrl.max_value <= ctrl.min_value:
            ctrl.max_value = ctrl.min_value + 1.0
            notes.append(f"自动修复：滑块 {ctrl.id} 上下限无效，已修正范围")
        if ctrl.step <= 0:
            ctrl.step = round((ctrl.max_value - ctrl.min_value) / 20.0, 3)
        ctrl.current_value = max(ctrl.min_value, min(ctrl.max_value, ctrl.current_value))
        valid_controls.append(ctrl)
    scene.controls = valid_controls

    scene.validation_notes = notes
    return scene
