from __future__ import annotations

from typing import Literal, Optional
from pydantic import BaseModel, Field


SceneCategory = Literal[
    "pulley",
    "inclined_plane",
    "lever",
    "collision",
    "pendulum",
    "circuit",
    "projectile",
    "spring",
]

EngineType = Literal["mechanics_2d", "circuit_js"]


class WorldConfig(BaseModel):
    gravity: float = Field(default=9.8, ge=0.0, le=30.0, description="重力加速度 m/s^2")
    time_scale: float = Field(default=1.0, ge=0.1, le=2.0, description="仿真时间倍率")


class PhysicsBody(BaseModel):
    id: str
    label: str
    shape: Literal["box", "circle", "polygon"] = "box"
    body_type: Literal["dynamic", "static", "kinematic"] = "dynamic"
    x: float = 0.0
    y: float = 0.0
    width: float = 1.0
    height: float = 1.0
    radius: float = 0.5
    angle_deg: float = 0.0
    mass: float = Field(default=1.0, ge=0.0)
    friction: float = Field(default=0.2, ge=0.0, le=2.0)
    restitution: float = Field(default=0.2, ge=0.0, le=1.0)
    vx: float = 0.0
    vy: float = 0.0
    color: str = "#3B82F6"


class PhysicsJoint(BaseModel):
    id: str
    type: Literal["pulley", "revolute", "distance", "weld"]
    body_a: str
    body_b: str
    anchor_a: tuple[float, float] = (0.0, 0.0)
    anchor_b: tuple[float, float] = (0.0, 0.0)
    ground_anchor_a: Optional[tuple[float, float]] = None
    ground_anchor_b: Optional[tuple[float, float]] = None
    ratio: float = Field(default=1.0, gt=0.0)
    length: Optional[float] = None


class ParameterControl(BaseModel):
    id: str
    label: str
    target_id: str
    property: Literal[
        "mass",
        "friction",
        "restitution",
        "angle_deg",
        "gravity",
        "vx",
        "length",
        "height_m", "speed_ms", "mass_kg", "stiffness_n_m", "amplitude_m",
    ]
    min_value: float
    max_value: float
    step: float = 0.1
    current_value: float
    unit: str = ""


class Projectile(BaseModel, extra="forbid", allow_inf_nan=False):
    height_m: float = Field(gt=0, le=100000)
    speed_ms: float = Field(gt=0, le=10000)
    direction: Literal["left", "right"] = "right"


class Spring(BaseModel, extra="forbid", allow_inf_nan=False):
    mass_kg: float = Field(ge=1e-6, le=1e6)
    stiffness_n_m: float = Field(ge=1e-6, le=1e9)
    amplitude_m: float = Field(gt=0, le=1000)
    axis: Literal["horizontal", "vertical"] = "horizontal"
    start: Literal["positive", "negative"] = "positive"


class PhysicsSceneDSL(BaseModel):
    motion: Projectile | Spring | None = None
    # Optional observations retained across analyze -> theory -> explain.
    exam: dict[str, float | str | bool | list[float]] = Field(default_factory=dict)
    scene_id: str
    title: str
    category: SceneCategory
    engine: EngineType = "mechanics_2d"
    problem_summary: str
    world: WorldConfig = Field(default_factory=WorldConfig)
    bodies: list[PhysicsBody] = Field(default_factory=list)
    joints: list[PhysicsJoint] = Field(default_factory=list)
    controls: list[ParameterControl] = Field(default_factory=list)
    circuit_netlist: Optional[str] = None
    key_formulas: list[str] = Field(default_factory=list)
    validation_notes: list[str] = Field(default_factory=list)


class ExplainRequest(BaseModel):
    scene: PhysicsSceneDSL
    changed_param: str = Field(
        default="请按原题逐项解答所问，给出带单位的数值和简要推导。",
        description="首次讲解可省略。调参时填写学生的操作，例如将木块质量从 2kg 改为 5kg。",
    )
    telemetry: dict = Field(default_factory=dict, description="物理引擎回传的实时遥测数据（速度/加速度/受力）")
    model_base_url: str = Field(default="", description="可选：请求级模型接口地址覆盖（空串=沿用服务端 env）")
    model_api_key: str = Field(default="", description="可选：请求级模型 API 密钥覆盖（空串=沿用服务端 env）")
    model_name: str = Field(default="", description="可选：请求级模型名称覆盖（空串=沿用服务端 env）")


class ExplainResponse(BaseModel):
    explanation: str
    next_suggestion: str
