# PhysSnap 原子物理构件库 & 装配图协议规范（v2.0）

> **目标**：解决多模态大模型（VLM）直接预测裸坐标 `(x, y)` 容易穿模、悬空、无法泛化到组合题的问题。
> 采用 **神经符号（Neuro-Symbolic）三层架构**：
> 1. **3 号（VLM + 轻量 RAG）**：理解题图 → 召回扩展构件与相似装配范例 → 输出 **原子积木装配图（`AssemblyGraph`）**（无需计算任何坐标）。
> 2. **确定性几何装配编译器（`AtomicSceneCompiler`）**：按构件插槽（Slots）与精确三角函数解算坐标 → 编译为标准 `PhysicsSceneDSL`（100% 零穿模、兼容现有端侧引擎与 2 号 UI）。
> 3. **1 号（构件驱动端侧引擎）**：按构件/连接件/场区能力 60fps 实时仿真 + 通用受力矢量分解。

---

## 一、构件分级策略（20 核心常驻 + 13 扩展 RAG = 33 构件，已 100% 端侧实装）

- **Core 层（20 个，永远常驻 System Prompt）**：覆盖 ~80% 中高考常规力学与直流电学题，绝不因 RAG 漏检导致模型幻觉。
- **Extended 层（13 个，进 RAG 按需召回）**：覆盖传送带（含倾斜）、圆弧轨道、板块模型、动滑轮、小灯泡、电磁复合场、弹簧测力计、阿基米德浮力水槽与几何光学（凸透镜/平面镜/光源）。

### 1. 核心常驻层（Core · 20 个）

#### 1.1 力学 · 支撑与地形（5 个）
| `type` | 中文名 | 量化参数 | 命名插槽（Slots） |
| :--- | :--- | :--- | :--- |
| `ground` | 水平地面/轨道 | `length` (m), `friction` ($\mu$), `y` (默认 `-2.2`) | `surface(x)` |
| `wall` | 竖直墙壁 | `side` (`left`/`right`), `height`, `x` | `inner_face(y)` |
| `ceiling` | 天花板横梁 | `length`, `y` (默认 `3.0`) | `bottom(x)` |
| `ramp` | 斜面 | `angle_deg` ($\theta$), `base_width`, `friction` ($\mu$) | `slope(ratio)` (0=顶端, 1=底端), `top`, `bottom` |
| `fulcrum` | 杠杆支点 | `height` | `apex` |

#### 1.2 力学 · 运动物体（4 个）
| `type` | 中文名 | 量化参数 | 命名插槽（Slots） |
| :--- | :--- | :--- | :--- |
| `block` | 刚性物块/滑块 | `mass` (kg), `width`, `height`, `friction`, `vx`, `vy` | `center`, `top`, `bottom`, `left`, `right` |
| `ball` | 小球/质点 | `mass` (kg), `radius`, `restitution` ($e$), `vx`, `vy` | `center`, `top`, `bottom` |
| `beam` | 杠杆横梁 | `length` (m), `mass` | `pivot`, `arm(d)` ($d<0$ 左侧, $d>0$ 右侧) |
| `pulley_wheel` | 定滑轮 | `radius` (默认 `0.42`) | `center`, `left_groove`, `right_groove`, `slope_groove` |

#### 1.3 力学 · 连接件与外力（4 个）
| `type` | 中文名 | 量化参数 | 连接规则 |
| :--- | :--- | :--- | :--- |
| `rope` | 轻绳 | `ratio` (默认 `1.0`), `via` (可选滑轮 id) | `from` ↔ `to`（可绕过 `pulley_wheel`） |
| `spring` | 轻质弹簧 | `stiffness` ($k$, N/m), `rest_length` (m, 可自动推算) | 任意两物体/墙面/斜面顶端之间，沿连线施加 $F=-k\Delta x$ |
| `rod` | 轻杆/摆线 | `length` (m) | 固定距离约束（单摆、圆周摆动） |
| `const_force` | 恒定外力 $F$ | `magnitude` (N), `angle_deg` (0°=向右, 90°=向上, 或 `along_slope`) | 施加在目标刚体质心，并绘制外力矢量箭头 |

