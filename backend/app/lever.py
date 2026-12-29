"""Expand vision-extracted loads of a horizontal light lever into the shared scene DSL."""
from pydantic import BaseModel, Field

from app.schemas import ParameterControl, PhysicsBody, PhysicsJoint, PhysicsSceneDSL


class FixedLoad(BaseModel):
    label: str = Field(min_length=1)
    mass_kg: float = Field(gt=0, allow_inf_nan=False)
    arm_m: float = Field(allow_inf_nan=False)


class CenteredLever(BaseModel):
    loads: list[FixedLoad] = Field(min_length=1, max_length=16)


def expand_lever(scene: PhysicsSceneDSL, raw_loads):
    """The pivot is at (0, 0). Negative arms are on the left. Do not guess missing arms."""
    loads = CenteredLever(loads=raw_loads).loads
    loads.sort(key=lambda load: load.arm_m)
    gaps = [b.arm_m - a.arm_m for a, b in zip(loads, loads[1:])]
    if gaps and min(gaps) < .2:
        raise ValueError("核对砝码位置，端侧无法分别放置间隔小于 0.2 m 的砝码")
    extent = max(abs(load.arm_m) for load in loads)
    if extent > 4.1:
        raise ValueError("力臂超出端侧画布范围，请核对单位")
    width = min([.5, *gaps])
    scene.bodies = [
        PhysicsBody(id="fulcrum", label="支点 O", body_type="static", shape="polygon",
                    y=-.8, mass=0, width=.6, height=.8, color="#475569"),
        PhysicsBody(id="beam", label="轻质杠杆", width=2*(extent+.35), height=.2,
                    mass=.01, color="#F59E0B"),
    ]
    scene.joints = [PhysicsJoint(id="pivot", type="revolute", body_a="fulcrum",
                                 body_b="beam", anchor_a=(0, .8))]
    scene.controls = []
    for index, load in enumerate(loads):
        ident = f"load_{index}"
        mass = load.mass_kg
        scene.bodies.append(PhysicsBody(
            id=ident, label=load.label, mass=mass, x=load.arm_m, y=.35, width=width, height=.5,
            color="#3B82F6" if load.arm_m < 0 else "#10B981",
        ))
        scene.joints.append(PhysicsJoint(
            id=f"hook_{index}", type="weld", body_a="beam", body_b=ident,
            anchor_a=(load.arm_m, .1), anchor_b=(0, -.25),
        ))
        scene.controls.append(ParameterControl(
            id=f"mass_{index}", target_id=ident, property="mass", label=f"{load.label}质量",
            min_value=min(.1, mass/2), max_value=max(10, 2*mass), step=min(.1, mass/2),
            current_value=mass, unit="kg",
        ))
    scene.key_formulas = ["τ = −Σ(m · g · x)", "平衡时 Στ = 0"]
    scene.validation_notes.append("按识别的质量和有向力臂生成关节。轻杆仿真质量取 0.01 kg，重心在支点，初始重力矩为零")
