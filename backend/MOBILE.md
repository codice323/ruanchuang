# Flutter 接入与验收

手机直接访问 FastAPI。运行 [README](README.md) 的安装和启动命令后，电脑用 [Swagger](http://127.0.0.1:8000/docs) 检查请求。联调可以先用预设和本地讲解，拍照识题再配置服务端模型。页面、浏览器和手机端 API Key 均可省去。

| 设备 | App 设置中的后端地址 | 准备 |
|---|---|---|
| Android 真机通过 USB | `http://127.0.0.1:8000` | 打开 USB 调试并授权，电脑执行 `adb reverse tcp:8000 tcp:8000`，重连后再检查转发 |
| Android 官方模拟器 | `http://10.0.2.2:8000` | 使用模拟器访问宿主机的地址 |

地址末尾无需加 `/api/v1`。手机模型密钥留空即可使用服务端设置。手机先打开后端地址的 `/health`，确认返回 `status=ok`。这一步只检查可达性。当前服务未做用户认证，联调建议使用本机端口转发。

## 拍题到调参

1. `POST /api/v1/analyze` 发送 multipart 表单。二进制文件字段为 `image`，可选 `hint_text` 与 `fallback_category`。建议裁到一道完整题，保留所有图、条件和小问。客户端无需识别电阻端点、表头和测微器刻线。后端对清晰的规则图形尝试提取位置，过大、倾斜、模糊或有歧义时可能只由模型读图。
2. 保存返回的完整场景 JSON。保留一份原始场景供重置，再创建独立副本用于调参。首次向 `POST /api/v1/explain` 发 `{"scene": <完整场景>}`，读取 `explanation` 和 `next_suggestion`。这两个字段是纯文本。可与 `POST /api/v1/theory` 并行，后者的请求体直接用场景，遇到 `unavailable` 显示原因。
3. 用 `controls` 中的 `target_id` 定位 `world`、`motion` 或同 ID 的刚体、关节，写回 `property` 对应的真实值，并同步 `current_value`。松手后重算，向 `/api/v1/explain` 发包含 `scene`、`changed_param` 和可选 `telemetry` 的 JSON。例子见下文。切换题目或再次调参后，丢弃旧请求的迟到响应。
4. 电路用 `circuit_netlist`。讲解支持实时数据，例如 `{"total_voltage_v":24,"switch_closed":true,"resistors":{"R1":{"ohms":4},"R2":{"ohms":6}}}`。多开关或重新请求理论值时应直接更新网表。界面滑块范围要覆盖原题值，避免把 4 Ω 显示成 10 Ω。
5. `/api/v1/knowledge-tree` 和 `/api/v1/walkthrough` 直接接收完整场景。分幕返回的每个 `acts[i].scene` 都可以直接应用。

## 现有手机代码的接入点

- [API 服务](../app/lib/core/services/api_service.dart) 已有健康检查、六类预设、拍题和调参讲解。新运动接入后，可取 `GET /api/v1/presets?include_extended=true` 的八个预设。串联、并联、混联都属于 `circuit`。
- [场景模型](../app/lib/core/models/physics_scene.dart) 当前序列化会丢弃 `motion` 和 `exam`。请在解析、复制、回传时保留两个字段，或从完整 JSON 副本更新。缺少 `motion` 会使新运动复算失败，丢弃 `exam` 会损失原题观测条件。
- [实验台](../app/lib/modules/lab_ui/lab_screen.dart) 需要按 `category` 分流 `projectile`、`spring`。两类用 `POST /api/v1/trajectory?samples=101`，请求体直接传场景，客户端按 `t_s` 插值播放。每次调参请求一次，避免逐帧请求。参见[坐标和单位](EXTENDED.md)。旧版尚未支持时应提示该题暂不支持仿真，避免当作普通刚体运动。
- 当前客户端拍题超时 45 秒，讲解超时 15 秒。后端模型预算上限分别为 40 秒和 12 秒，上传及网络延迟另计。客户端遇到非 200 时会静默回退，建议保留原图并显示 `detail`。413 表示图片超过 10 MiB，415 表示格式异常，422 表示输入或题图不适用，503 表示模型不可用，504 表示超时。校验错误的 `detail` 也可能是数组。
- 读取响应头 `X-PhysSnap-Source`、`Server-Timing` 和场景 `validation_notes`。只有 `online`、`repaired` 表示在线建模成功。离线预设、OCR 结果和降级结果都应在界面标注来源。

## 无密钥验收

以下 PowerShell 命令在后端未配置模型密钥时运行，不依赖手机页面。使用已配置密钥的服务执行最后一条会触发模型调用。

```powershell
$api = 'http://127.0.0.1:8000/api/v1'
$scene = (Invoke-RestMethod "$api/presets?include_extended=true") | Where-Object category -eq 'projectile'
$scene.motion.speed_ms = 12
($scene.controls | Where-Object property -eq 'speed_ms').current_value = 12
$body = $scene | ConvertTo-Json -Depth 30 -Compress
Invoke-RestMethod "$api/theory" -Method Post -ContentType 'application/json; charset=utf-8' -Body $body
$track = Invoke-RestMethod "$api/trajectory?samples=61" -Method Post -ContentType 'application/json; charset=utf-8' -Body $body
$track.points.Count
$payload = @{scene=$scene; changed_param='水平初速度调到 12 m/s'} | ConvertTo-Json -Depth 30 -Compress
Invoke-RestMethod "$api/explain" -Method Post -ContentType 'application/json; charset=utf-8' -Body $payload
```

平抛预设高度 5 m、重力加速度 9.8 m/s²。水平速度从 6 调到 12 m/s 后，射程约 12.12 m，落地时间约 1.01 s，轨迹 61 点，讲解返回两段文字。离线接口回归使用 `python -m pytest tests/test_mobile_api.py -q`。
