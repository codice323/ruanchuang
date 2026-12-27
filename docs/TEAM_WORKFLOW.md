# PhysSnap 4 人并行开发分工与协作规范

核心原则：**一目录一主人，共享契约冻结，按分支小步合并。**

## 一、 4 人专属目录边界

| 成员 | 角色定位 | 唯一专属目录（他人禁止改动） | 近期并行任务 |
| :--- | :--- | :--- | :--- |
| **1 号** | 仿真引擎与物理场景 | `app/lib/modules/simulation/` | 受力正交分解、新增平抛/弹簧/混联电路场景、陀螺仪实景倾角、幽灵对照组轨迹 |
| **2 号** | App 产品与交互 | `app/lib/modules/home/`<br>`app/lib/modules/snap/`<br>`app/lib/modules/notebook/`<br>`app/lib/modules/lab_ui/` | 首页体验、拍题图片裁剪、错题物理实验本、实验台交互与双曲线对照 UI |
| **3 号** | AI 后端与大模型链路 | `backend/`（全权负责） | Qwen3-VL 拍图准确率优化、校验自愈增强、新增知识树/分幕剧本 REST 接口 |
| **4 号** | 导学插件 + 评测与竞赛交付 | `app/lib/modules/tutor/`<br>`benchmark/`<br>`docs/` | 通过 `TutorSlot` 插件开发知识树/分幕演播、搭建 30 题自动化评测集与消融数据、设计文档/PPT/录屏 |

## 二、 3 条唯一交界契约（公共冻结层）

以下文件改动前**必须在群里对齐**，单独提最小 PR 合并后全员 `git pull`：

1. **前后端接口契约（2 号 ↔ 3 号）**：`docs/physics_dsl_spec.md`、`backend/app/schemas.py`、`app/lib/core/models/physics_scene.dart`、`app/lib/core/services/api_service.dart`
2. **引擎黑盒入口（1 号 → 2 号）**：`app/lib/modules/simulation/simulation_port.dart`
3. **导学插件插槽（4 号 → 2 号）**：`app/lib/modules/tutor/tutor_slot.dart`
4. **全局主题与依赖**：`app/lib/core/theme/manim_theme.dart`、`app/pubspec.yaml`、`backend/requirements.txt`

## 三、 Git 分支与验收规则

- `main` 分支必须始终保持测试全绿：
  - 前端：`cd app && flutter analyze && flutter test`
  - 后端：`cd backend && pytest tests/ -v`
- 每人从 `main` 拉取个人功能分支（如 `feat/sim-gyro`、`feat/ai-ktree`、`feat/app-notebook`、`feat/bench-30`），完成后提 PR 合并，避免多人直接覆盖 `main`。
