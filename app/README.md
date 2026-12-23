# PhysSnap Android 客户端（Flutter）

PhysSnap（拍物成真）端侧交互式物理仿真客户端，内置：

- **力学引擎**：基于 `Forge2D`（Box2D）的 60fps 端侧刚体仿真，支持手指拖拽（`MouseJoint`）、实时受力矢量箭头、运动轨迹与理论解析值对照。
- **电路引擎**：纯 Dart 实现的改进节点分析法（MNA）直流电路求解器，兼容 CircuitJS1 网表格式，支持开关点按通断与电流粒子动画。
- **端云协同**：支持连接 FastAPI 后端调用 Qwen3-VL 识题建模与 Qwen-Flash 实时原理解析，断网时自动降级至端侧离线仿真模式。

## 常用命令

```bash
flutter pub get
flutter analyze && flutter test
flutter run
flutter build apk --debug
```
