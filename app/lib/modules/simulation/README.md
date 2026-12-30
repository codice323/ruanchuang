# Simulation Module（1 号位专属：仿真引擎与物理场景）

## 负责范围
- `engines/`：Box2D（Forge2D）力学引擎、纯 Dart MNA 直流电路求解器
- `canvases/`：力学/电路自定义画布、受力矢量正交分解、幽灵对照组轨迹（Ghost Overlay）
- `presets/`：内置预设物理/电路实验模板（后续新增平抛、弹簧振子、混联电路等）
- 可扩展：`sensors/`（手机陀螺仪实景倾角控制）

## 对外边界
统一通过 [simulation_port.dart](simulation_port.dart) 向 `lab_ui` 暴露接口，不改动 `home/`、`snap/`、`notebook/`、`backend/`。

## 画布缩放与双击命中协作接口（对接 2 号位）

1. **固定前景图层（图例、自适应标尺、残影标记、杠杆/碰撞看板不随画布缩放）**
   - 内层可缩放画布传 `showOverlay: false`：
     - `MechanicsCanvas(..., showOverlay: false)`
     - `CircuitCanvas(..., showOverlay: false)`
   - 外层固定 `Stack` 叠放独立前景图层（内置 `IgnorePointer`，不拦截手势）：
     - `MechanicsOverlay(engine: ..., repaint: ..., showVectors: ..., showDecomposition: ..., zoomScale: currentScale)`（标尺会自动按 `zoomScale` 适配 `1 m / 0.5 m / 0.2 m / 0.1 m`）
     - `CircuitOverlay(engine: ..., repaint: ...)`

2. **精确物体命中接口（用于判断双击是否落在绘制物体上）**
   - 传入经视图逆变换后的**未缩放画布局部坐标** `canvasLocalPos` 和画布尺寸 `canvasSize`：
     - `MechanicsCanvas.hitTestBody(engine, canvasLocalPos, canvasSize, includeStatic: true, touchPaddingPx: 8.0)` → 返回命中的刚体 `id` 或 `null`
     - `CircuitCanvas.hitTestElement(engine, canvasLocalPos, canvasSize, switchesOnly: false, hitRadiusPx: 22.0)` → 返回命中的电路元件 `id` 或 `null`
     - 如需直接坐标换算：`MechanicsCanvas.toWorld(...)` / `MechanicsCanvas.toScreen(...)` / `MechanicsCanvas.pixelsPerMeter(size)`
