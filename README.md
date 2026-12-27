# PhysSnap（拍物成真）— AI 拍题交互式物理仿真实验室

> 第二十届全国大学生软件创新大赛 · **AI 赋能学习生产力** 赛道参赛项目

## 1. 项目简介

学生用 Android 手机拍摄课本/试卷中的物理题目，系统通过 **多模态大模型（Qwen3-VL）+ 物理合法性校验自愈闭环**，自动识别题目中的物体、参数与约束关系，将其转化为标准化的 **物理场景 DSL（JSON）**，并在 Android 端侧通过 **实时物理引擎（Box2D / Forge2D）与纯端侧直流电路引擎（MNA 改进节点分析法，兼容 CircuitJS1 网表）** 生成可拖拽、可调参、实时受力与理论值对照可视化的交互式物理仿真实验。

支持六大高频核心场景：
1. **斜面受力（Inclined Plane）**
2. **滑轮组（Pulley）**
3. **杠杆原理（Lever）**
4. **碰撞运动（Collision）**
5. **单摆运动（Pendulum）**
6. **电路连接（Circuit）**

应用启动后首先进入**首页**，提供「拍题」（拍照/文字输入 → 后端 `/api/v1/analyze` 识题建模 → 自动载入对应交互仿真）与「仿真场景」（直接进入实验室）双入口，并内置持久化的**全局设置**（FastAPI 后端地址、模型 API 接口地址/密钥/模型名称）。

---

## 2. 目录结构（4 人并行模块化布局）

> 详细分工、接口契约与协作规范见 [docs/TEAM_WORKFLOW.md](docs/TEAM_WORKFLOW.md)。

```text
软创/
├── README.md                  # 项目说明与运行指南
├── docs/                      # [4 号] 协议规范、团队分工、架构与竞赛交付文档
│   ├── physics_dsl_spec.md    #   物理场景 JSON DSL 协议规范 v1.1
│   └── TEAM_WORKFLOW.md       #   4 人并行分工与目录归属规范
├── benchmark/                 # [4 号] 30 题真实物理题自动化评测基准
├── backend/                   # [3 号] Python FastAPI 后端（Qwen3-VL + 自愈校验 + Qwen-Flash）
│   ├── app/
│   ├── tests/                 #   pytest 单元测试
│   └── .env.example           #   阿里云百炼双模型环境变量模板
└── app/                       # Flutter Android 客户端
    └── lib/
        ├── core/              # [公共契约层] models/, services/api_service, theme/manim_theme
        └── modules/
            ├── simulation/    # [1 号] 力学/电路引擎、画布、预设场景（统一经 simulation_port.dart 导出）
            ├── home/          # [2 号] 启动首页与全局设置
            ├── snap/          # [2 号] 拍题识图弹窗
            ├── notebook/      # [2 号] 错题物理实验本
            ├── lab_ui/        # [2 号] 实验台页面与遥测条
            └── tutor/         # [4 号] AI 导学扩展插件（经 TutorSlot 挂载）
```

---

## 3. 架构设计（端云协同 + 大小模型分流）

- **Android 端（Flutter）**：负责拍照/选图、60fps 局部重绘端侧物理仿真与触控拖拽交互、参数滑块动态调节、实时受力矢量箭头、`v-t / I-t` 曲线与理论解析公式实时对照。
- **云端/本地后端（FastAPI）**：
  - **拍题建模（重任务）**：阿里云百炼 `qwen3-vl-plus` + JSON Schema 报错自愈重试环 + 多层几何/物理合法性校验器；
  - **实时讲解（轻任务）**：阿里云百炼 `qwen-flash` + 解析公式理论值注入 + 端侧遥测联动；
  - **请求级模型配置覆盖**：App 全局设置中的模型配置会随 `/api/v1/analyze`（表单字段）与 `/api/v1/explain`（JSON 字段）以 `model_base_url` / `model_api_key` / `model_name` 下发；任一字段非空即覆盖后端环境变量，留空则自动回落 `.env` 配置；
  - **离线降级**：未配置 `VLM_API_KEY` 或网络异常时自动平滑降级为内置 6 大经典实验与公式讲解，确保 100% 可演示。

