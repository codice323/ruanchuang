# 平抛、弹簧振子与混联电路

本地后端新增两个 category，混联仍为 circuit。保留原来的 GET /api/v1/presets 六个场景。前端准备好后使用 GET /api/v1/presets?include_extended=true 获取八个。新增类型需要 1 号和 2 号接入枚举、参数绑定、轨迹绘制，旧客户端发送新题图也可能收到新类别。

## 调用流程

1. POST /api/v1/analyze 使用 multipart 的 image 字段。读取 X-PhysSnap-Source 以区分 online、repaired、local-ocr、mock 等来源。本地示例不能当作识图成功。
2. 原样将场景 JSON 发到 POST /api/v1/theory、/api/v1/knowledge-tree 或 /api/v1/walkthrough。前端按 controls 的 target_id 和 property 写回场景，修改 motion 或 world 后再计算。仅修改 current_value 不会改变物理量。
3. POST /api/v1/trajectory?samples=101 使用相同场景，返回 axes、duration_s 和 points。允许 2 到 501 个等间隔样本，含两端点，仅适用于两类新运动。
4. POST /api/v1/explain 首次讲解只需传 scene，调参后增加 changed_param 和可选 telemetry。用 X-PhysSnap-Source 判断讲解是否来自模型。理论数据与实际测量需分开显示。

### projectile

```json
{"scene_id":"try-p","category":"projectile","title":"平抛","problem_summary":"从平台水平飞出","world":{"gravity":10},"motion":{"height_m":45,"speed_ms":10,"direction":"left"}}
```

质点无空气阻力，初始竖直速度为零。右、上为正，原点在抛出点正下方的落地面。射程 range_m 非负，vx_ms 带符号。落地角 impact_angle_deg 为速度与水平线的锐角。轨迹返回 t_s、x_m、y_m、vx_ms、vy_ms、ay_ms2。场景中球体是示意标记，碰地按质点 y=0 判定。

### spring

```json
{"scene_id":"try-s","category":"spring","title":"弹簧振子","problem_summary":"从平衡位置上方静止释放","motion":{"mass_kg":0.2,"stiffness_n_m":20,"amplitude_m":0.05,"axis":"vertical","start":"negative"}}
```

无阻尼、单自由度，从最大位移静止释放。位移相对平衡位置，horizontal 向右为正，vertical 向下为正。start 为 positive 或 negative。世界坐标 y 向上，竖直振子绘图需要取位移相反数。返回一个周期的时间、位移、速度、加速度、回复力、动能和相对平衡位置的有效势能。竖直情形额外返回静态伸长量。未提供弹簧原长，无法确定绝对长度。前端以 motion 和轨迹为准，不能直接把示意刚体当作已装配弹簧的 Box2D 关节。

### circuit

识题模型内部格式保留 network.stages_ohm，也可发送下列互斥的嵌套描述。接口对外仍返回 circuit_netlist。theory 返回每只电阻的电流、电压、功率和总量。能化简时 connection 中 + 表示串联，∥ 表示并联。编号按网表电阻行顺序，原图若另有编号需核对。

```json
{"network":{"voltage_v":18,"switch_closed":null,"topology":{"parallel":[{"series":[2,{"parallel":[8,8]}]},{"series":[3,3]}]}}}
```

支持一个理想直流源（大于 0 且至多 240 V），阻值 1 至 10¹² Ω。嵌套生成最多 16 个电阻、6 层，布局过密会拒绝。电桥等非串并联结构如有正确的原始网表可用节点法求解，自动识图不保证正确。开路无稳态电流，理想电源短接返回错误。图像摘要仍由同一视觉模型生成，校验不能证明读图无误。

## 测试

在 `backend` 目录运行 `python -m pytest tests/test_motion_network.py tests/test_motion_exam.py tests/test_network_exam.py -q`，可单独验证运动和电路相关用例。
