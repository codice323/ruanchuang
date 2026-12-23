# 物理场景标准化 DSL（JSON Schema）规范 v1.1

本规范是连接 **多模态大模型（VLM）** 与 **Android 端侧确定性引擎（Forge2D 力学引擎 / 纯端侧 MNA 直流电路引擎）** 的核心中间层协议。

## 设计思想
不直接让大模型生成原始渲染代码（容易语法报错、穿模、不稳定），而是让 VLM 输出结构化、强类型的 **PhysicsSceneDSL JSON**，经过后端 `vlm_service.py` Schema 自愈重试环 + `validator.py` 几何与物理一致性校验修复后，交由端侧确定性引擎 60fps 实时渲染。

## 顶层结构

```json
{
  "scene_id": "preset_inclined_01",
  "title": "斜面物块受力与下滑实验",
  "category": "inclined_plane",
  "engine": "mechanics_2d",
  "problem_summary": "质量为 2kg 的物块置于倾角 30° 的粗糙斜面上，动摩擦因数为 0.25。",
  "world": {
    "gravity": 9.8,
    "time_scale": 1.0
  },
  "bodies": [
    {
      "id": "ramp",
      "label": "30° 斜面",
      "shape": "polygon",
      "body_type": "static",
      "x": 0.0,
      "y": -1.8,
      "width": 7.0,
      "height": 4.0,
      "angle_deg": 30.0,
      "mass": 0.0,
      "friction": 0.25,
      "restitution": 0.2,
      "color": "#64748B"
    },
    {
      "id": "block_a",
      "label": "物块 A (2kg)",
      "shape": "box",
      "body_type": "dynamic",
      "x": -1.6,
      "y": 1.6,
      "width": 0.9,
      "height": 0.6,
      "angle_deg": 30.0,
      "mass": 2.0,
      "friction": 0.25,
      "restitution": 0.2,
      "color": "#3B82F6"
    }
  ],
  "joints": [],
  "controls": [
    {
      "id": "ctrl_mass",
      "label": "物块质量",
      "target_id": "block_a",
      "property": "mass",
      "min_value": 0.5,
      "max_value": 20.0,
      "step": 0.5,
      "current_value": 2.0,
      "unit": "kg"
    }
  ],
  "circuit_netlist": null,
  "key_formulas": [
    "F_滑 = m · g · sin(θ)",
    "f = μ · m · g · cos(θ)",
    "a = g · (sin(θ) - μ · cos(θ))"
  ],
  "validation_notes": []
}
```

## 支持的六大场景分类 (`category`)
| `category` | 中文名称 | 引擎 (`engine`) | 核心约束类型 (`joints.type`) |
| :--- | :--- | :--- | :--- |
| `pulley` | 滑轮组 | `mechanics_2d` | `pulley`（Box2D PulleyJoint，自动竖直对齐） |
| `inclined_plane` | 斜面受力 | `mechanics_2d` | 静态斜面 + 动摩擦接触（自动同步双方 $\mu$） |
| `lever` | 杠杆原理 | `mechanics_2d` | `revolute`（支点铰链）+ `weld`（砝码挂载） |
| `collision` | 碰撞运动 | `mechanics_2d` | 初始速度 `vx/vy` + 恢复系数 `restitution` 同步 |
| `pendulum` | 单摆运动 | `mechanics_2d` | `distance`（支持 `length` 摆长实时调节） |
| `circuit` | 电路连接 | `circuit_js` | `circuit_netlist`（兼容 CircuitJS1 网表，端侧 MNA 求解） |

## 参数控制属性 (`controls[].property`)
支持：`mass`、`friction`、`restitution`、`angle_deg`、`gravity`、`vx`、`length`（用于单摆等距离关节）。