---

## 4. 快速启动后端

环境要求：Python 3.11+（支持 Conda 或 `venv`）

```bash
# 方式 A：使用 Conda 环境（推荐）
conda create -n physsnap python=3.11 -y
conda activate physsnap
cd backend
pip install -r requirements.txt

# 方式 B：使用 venv
# cd backend && python3 -m venv .venv && source .venv/bin/activate && pip install -r requirements.txt

# 可选：配置阿里云百炼 API Key（留空则运行本地 Mock 演示模式）
cp .env.example .env

# 启动 FastAPI 服务
uvicorn app.main:app --host 0.0.0.0 --port 8000 --reload

# 运行后端单元测试
pytest tests/ -v
```

启动后访问 `http://127.0.0.1:8000/docs` 可直接测试接口，访问 `http://127.0.0.1:8000/health` 可查看当前模型分流与在线状态。
- **Android 模拟器**默认连接本机后端：`http://10.0.2.2:8000`（无需修改）
- **Android 真机**（与电脑同一 Wi-Fi）：在 App 首页「全局设置 → FastAPI 后端地址」中填入 `http://<电脑局域网IP>:8000` 并点击「保存设置」；进入仿真场景后也可点击右上角云朵图标修改
- 首页「全局设置」还支持填写模型接口地址、API Key 与模型名称（保存后持久化，并随拍题/讲解请求下发给后端生效；留空则使用后端环境变量配置）

---

## 5. 运行 Flutter Android 客户端

环境要求：Dart SDK `^3.14.0`（对应 Flutter `3.50+`），Android SDK 与一台可用的 Android 模拟器或真机。

```bash
cd app
flutter pub get

# 静态检查与单元测试
flutter analyze && flutter test

# 运行到已连接的 Android 模拟器 / 真机
flutter run

# 构建 Android Debug APK
flutter build apk --debug
```

### 5.1 从零启动完整流程（模拟器示例）

```bash
# 1) 启动后端（见第 4 节，保持终端窗口运行）
cd backend
uvicorn app.main:app --host 0.0.0.0 --port 8000

# 2) 启动 Android 模拟器（AVD 名称可用 `emulator -list-avds` 查看）
emulator -avd physsnap_x64 -no-snapshot-load -no-audio -gpu swiftshader_indirect

# 3) 确认设备已在线（出现 emulator-5554 即成功）
adb devices

# 4) 构建并安装 App
cd app
flutter build apk --debug
adb install -r build/app/outputs/flutter-apk/app-debug.apk

# 5) 启动 App（也可在模拟器桌面点击 PhysSnap 图标）
adb shell am start -n com.physsnap.physsnap/.MainActivity
```

启动后首先进入**首页**：
- **01 拍题**：拍照/输入题目文字 → 后端识题建模 → 自动进入仿真实验页；
- **02 仿真场景**：直接进入实验页，选择六大预置物理场景（斜面、滑轮、杠杆、碰撞、单摆、电路）；
- **全局设置**：FastAPI 后端地址与模型 API 配置，保存后持久化。

> Windows PowerShell 下如需用 `venv`：将第 4 节的 `source .venv/bin/activate` 替换为 `.venv\Scripts\Activate.ps1`，或用 `.venv\Scripts\python.exe -m uvicorn app.main:app --host 0.0.0.0 --port 8000` 直接启动。
> 若模拟器无法启动或缺少 AVD，可先创建（本机实测可用 Android 28 镜像）：`avdmanager create avd -n physsnap_x64 -k "system-images;android-28;google_apis;x86_64"`（镜像包名以 `sdkmanager --list` 实际安装的为准）。