#### 1.4 电学 · 直流电路元件（7 个）
| `type` | 中文名 | 量化参数 | 说明 |
| :--- | :--- | :--- | :--- |
| `voltage_source` | 直流电源 | `voltage_v` ($E$), `internal_r` ($r$) | 节点 `n_neg` → `n_pos` |
| `resistor` | 定值电阻 | `resistance_ohm` ($R$) | 节点 `n1` ↔ `n2` |
| `rheostat` | 滑动变阻器 | `min_ohm`, `max_ohm`, `current_ohm` | 自动生成阻值调节滑块 |
| `switch` | 开关 | `closed` (`true`/`false`) | 端侧支持点击通断 |
| `wire` | 理想导线 | — | 拓扑连线 |
| `ammeter` | 电流表 | `branch` | 串联测支路/干路电流 |
| `voltmeter` | 电压表 | `across` | 并联测元件/路端电压 |

---

### 2. 扩展按需层（Extended · 13 个，走 RAG 召回）

| `type` | 中文名 | 量化参数 | 典型适用题型（RAG 检索关键词） |
| :--- | :--- | :--- | :--- |
| `conveyor_belt` | 传送带 | `length`, `speed_ms`, `friction`, `angle_deg`（支持倾斜！） | 水平/倾斜传送带、划痕、共速、逆向折返 |
| `arc_track` | 圆弧轨道 | `radius`, `start_deg`, `end_deg`, `friction` | 1/4 圆弧、半圆槽、过山车、向心力 |
| `board_cart` | 长木板/小车 | `mass`, `length`, `friction`, `vx` | 板块模型、木块叠木板、临界滑动 |
| `movable_pulley` | 动滑轮 | `mass`, `radius` | 动滑轮、滑轮组省力 |
| `bulb` | 小灯泡 | `resistance_ohm`, `rated_power_w`（网表码 `b`） | 灯泡亮暗、实际功率、串并联动态电路 |
| `electric_field` | 匀强电场区 | `ex`, `ey` (N/C), `width`, `height` | 匀强电场、偏转电场、类平抛 |
| `magnetic_field` | 匀强磁场区 | `bz` (T, 正=`·`出屏, 负=`×`入屏), `width`, `height` | 匀强磁场、洛伦兹力、圆周偏转、复合场 |
| `charged_particle` | 带电粒子 | `mass`, `charge` ($q$), `vx`, `vy` | 电子、质子、带电微粒、比荷 |
| `spring_scale` | 弹簧测力计 | `stiffness`, `rest_length` | 测力计示数、浮力称重法、受力测量 |
| `liquid_tank` | 浮力液体容器 | `density` ($\rho$), `width`, `height`, `drag` | 阿基米德浮力、漂浮、沉底、浸入深度 |
| `convex_lens` | 凸透镜 | `focal_length` ($f$), `height` | 凸透镜成像规律、$1/u+1/v=1/f$、实像虚像 |
| `plane_mirror` | 平面镜 | `length`, `angle_deg` | 平面镜反射、入射角=反射角、法线光路 |
| `light_source` | 发光物体/激光光源 | `height`, `vx`, `vy`（支持手拖实时变光路） | 蜡烛成像、物距调节、激光反射 |

---

## 二、装配图 JSON 协议（`AssemblyGraph`）

VLM（3 号）无需计算 `(x, y)` 像素或世界坐标，只需输出如下结构：

