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

---

## 2. 目录结构

```text
软创/
├── README.md                  # 项目说明与运行指南
├── docs/
│   └── physics_dsl_spec.md    # 物理场景 JSON DSL 协议规范 v1.1
├── backend/                   # Python FastAPI 后端（Qwen3-VL 识题 + 自愈校验 + Qwen-Flash 实时讲解）
│   ├── app/
│   ├── tests/                 # pytest 单元测试
│   └── .env.example           # 阿里云百炼双模型环境变量模板
└── app/                       # Flutter Android 端侧物理仿真实验室（Forge2D / 纯 Dart MNA）
```

---

## 3. 架构设计（端云协同 + 大小模型分流）

- **Android 端（Flutter）**：负责拍照/选图、60fps 局部重绘端侧物理仿真与触控拖拽交互、参数滑块动态调节、实时受力矢量箭头、`v-t / I-t` 曲线与理论解析公式实时对照。
- **云端/本地后端（FastAPI）**：
  - **拍题建模（重任务）**：阿里云百炼 `qwen3-vl-plus` + JSON Schema 报错自愈重试环 + 多层几何/物理合法性校验器；
  - **实时讲解（轻任务）**：阿里云百炼 `qwen-flash` + 解析公式理论值注入 + 端侧遥测联动；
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
- **Android 模拟器**自动连接本机后端：`http://10.0.2.2:8000`
- **Android 真机**（与电脑同一 Wi-Fi）：在 App 右上角云朵设置中填入 `http://<电脑局域网IP>:8000`

---

## 5. 运行 Flutter Android 客户端

环境要求：Dart SDK `^3.14.0`（对应 Flutter `3.50+`），Android SDK。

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
