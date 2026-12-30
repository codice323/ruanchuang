# PhysSnap 后端联调

手机端请先看[Flutter 接入与验收](MOBILE.md)。直接连接本服务即可，无需启动网页演示。

建议使用 Python 3.11 或更新版本。在 `backend` 目录运行以下命令。

```powershell
python -m pip install -r requirements.txt
python -m pytest tests -q
python -m uvicorn app.main:app --host 127.0.0.1 --port 8000
```

启动后可用 [Swagger](http://127.0.0.1:8000/docs) 调用接口。`GET /health` 显示运行模式和模型名，不验证模型服务的可用性。`GET /api/v1/presets` 默认返回六个场景，追加 `?include_extended=true` 可获取包含平抛运动和弹簧振子的八个场景。混联电路沿用 `circuit`。

需要调用真实模型时，在首次配置时复制 `.env.example` 为 `.env`，填写 `VLM_API_KEY`、`VLM_BASE_URL`、`VLM_MODEL` 和 `MENTOR_MODEL` 后重启服务。模型地址和密钥须属于同一服务商，拍题模型须支持图片输入。使用 DeepSeek 时将地址改为 `https://api.deepseek.com`，两个模型名按账号实际可用的模型填写。服务端密钥只保存在本地，客户端可留空。

## 单摆测试

安装简体中文 OCR 语言包后，可在 Windows 运行 `python -X utf8 check_physics.py`。脚本先跑 pytest，再用 FastAPI TestClient 从题图开始核对建模、几何、滑块、周期、讲解、知识树和三幕实验。默认禁用云端模型，无需启动端口，成功时最后一行显示 `PASS`。

[测试题图](tests/fixtures/pendulum.png)取材于 [Baylor University 物理辅导讲义 Check Your Learning 第 3 题](https://successcenter.web.baylor.edu/sites/g/files/ecbvkj1551/files/2023-04/physics_1408-1420_week_10.pdf#page=5) 的地面部分，已改编为中文并指定偏角和重力加速度。测试只发送 PNG，不发送文件名中的题型、文字提示或预期结果。20 cm、5°、9.8 m/s² 在小角度下得到 0.898 s。控制重力加速度和偏角不变，将摆长改为 40 cm，预期约 1.269 s。

## 手机在本机离线联调

Windows 需安装简体中文 OCR 语言包。以下设置只在当前 PowerShell 窗口内生效。手机设置里也要留空模型密钥。

```powershell
$env:PHYSSNAP_WINDOWS_OCR = '1'
$env:VLM_API_KEY = ' '
python -m uvicorn app.main:app --host 127.0.0.1 --port 8000
```

开启 USB 调试并授权，在另一个窗口执行 `adb reverse tcp:8000 tcp:8000`，手机 FastAPI 地址填 `http://127.0.0.1:8000`。电脑上访问 [Swagger](http://127.0.0.1:8000/docs)。手机可直接选 PNG 测试。OCR 开关默认关闭。开启后，未填 hint_text 且没有可用模型密钥或在线建模失败时才读取本地 PNG/JPEG。系统 PowerShell 子进程采用 RemoteSigned，使用随机临时目录，识别完清理。单张上限 10 MiB，最多两个 OCR 任务并发，子进程超时 12 秒。

本地 OCR 读取文字。离线模式按关键词选基础场景，可提取单摆长度、偏角、质量、斜面倾角、摩擦因数、重力加速度、带 A/B 标号的物块质量、碰撞恢复系数、电源电压与 R1/R2 阻值等明确条件。其余可能使用示例值，须核对场景和 validation_notes。复杂图形和电路拓扑需要视觉模型。

## 云端测试选项

只在允许发送样本到模型服务时使用。另开窗口，在本地 backend/.env 中按 .env.example 配置密钥、地址和模型，执行 `python -X utf8 check_physics.py --online`。样本图、场景和讲解请求会发往配置的模型服务，可能计费。缺少密钥、退回本地、识别错误或未通过数值检查都会失败。不要提交 .env。若请求自带不同的模型地址，需要同时自带对应的密钥。共享部署前应限制可用模型地址并配置访问控制。

## 接口和限制

拍题后，先把 `/analyze` 返回的场景原样发给 `/theory`，再把场景放入 `/explain` 的 `scene` 字段。调参后需要更新场景中的实际物理参数再复算。详见[平抛、弹簧振子与混联电路的接口示例](EXTENDED.md)。

| POST 路径 | 请求 | 结果 |
| --- | --- | --- |
| /api/v1/analyze | multipart 的 image 或 hint_text，可附 fallback_category | PhysicsSceneDSL，注意 validation_notes 中的修复、假设和回退提示 |
| /api/v1/theory | 直接提交场景 JSON | 理论数值，公式不适用时返回 unavailable |
| /api/v1/trajectory?samples=101 | 平抛或弹簧振子的场景 JSON，采样数 2 至 501 | 坐标轴、时长和轨迹点 |
| /api/v1/explain | 首次讲解只传 scene，调参后附 changed_param 和可选 telemetry | explanation、next_suggestion。电路可读取单开关状态、实时电压和各电阻阻值 |
| /api/v1/knowledge-tree | 直接提交场景 JSON | 从目标到定律、先修概念的 nodes、edges 以及 metrics |
| /api/v1/walkthrough | 直接提交场景 JSON | acts 按 predict、test、explain 排列，每项有 text、scene、metrics。4 号可将 scene 传入 TutorSlot 的 onApplyScene |

- 拍题与讲解保留原有成功响应 JSON 契约。Server-Timing 给出处理时间，X-PhysSnap-Source 区分 online、repaired、hybrid、fallback、mock、local-ocr、local。定滑轮的 hybrid 表示公式生成可靠的受力数值和方向，云端模型提供实验建议。健康检查仅表示密钥是否配置。
- 单张上限 10 MiB（413）。按文件特征初筛 PNG、JPEG、WebP、GIF（415），并未完整解码每张图片。空请求或纯图片在离线状态下无法识别时返回 422。云端建模失败且纯图片没有可用 OCR 结果时返回 503。客户端应提示重拍、补充题干或稍后重试。填写文字时仍可能收到带有降级标识的场景。
- 仅服务端配置复用模型连接。同一进程、同一事件循环内同时到达的相同图片请求或讲解请求共享执行，跟随请求响应头含 X-PhysSnap-Shared=1。请求结束后不缓存结果，携带请求级模型配置时不合并。
- 连接失败、鉴权异常或余额不足时返回 503，模型超时可返回 504。客户端应检查 `X-PhysSnap-Source` 和场景中的 `validation_notes`，避免将降级结果计为在线识图成功。
- 模型重试共用拍题调用时间预算，最多 3 轮。ANALYZE_BUDGET_SECONDS 和 EXPLAIN_BUDGET_SECONDS 的上限分别为 40 秒和 12 秒。网络传输、文件解析等另计。
- 对于沿固定斜面下滑的物块，`/api/v1/theory` 返回重力 `weight_n`、支持力 `normal_force_n`、滑动摩擦力大小 `kinetic_friction_n`、沿斜面重力分量 `gravity_parallel_n` 和合力 `sliding_net_force_n`，单位均为 N。合力和 `sliding_accel_ms2` 以沿斜面向下为正。物块停止后不再适用滑动摩擦公式。重力分量和合力不能作为额外的力叠加。将修改后的完整场景提交给该接口即可复算。
- 结构不全的模型输出会重试。外部提交的无效场景会收到 422。超出手机斜面引擎 5° 至 65° 范围时保留理论条件并提示差异。单摆按小角度公式计算。
- 电路理论计算采用理想导线、单个直流源、开关及不小于 1 Ω 的电阻，最多 128 个元件。多开关无法仅凭汇总布尔值还原各开关，应传入更新过的网表。端侧存在微小导线电阻，读数可能略有差异。
- 导学内容由场景规则和实际参数构造，包含可执行的对照实验。手机端知识树与分幕界面由 4 号接入。

### 交互实验的读数

将调参后的完整场景发给 `POST /api/v1/theory`。以下字段与原字段同时返回。知识树和分幕实验的 `metrics` 也采用相同约定。物体 A、B 按场景中动态物体的出现顺序排列。

| 实验 | 读数和约定 |
|---|---|
| 理想定滑轮 | `weight_a_n`、`weight_b_n` 为重力大小，`theoretical_tension_n` 为每侧绳张力。合力 `net_force_a_n`、`net_force_b_n` 均取向上为正，单位 N。两个物块加速度大小相同，合力大小可以不同。 |
| 单摆 | `small_angle_frequency_hz` 为小角度频率。初始角 `initial_angle_deg` 从竖直向下往右为正，`initial_tangential_force_n` 沿角度增大方向为正。区分初始张力 `initial_tension_n` 和最低点的 `bottom_tension_n`、`bottom_speed_ms`。力值使用场景中的质量，原题没给质量时标注演示假设。绳未绷紧等条件下可能缺少相应字段，不要补成零。 |
| 杠杆 | 只给出初始状态。按动态砝码顺序从 1 编号，跳过横梁。由 `load_1_id` 对应物体，`load_1_weight_n`、`load_1_arm_m` 为大小，`load_1_torque_nm` 和 `net_torque_nm` 取逆时针为正。 |
| 一维碰撞 | 向右为正。`impulse_a_ns`、`impulse_b_ns` 为两球的冲量（N·s）。用 `initial_momentum_kgms`、`final_momentum_kgms` 对比总动量。用 `initial_kinetic_energy_j`、`final_kinetic_energy_j`、`kinetic_energy_loss_j` 对比动能。没有接触时长不能求平均碰撞力。 |
| 单电源直流电路 | 按网表电阻出现顺序从 1 编号。`r1_voltage_v`、`r1_current_a` 返回电压和电流大小，`r1_power_w` 为消耗功率。断路时电阻无电流、无分压，电源仍有电压，回路等效电阻为字符串 `∞`。 |
