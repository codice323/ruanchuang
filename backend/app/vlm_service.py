from __future__ import annotations

import base64
import json
import os
import re
from typing import Optional

from openai import AsyncOpenAI
from pydantic import ValidationError

from app.presets import get_preset_scenes
from app.schemas import ExplainRequest, ExplainResponse, PhysicsSceneDSL
from app.validator import compute_theoretical_metrics, validate_and_repair_scene

_JSON_FENCE_RE = re.compile(r"```(?:json)?\s*([\s\S]*?)```", re.IGNORECASE)

SCHEMA_GUIDE = """
严格输出合法 JSON，顶层结构如下（禁止输出注释或多余解释）：
{
  "scene_id": "scene_custom_01",
  "title": "简短中文实验标题",
  "category": "pulley | inclined_plane | lever | collision | pendulum | circuit",
  "engine": "mechanics_2d | circuit_js",
  "problem_summary": "一句话总结题干条件与参数",
  "world": {"gravity": 9.8, "time_scale": 1.0},
  "bodies": [
    {
      "id": "英文唯一ID",
      "label": "中文标注(含关键参数)",
      "shape": "box | circle | polygon",
      "body_type": "dynamic | static | kinematic",
      "x": 0.0, "y": 0.0,
      "width": 1.0, "height": 1.0, "radius": 0.45,
      "angle_deg": 0.0, "mass": 2.0,
      "friction": 0.25, "restitution": 0.2,
      "vx": 0.0, "vy": 0.0, "color": "#3B82F6"
    }
  ],
  "joints": [
    {
      "id": "joint_id",
      "type": "pulley | revolute | distance | weld",
      "body_a": "body_id_1", "body_b": "body_id_2",
      "anchor_a": [0.0, 0.0], "anchor_b": [0.0, 0.0],
      "ground_anchor_a": [-0.75, 3.2], "ground_anchor_b": [0.75, 3.2],
      "ratio": 1.0, "length": 2.5
    }
  ],
  "controls": [
    {
      "id": "ctrl_id", "label": "中文参数名", "target_id": "body_id 或 joint_id 或 world",
      "property": "mass | friction | restitution | angle_deg | gravity | vx | length",
      "min_value": 0.5, "max_value": 20.0, "step": 0.5, "current_value": 2.0, "unit": "kg"
    }
  ],
  "circuit_netlist": null,
  "key_formulas": ["公式1", "公式2"]
}

坐标系与建模硬约束：
1. 力学世界坐标单位为米（m），原点 (0,0) 居中，X 向右为正，Y 向上为正，可见范围约为 x∈[-4.5, 4.5], y∈[-3.0, 3.8]。
2. 斜面(inclined_plane)：必须有 static polygon 刚体(id="ramp", y=-1.8, width=7.0, angle_deg=倾角) 和 dynamic box 物块，两者 friction 相同。
3. 滑轮(pulley)：定滑轮 static circle 在 (0, 3.2) 半径 0.75，两物块 x 分别对齐 -0.75 与 +0.75，使用 pulley 关节连接。
4. 碰撞(collision)：static box 水平面 y=-1.5, height=0.4，两颗 dynamic circle 小球半径相同(如 0.45)，y=-0.85 精确贴地。
5. 单摆(pendulum)：static ceiling 在 (0, 3.0)，dynamic circle bob 用 distance 关节连接且初始距离等于 length，可加 length/gravity/mass 滑块。
6. 电路(circuit)：engine 设为 "circuit_js"，bodies/joints/controls 置空，circuit_netlist 按 CircuitJS1 格式填写（支持 v 电源、s 开关、r 电阻、w 导线，坐标为 160~480 的整数网格）。
""".strip()

SYSTEM_PROMPT = (
    "你是一个严谨的物理仿真建模专家，负责将用户拍摄的物理题目图片或文字描述转化为可在 Box2D / MNA 端侧引擎中直接运行的 PhysicsSceneDSL JSON。\n"
    + SCHEMA_GUIDE
)


