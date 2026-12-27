# Simulation Module（1 号位专属：仿真引擎与物理场景）

## 负责范围
- `engines/`：Box2D（Forge2D）力学引擎、纯 Dart MNA 直流电路求解器
- `canvases/`：力学/电路自定义画布、受力矢量正交分解、幽灵对照组轨迹（Ghost Overlay）
- `presets/`：内置预设物理/电路实验模板（后续新增平抛、弹簧振子、混联电路等）
- 可扩展：`sensors/`（手机陀螺仪实景倾角控制）

## 对外边界
统一通过 [simulation_port.dart](simulation_port.dart) 向 `lab_ui` 暴露接口，不改动 `home/`、`snap/`、`notebook/`、`backend/`。