```json
{
  "scene_id": "asm_ramp_pulley_01",
  "title": "斜面与定滑轮连接体实验",
  "problem_summary": "倾角 30° 粗糙斜面上放置 2kg 物块 A，经顶端定滑轮用轻绳悬挂 3kg 物块 B。",
  "world": { "gravity": 9.8, "time_scale": 1.0 },
  "primitives": [
    {
      "id": "ramp1",
      "type": "ramp",
      "label": "30° 斜面",
      "params": { "angle_deg": 30, "base_width": 5.6, "friction": 0.2 }
    },
    {
      "id": "p1",
      "type": "pulley_wheel",
      "label": "定滑轮",
      "params": { "radius": 0.36 },
      "place": { "relation": "mount_on", "target": "ramp1", "slot": "top" }
    },
    {
      "id": "block_a",
      "type": "block",
      "label": "物块 A (2kg)",
      "params": { "mass": 2.0, "width": 0.85, "height": 0.55, "friction": 0.2 },
      "place": { "relation": "on_slope", "target": "ramp1", "ratio": 0.52 }
    },
    {
      "id": "block_b",
      "type": "block",
      "label": "物块 B (3kg)",
      "params": { "mass": 3.0, "width": 0.72, "height": 0.72 },
      "place": { "relation": "hang_below", "target": "p1", "drop": 1.8, "side": "left" }
    }
  ],
  "connectors": [
    {
      "id": "rope_ab",
      "type": "rope",
      "from": "block_a",
      "to": "block_b",
      "via": "p1",
      "params": { "ratio": 1.0 }
    }
  ],
  "controls": [
    { "id": "ctrl_m_a", "label": "物块 A 质量", "target_id": "block_a", "property": "mass", "min_value": 0.5, "max_value": 10.0, "step": 0.5, "current_value": 2.0, "unit": "kg" },
    { "id": "ctrl_m_b", "label": "物块 B 质量", "target_id": "block_b", "property": "mass", "min_value": 0.5, "max_value": 10.0, "step": 0.5, "current_value": 3.0, "unit": "kg" }
  ],
  "key_formulas": [
    "T - m_A·g·sin(θ) - f = m_A·a",
    "m_B·g - T = m_B·a"
  ]
}
```

### 支持的相对定位关系（`place.relation`）
- `on_ground`：贴合地面顶部（`x` 可选，默认居中）
- `on_slope`：严格贴合斜面斜边并自动旋转倾角（`target: rampId`, `ratio: 0.15..0.85`）
- `mount_on`：安装在目标插槽上（如 `pulley_wheel` 安装在 `ramp.top` 或 `ceiling.bottom`）
- `hang_below`：垂直悬挂于滑轮或天花板下方（`target`, `drop`, `side: left|right|center`）
- `on_conveyor`：贴合传送带表面左侧/指定比例位置（`target: beltId`, `ratio: 0.1..0.9`）
- `on_top_of`：叠放在另一个物块/木板顶部（板块模型，`target: boardId`, `dx: 0.0`）
- `in_region`：置于场区入口或内部（如带电粒子从磁场左边界入射，`target: fieldId`, `side: left|right|center`）
- `on_arc`：置于圆弧轨道指定比例位置（`target: arcId`, `ratio: 0.03..0.95`）

---

## 三、后端 RAG 索引卡片格式（供 3 号对接）

端侧 [atomic_primitive_catalog.dart](../app/lib/modules/simulation/primitives/atomic_primitive_catalog.dart) 已内置全套 28 个构件的元数据卡片，可通过 `exportCatalogForRag()` 导出标准 JSON 列表，每条卡片结构如下：

```json
{
  "type": "conveyor_belt",
  "tier": "extended",
  "domain": "mechanics",
  "name_zh": "传送带",
  "description": "以恒定带速运行的水平或倾斜传送带，对接触物块按相对滑动方向施加动摩擦直至共速。",
  "tags": ["传送带", "相对滑动", "共速", "划痕", "摩擦力"],
  "slots": ["surface(ratio)", "left_end", "right_end"],
  "params_schema": {
    "length": "float (2.0..8.0, m)",
    "speed_ms": "float (-8.0..8.0, m/s)",
    "friction": "float (0.05..1.5)"
  }
}
```

---

## 四、向下兼容现有 `PhysicsSceneDSL` 的编码约定

