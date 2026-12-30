"""Semantic constraints beyond the shared Pydantic/Dart contract."""
import math

from app.circuit import circuit_metrics
from app.schemas import ParameterControl, PhysicsSceneDSL


def check_structure(scene: PhysicsSceneDSL):
    if scene.category == "circuit":
        circuit_metrics(scene)
        return
    ids = [x.id for x in scene.bodies + scene.joints]
    if len(ids) != len(set(ids)) or any(not i.strip() or i == "world" for i in ids):
        raise ValueError("刚体、关节需要唯一的非空 ID，不能使用 world")
    fixed = {b.id: b for b in scene.bodies if b.body_type == "static"}
    moving = {b.id: b for b in scene.bodies if b.body_type == "dynamic"}
    for item in scene.bodies + scene.joints + scene.controls:
        for value in item.model_dump().values():
            for x in value if isinstance(value, tuple) else (value,):
                if isinstance(x, float) and not math.isfinite(x):
                    raise ValueError("场景数值必须有限")
    if scene.category == "pendulum":
        ropes = [j for j in scene.joints if j.type == "distance"]
        if len(ropes) != 1 or len(moving) != 1:
            raise ValueError("单摆需要一个固定悬点、一个动态摆球和一根 distance 绳")
        j = ropes[0]
        if (j.body_a not in fixed or j.body_b not in moving or moving[j.body_b].shape != "circle"
                or not j.length or j.length <= 0 or j.anchor_b != (0, 0)):
            raise ValueError("distance 须从静态悬点连接到动态摆球中心，length 为正数，单位米")
    elif scene.category == "pulley":
        if len(moving) != 2 or not any(
            j.type == "pulley" and {j.body_a, j.body_b} == set(moving)
            and j.ground_anchor_a and j.ground_anchor_b and j.ground_anchor_a != j.ground_anchor_b
            for j in scene.joints
        ):
            raise ValueError("滑轮需要 pulley 连接两个不同的动态物块，并填写两个不同的固定锚点")
    elif scene.category == "inclined_plane":
        if not any(b.shape == "polygon" for b in fixed.values()) or len(moving) != 1:
            raise ValueError("斜面需要 static polygon 斜坡和一个动态物块")
    elif scene.category == "collision":
        if len(moving) != 2 or not fixed or any(b.shape != "circle" for b in moving.values()):
            raise ValueError("一维碰撞需要静态地面和两个动态小球")
    elif scene.category == "lever":
        weights = set(moving) - {"beam"}
        attached = {j.body_b for j in scene.joints if j.type == "weld" and j.body_a == "beam"}
        if ("beam" not in moving or not weights or not weights <= attached or not any(
            j.type == "revolute" and j.body_a in fixed and j.body_b == "beam" for j in scene.joints
        )):
            raise ValueError("杠杆需要静态支点以 revolute 连接动态 beam，并用 weld 从 beam 连接砝码")