def extract_json_payload(raw_text: str) -> str:
    """从大模型返回文本中稳健提取 JSON 字符串，兼容 Markdown 代码块与前后多余文字。"""
    text = (raw_text or "").strip()
    fence_match = _JSON_FENCE_RE.search(text)
    if fence_match:
        text = fence_match.group(1).strip()

    if text.startswith("{") and text.endswith("}"):
        return text

    start = text.find("{")
    end = text.rfind("}")
    if start != -1 and end != -1 and end > start:
        return text[start : end + 1]
    return text


def infer_category_from_text(hint_text: str, fallback: str = "inclined_plane") -> str:
    lower = (hint_text or "").lower()
    if any(k in lower for k in ("滑轮", "pulley", "定滑轮", "动滑轮")):
        return "pulley"
    if any(k in lower for k in ("斜面", "倾角", "斜坡", "incline")):
        return "inclined_plane"
    if any(k in lower for k in ("杠杆", "力矩", "支点", "lever")):
        return "lever"
    if any(k in lower for k in ("碰撞", "动量", "恢复系数", "collision")):
        return "collision"
    if any(k in lower for k in ("单摆", "摆球", "摆长", "pendulum")):
        return "pendulum"
    if any(k in lower for k in ("电路", "电阻", "欧姆", "电压", "电流", "circuit")):
        return "circuit"
    return fallback


def get_model_routing_info() -> dict[str, str]:
    api_key = os.getenv("VLM_API_KEY", "").strip()
    base_url = (
        os.getenv("VLM_BASE_URL", "").strip()
        or "https://dashscope.aliyuncs.com/compatible-mode/v1"
    )
    vlm_model = os.getenv("VLM_MODEL", "").strip() or "qwen3-vl-plus"
    mentor_env = os.getenv("MENTOR_MODEL", "").strip()
    if mentor_env:
        mentor_model = mentor_env
    elif "dashscope.aliyuncs.com" in base_url:
        mentor_model = "qwen-flash"
    else:
        mentor_model = vlm_model
    return {
        "mode": "online" if api_key else "mock",
        "base_url": base_url,
        "vlm_model": vlm_model,
        "mentor_model": mentor_model,
    }


def _resolve_model_config(
    model_base_url: str = "",
    model_api_key: str = "",
    model_name: str = "",
) -> dict[str, str]:
    """Resolve effective model config: non-empty per-request overrides win over env vars."""
    has_override = any(
        (model_base_url.strip(), model_api_key.strip(), model_name.strip())
    )
    base_url = (
        model_base_url.strip()
        or os.getenv("VLM_BASE_URL", "").strip()
        or "https://dashscope.aliyuncs.com/compatible-mode/v1"
    )
    api_key = model_api_key.strip() or os.getenv("VLM_API_KEY", "").strip()
    vlm_model = (
        model_name.strip()
        or os.getenv("VLM_MODEL", "").strip()
        or "qwen3-vl-plus"
    )
    # Server-side MENTOR_MODEL must not leak into a request-scoped override.
    mentor_env = "" if has_override else os.getenv("MENTOR_MODEL", "").strip()
    if mentor_env:
        mentor_model = mentor_env
    elif "dashscope.aliyuncs.com" in base_url:
        mentor_model = "qwen-flash"
    else:
        mentor_model = vlm_model
    return {
        "base_url": base_url,
        "api_key": api_key,
        "vlm_model": vlm_model,
        "mentor_model": mentor_model,
    }


def _get_client(base_url: str = "", api_key: str = "") -> Optional[AsyncOpenAI]:
    resolved = _resolve_model_config(model_base_url=base_url, model_api_key=api_key)
    if not resolved["api_key"]:
        return None
    timeout_sec = float(os.getenv("VLM_TIMEOUT_SECONDS", "45"))
    return AsyncOpenAI(
        api_key=resolved["api_key"],
        base_url=resolved["base_url"],
        timeout=timeout_sec,
    )