为了**零改动 2 号 UI 与现有 `PhysicsSceneDSL` 字段**，编译器将扩展原子构件映射到标准 `PhysicsBody` / `PhysicsJoint`：

| 原子构件 | 编译后的标准 DSL 表示 |
| :--- | :--- |
| `const_force` | `PhysicsJoint(type: 'force', bodyA: targetId, bodyB: targetId, anchorA: [fx, fy])` |
| `conveyor_belt` | `PhysicsBody(id: 'conveyor_...', shape: 'box', bodyType: 'static', vx: beltSpeed, friction: mu)` |
| `electric_field` | `PhysicsBody(id: 'field_e_...', shape: 'box', bodyType: 'kinematic', vx: ex, vy: ey)`（无碰撞传感区） |
| `magnetic_field` | `PhysicsBody(id: 'field_b_...', shape: 'box', bodyType: 'kinematic', angleDeg: bz)`（`bz>0` 出屏 `·`，`bz<0` 入屏 `×`） |
| `charged_particle` | `PhysicsBody(id: 'particle_...', shape: 'circle', bodyType: 'dynamic', mass: m, angleDeg: charge)`（`angleDeg` 存带符号电荷量 $q$，正电荷 $>0$、负电荷 $<0$，在零重力电磁场中受电场力与洛伦兹力） |
| `arc_track` | `PhysicsBody(id: 'arc_track_...', shape: 'polygon', bodyType: 'static', radius: R, width: startDeg, height: endDeg)`（引擎按 24 段圆弧 `EdgeShape` 精确构建光滑圆弧面） |
| `spring_scale` | `PhysicsJoint(type: 'spring_scale', bodyA, bodyB, ratio: k, length: restLen)`（带刻度与实时红针示数） |
| `liquid_tank` | `PhysicsBody(id: 'liquid_...', bodyType: 'kinematic', angleDeg: density, friction: drag)`（无碰撞水槽传感区，按浸入体积施加 $F_{\text{浮}}=\rho V_{\text{排}}g$） |
| `convex_lens` / `plane_mirror` / `light_source` | `id` 前缀 `lens_`（`radius=f`）、`mirror_`（`angleDeg` 倾角）、`light_`（可拖拽光源箭头），端侧实时光路追踪 |
| 扩展电路网表 | `h`（滑动变阻器）、`b`（发光小灯泡）、`a`（串联电流表）、`m`（并联电压表）、`v ... r=2.0`（电源内阻 $r$） |

---

## 五、内置 12 套精选组合模型范例（Few-Shot RAG 种子库）

[atomic_scene_compiler.dart](../app/lib/modules/simulation/primitives/atomic_scene_compiler.dart) 中的 `kAtomicAssemblyExemplars` 已内置并全部通过物理精度单测，可通过 `exportAssemblyExemplarsForRag()` 直接导出给 3 号建立 RAG 范例索引：

1. `asm_ramp_pulley_01`：斜面 + 定滑轮连接体
2. `asm_ramp_spring_01`：斜面 + 轻弹簧振子
3. `asm_conveyor_01`：水平传送带物块加速至共速
4. `asm_conveyor_reverse_01`：传送带逆向冲上减速折返
5. `asm_magnetic_field_01`：匀强磁场带电粒子洛伦兹圆周偏转
6. `asm_electric_field_01`：匀强偏转电场类平抛
7. `asm_crossed_fields_01`：速度选择器（正交电磁复合场 $v = E/B$）
8. `asm_board_block_01`：板块叠放模型（长木板 + 滑块）
9. `asm_const_force_01`：斜向上恒力拉粗糙水平物块
10. `asm_collision_spring_01`：碰撞 + 墙壁弹簧缓冲
11. `asm_arc_track_01`：1/4 圆弧光滑轨道下滑（$v = \sqrt{2gR}$）
12. `asm_double_blocks_rope_01`：水平双物块轻绳牵引连接体（整体法/隔离法）