def sync_controls(scene: PhysicsSceneDSL, notes: list[str]):
    bodies = {b.id: b for b in scene.bodies}
    joints = {j.id: j for j in scene.joints if j.type == "distance"}
    units = {"gravity": "m/s²", "length": "m", "mass": "kg", "vx": "m/s", "angle_deg": "°"}
    valid = []
    ids = set()
    bindings = set()
    for ctrl in scene.controls:
        prop = ctrl.property
        # Flutter moves the block with its ramp and updates restitution on
        # both balls. Canonicalize these targets before removing duplicates.
        if scene.category == "inclined_plane" and prop == "angle_deg" and ctrl.target_id in bodies:
            ramp = next(b for b in bodies.values() if b.body_type == "static" and b.shape == "polygon")
            if ctrl.target_id != ramp.id:
                ctrl.target_id = ramp.id
                notes.append("倾角滑块绑定斜面，物块随斜面转动")
        if scene.category == "collision" and prop == "restitution" and ctrl.target_id in bodies:
            ctrl.target_id = next(b.id for b in bodies.values() if b.body_type == "dynamic")
        if scene.category == "inclined_plane" and prop == "friction":
            # The validator synchronizes the ramp to the single moving block.
            block = next((b for b in bodies.values() if b.body_type == "dynamic"), None)
            if block and ctrl.target_id in bodies and ctrl.target_id != block.id:
                ctrl.target_id = block.id
                notes.append("动摩擦因数统一绑定物块，斜面同步使用相同系数")
        if prop == "gravity":
            target = scene.world if ctrl.target_id == "world" else None
        elif prop == "length":
            target = joints.get(ctrl.target_id)
        else:
            target = bodies.get(ctrl.target_id)
        value = getattr(target, prop, None)
        binding = (ctrl.target_id, prop)
        if value is None or not ctrl.id or ctrl.id in ids or binding in bindings:
            notes.append(f"已移除重复或目标无效的滑块 {ctrl.id}")
            continue
        ids.add(ctrl.id)
        bindings.add(binding)
        before = ctrl.model_dump()
        # Convert the entire display range, not just the current readout.
        factor = {("length", "cm"): .01, ("length", "厘米"): .01,
                  ("length", "mm"): .001, ("length", "毫米"): .001,
                  ("mass", "g"): .001, ("mass", "克"): .001}.get(
            (prop, ctrl.unit.strip().lower()), 1
        )
        ctrl.min_value *= factor
        ctrl.max_value *= factor
        ctrl.step *= factor
        ctrl.current_value = value
        ctrl.unit = units.get(prop, "")
        if ctrl.min_value >= ctrl.max_value:
            ctrl.max_value = ctrl.min_value + 1.0
        ctrl.min_value = min(ctrl.min_value, value)
        ctrl.max_value = max(ctrl.max_value, value)
        if scene.category == "inclined_plane" and prop == "angle_deg" and 5 <= value <= 65:
            ctrl.min_value = max(5, ctrl.min_value)
            ctrl.max_value = min(65, ctrl.max_value)
            if ctrl.min_value >= ctrl.max_value:
                ctrl.min_value, ctrl.max_value = 5, 65
        if prop in ("length", "mass") and ctrl.min_value <= 0:
            ctrl.min_value = min(value / 2, 0.01)
        if prop in ("gravity", "friction", "restitution"):
            limit = {"gravity": 30, "friction": 2, "restitution": 1}[prop]
            ctrl.min_value = max(0, ctrl.min_value)
            ctrl.max_value = min(limit, ctrl.max_value)
            if ctrl.min_value >= ctrl.max_value:
                ctrl.min_value, ctrl.max_value = 0, limit
        width = ctrl.max_value - ctrl.min_value
        if not 0 < ctrl.step <= width:
            ctrl.step = width / 20
        if before != ctrl.model_dump():
            notes.append(f"同步滑块 {ctrl.id} 至 {value:g}{ctrl.unit} 并校正范围")
        valid.append(ctrl)
    if scene.category == "pendulum" and not any(c.property == "length" for c in valid):
        rope = next(j for j in scene.joints if j.type == "distance")
        length = rope.length
        name = "ctrl_length"
        while name in ids:
            name += "_"
        valid.append(ParameterControl(id=name, label="摆长 L", target_id=rope.id, property="length",
                                      min_value=min(0.1, length/2), max_value=max(3.6, length),
                                      step=min(0.1, length/2), current_value=length, unit="m"))
        notes.append("已补全摆长滑块")
    scene.controls = valid


def complete_experiment_controls(scene: PhysicsSceneDSL):
    """Supply missing choices on model results only. Preserve user-edited scenes."""
    valid = scene.controls
    bindings = {(c.target_id, c.property) for c in valid}
    ids = {c.id for c in valid}
    units = {"mass": "kg", "angle_deg": "°", "vx": "m/s"}
    notes = scene.validation_notes

    def ensure(body, prop, label, low, high, step):
        if (body.id, prop) in bindings:
            return
        value = getattr(body, prop)
        name = f"ctrl_{body.id}_{prop}"
        while name in ids:
            name += "_"
        ids.add(name)
        valid.append(ParameterControl(id=name, label=label, target_id=body.id, property=prop,
                                      min_value=min(low, value), max_value=max(high, value),
                                      current_value=value, step=step, unit=units.get(prop, "")))
        notes.append(f"已补全{label}滑块")

    moving = [b for b in scene.bodies if b.body_type == "dynamic"]
    if scene.category == "inclined_plane":
        ramp = next(b for b in scene.bodies if b.body_type == "static" and b.shape == "polygon")
        if 5 <= ramp.angle_deg <= 65:
            ensure(ramp, "angle_deg", "斜面倾角", 5, 65, 1)
        ensure(moving[0], "friction", "动摩擦因数", 0, 1, .01)
        ensure(moving[0], "mass", "物块质量", .1, 10, .1)
    elif scene.category in ("lever", "pulley"):
        for index, body in enumerate((b for b in moving if b.id != "beam"), 1):
            ensure(body, "mass", f"物体 {index} 质量", .1, max(10, 2*body.mass), .1)
    elif scene.category == "collision":
        ensure(moving[0], "vx", "第一颗球初速度", -10, 10, .1)
        ensure(moving[0], "restitution", "恢复系数", 0, 1, .05)
        for i, body in enumerate(moving, 1):
            ensure(body, "mass", f"球 {i} 质量", .1, max(10, 2*body.mass), .1)