def _dashscope_extra_body(base_url: Optional[str] = None) -> dict:
    """Disable Qwen3 extended thinking by default for snappy real-time lab UX."""
    effective = base_url or get_model_routing_info()["base_url"]
    if "dashscope.aliyuncs.com" not in effective:
        return {}
    enable_thinking = os.getenv("VLM_ENABLE_THINKING", "false").strip().lower() == "true"
    return {"extra_body": {"enable_thinking": enable_thinking}}


async def analyze_physics_problem(
    image_bytes: Optional[bytes] = None,
    image_mime: str = "image/jpeg",
    hint_text: str = "",
    fallback_category: str = "inclined_plane",
    client: Optional[AsyncOpenAI] = None,
    max_retries: int = 2,
    model_base_url: str = "",
    model_api_key: str = "",
    model_name: str = "",
) -> PhysicsSceneDSL:
    has_override = any(
        (model_base_url.strip(), model_api_key.strip(), model_name.strip())
    )
    if client is not None:
        active_client = client
    elif has_override:
        active_client = _get_client(base_url=model_base_url, api_key=model_api_key)
    else:
        active_client = _get_client()
    presets = get_preset_scenes()
    resolved_fallback = infer_category_from_text(hint_text, fallback_category)

    # 未配置 API Key 时直接走本地预设 Mock，确保离线/无 Key 也能完整演示
    if active_client is None:
        scene = presets.get(resolved_fallback, presets["inclined_plane"]).model_copy(
            deep=True
        )
        scene.validation_notes.append(
            "当前为本地 Mock 模式（未配置 VLM_API_KEY），已智能加载对应物理模板"
        )
        return validate_and_repair_scene(scene)

    if has_override:
        routing = _resolve_model_config(
            model_base_url, model_api_key, model_name
        )
    else:
        routing = get_model_routing_info()
    resolved_model_name = routing["vlm_model"]
    user_content: list[dict] = []
    if hint_text.strip():
        user_content.append(
            {
                "type": "text",
                "text": f"题目文字/补充说明：{hint_text.strip()}\n请严格输出 PhysicsSceneDSL JSON。",
            }
        )
    else:
        user_content.append(
            {"type": "text", "text": "请识别图中的物理题目并严格输出标准 PhysicsSceneDSL JSON。"}
        )

    if image_bytes:
        b64 = base64.b64encode(image_bytes).decode("utf-8")
        user_content.append(
            {
                "type": "image_url",
                "image_url": {"url": f"data:{image_mime};base64,{b64}"},
            }
        )

    messages: list[dict] = [
        {"role": "system", "content": SYSTEM_PROMPT},
        {"role": "user", "content": user_content},
    ]

    last_error = ""
    for attempt in range(max_retries + 1):
        try:
            response = await active_client.chat.completions.create(
                model=resolved_model_name,
                messages=messages,
                response_format={"type": "json_object"},
                temperature=0.1,
                **_dashscope_extra_body(routing["base_url"]),
            )
            raw = response.choices[0].message.content or "{}"
            cleaned = extract_json_payload(raw)
            data = json.loads(cleaned)
            scene = PhysicsSceneDSL.model_validate(data)
            if attempt > 0:
                scene.validation_notes.append(
                    f"VLM 校验自愈闭环：第 {attempt + 1} 轮自动修复 Schema 校验错误并建模成功"
                )
            return validate_and_repair_scene(scene)
        except (json.JSONDecodeError, ValidationError) as exc:
            last_error = str(exc)
            if attempt >= max_retries:
                break
            # Feed exact schema error back to the VLM for self-repair
            messages.append({"role": "assistant", "content": raw if "raw" in locals() else "{}"})
            messages.append(
                {
                    "role": "user",
                    "content": (
                        f"你上一次输出的 JSON 未通过 PhysicsSceneDSL Schema 校验，错误信息如下：\n"
                        f"{last_error}\n"
                        "请仅修复错误并重新输出完整合法的 JSON 对象，不要包含任何其他文字。"
                    ),
                }
            )
        except Exception as exc:
            last_error = f"{type(exc).__name__}: {exc}"
            break

    # Graceful fallback instead of HTTP 500
    fallback_scene = presets.get(
        resolved_fallback, presets["inclined_plane"]
    ).model_copy(deep=True)
    fallback_scene.validation_notes.append(
        f"VLM 在线识别降级为内置物理模板（原因：{last_error[:120]}）"
    )
    return validate_and_repair_scene(fallback_scene)


