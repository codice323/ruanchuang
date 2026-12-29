"""Convert SI measurements into the existing scene contract using deterministic geometry."""
import math

from pydantic import BaseModel, ConfigDict, Field

from app.presets import get_preset_scenes
from app.schemas import PhysicsSceneDSL


class Measurements(BaseModel):
    model_config = ConfigDict(extra="forbid", allow_inf_nan=False)


class Swing(Measurements):
    length_m: float = Field(gt=0)
    angle_deg: float = Field(gt=-90, lt=90)
    mass_kg: float | None = Field(default=None, gt=0)


class Incline(Measurements):
    angle_deg: float = Field(gt=0, lt=90)
    mass_kg: float = Field(gt=0)
    friction: float = Field(ge=0, le=2)


class Pair(Measurements):
    left_kg: float = Field(gt=0)
    right_kg: float = Field(gt=0)


class Impact(Pair):
    left_vx: float
    right_vx: float
    restitution: float = Field(ge=0, le=1)


def expand_mechanics(scene: PhysicsSceneDSL, values):
    category = scene.category
    model = {"inclined_plane": Incline, "pulley": Pair, "collision": Impact, "pendulum": Swing}.get(category)
    if not model:
        raise ValueError("当前题型不支持此组力学参数")
    p = model.model_validate(values)
    layout = get_preset_scenes()[category].model_copy(deep=True)
    scene.bodies, scene.joints = layout.bodies, layout.joints
    scene.controls, scene.key_formulas = layout.controls, layout.key_formulas
    moving = sorted((b for b in scene.bodies if b.body_type == "dynamic"), key=lambda b: b.x)
    if isinstance(p, Swing):
        rope = scene.joints[0]
        rope.length = p.length_m
        pivot = next(b for b in scene.bodies if b.id == rope.body_a)
        bob = moving[0]
        angle = math.radians(p.angle_deg)
        bob.x = pivot.x + rope.anchor_a[0] + rope.length*math.sin(angle)
        bob.y = pivot.y + rope.anchor_a[1] - rope.length*math.cos(angle)
        if p.mass_kg is not None:
            bob.mass = p.mass_kg
        else:
            scene.validation_notes.append(f"题图未给摆球质量，演示采用 {bob.mass:g} kg，不影响小角度周期")
        bob.label = f"摆球 ({bob.mass:g} kg)"
    elif isinstance(p, Incline):
        ramp = next(b for b in scene.bodies if b.body_type == "static" and b.shape == "polygon")
        block = moving[0]
        block.mass = p.mass_kg
        ramp.angle_deg = block.angle_deg = p.angle_deg
        ramp.friction = block.friction = p.friction
        ramp.label, block.label = f"{p.angle_deg:g}° 斜面", f"物块 ({p.mass_kg:g} kg)"
    else:
        for b, mass, side in zip(moving, (p.left_kg, p.right_kg), ("左", "右")):
            b.mass = mass
            b.label = f"{side}侧物体 ({mass:g} kg)"
        if isinstance(p, Impact):
            moving[0].vx, moving[1].vx = p.left_vx, p.right_vx
            for b in moving:
                b.restitution = p.restitution
    scene.validation_notes.append("按题图物理量构造几何和约束，未标注的绘图尺寸为示意")