def _build_local_explanation(
    req: ExplainRequest, theory: dict[str, float | str]
) -> ExplainResponse:
    formulas = "；".join(req.scene.key_formulas) or "牛顿第二定律 F = m · a"
    theory_hint = ""
    if theory:
        pairs = "，".join(f"{k}={v}" for k, v in list(theory.items())[:3])
        theory_hint = f"（解析公式参考：{pairs}）"

    return ExplainResponse(
        explanation=(
            f"你刚刚调整了【{req.changed_param}】{theory_hint}。"
            f"结合核心公式 {formulas}，观察画布中物体的受力矢量与实时遥测曲线变化，可以直观验证该变量对运动状态的影响。"
        ),
        next_suggestion="试着把关键变量调到临界值（如摩擦平衡点或等质量点），对比理论公式与仿真结果的吻合度！",
    )


async def explain_parameter_change(
    req: ExplainRequest,
    client: Optional[AsyncOpenAI] = None,
    model_base_url: str = "",
    model_api_key: str = "",
    model_name: str = "",
) -> ExplainResponse:
    theory = compute_theoretical_metrics(req.scene)
    has_override = any(
        (model_base_url.strip(), model_api_key.strip(), model_name.strip())
    )
    if client is not None:
        active_client = client
    elif has_override:
        active_client = _get_client(base_url=model_base_url, api_key=model_api_key)
    else:
        active_client = _get_client()
    if active_client is None:
        return _build_local_explanation(req, theory)

    if has_override:
        routing = _resolve_model_config(model_base_url, model_api_key, model_name)
    else:
        routing = get_model_routing_info()
    mentor_model_name = routing["mentor_model"]
    prompt = (
        f"当前物理实验：{req.scene.title}（{req.scene.problem_summary}）。\n"
        f"核心公式：{', '.join(req.scene.key_formulas) or '牛顿第二定律'}。\n"
        f"学生刚刚执行了操作：{req.changed_param}。\n"
        f"标准物理公式解析理论值：{json.dumps(theory, ensure_ascii=False)}。\n"
        f"端侧引擎实时遥测数据：{json.dumps(req.telemetry, ensure_ascii=False)}。\n"
        "请用简洁、严谨且启发式的物理老师口吻，用 2~3 句话解释为什么画面会产生这个现象（可引用理论值与遥测数据对照），"
        '并给出 1 条下一步控制变量探索建议。严格返回 JSON：{"explanation": "...", "next_suggestion": "..."}'
    )
    try:
        response = await active_client.chat.completions.create(
            model=mentor_model_name,
            messages=[{"role": "user", "content": prompt}],
            response_format={"type": "json_object"},
            temperature=0.3,
            **_dashscope_extra_body(routing["base_url"]),
        )
        raw = response.choices[0].message.content or "{}"
        data = json.loads(extract_json_payload(raw))
        return ExplainResponse(
            explanation=data.get("explanation")
            or _build_local_explanation(req, theory).explanation,
            next_suggestion=data.get("next_suggestion")
            or "尝试调整其他变量进行控制变量对比实验。",
        )
    except Exception:
        return _build_local_explanation(req, theory)
