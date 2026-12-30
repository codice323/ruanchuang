from __future__ import annotations

import asyncio
import hashlib
import time
from pathlib import Path
from typing import Optional

from dotenv import load_dotenv
from fastapi import FastAPI, File, Form, HTTPException, Response, UploadFile
from fastapi.middleware.cors import CORSMiddleware
from fastapi.exceptions import RequestValidationError
from fastapi.responses import JSONResponse

from app.scene_checks import check_structure
from app.tutor import knowledge_tree, walkthrough
from app.validator import compute_theoretical_metrics, validate_and_repair_scene
from app.presets import get_preset_scenes
from app import motion
from app.schemas import ExplainRequest, ExplainResponse, PhysicsSceneDSL
from app.solution import ProblemSolution, solve_problem
from app.vlm_service import (
    analyze_physics_problem,
    explain_parameter_change,
    get_model_routing_info,
    result_source,
    model_lifespan,
)

load_dotenv(Path(__file__).resolve().parent.parent / ".env")

app = FastAPI(
    lifespan=model_lifespan,
    title="PhysSnap API - AI 拍题物理仿真后端",
    version="0.1.0",
)

app.add_middleware(
    CORSMiddleware,
    allow_origins=["*"],
    allow_credentials=False,
    expose_headers=["Server-Timing", "X-PhysSnap-Source", "X-PhysSnap-Shared"],
    allow_methods=["*"],
    allow_headers=["*"],
)


@app.exception_handler(RequestValidationError)
async def input_error(request, exc):
    # Never echo request bodies, pictures or request-scoped credentials in errors.
    errors = [{"loc": err["loc"], "msg": err["msg"], "type": err["type"]}
              for err in exc.errors()[:12]]
    return JSONResponse(status_code=422, content={"detail": errors})


def _image_type(data: bytes):
    if data.startswith(b"\x89PNG\r\n\x1a\n") and data[12:16] == b"IHDR" and b"IEND" in data[-32:]:
        return "image/png"
    if data.startswith(b"\xff\xd8\xff") and b"\xff\xd9" in data[-64:]:
        return "image/jpeg"
    if data.startswith(b"RIFF") and data[8:12] == b"WEBP" and len(data) >= 24:
        return "image/webp"
    if data[:6] in (b"GIF87a", b"GIF89a") and len(data) >= 14:
        return "image/gif"
    raise HTTPException(415, "请上传有效的 PNG、JPEG、WebP 或 GIF 图片")


# Only identical simultaneous requests share work. Never retain pictures/results after completion.
_pending = {}


async def _run_once(key, operation, response):
    loop = asyncio.get_running_loop()
    key = (loop, key)
    task = _pending.get(key)
    if task is None:
        async def run():
            try:
                value = await operation()
                return value, result_source.get()
            finally:
                _pending.pop(key, None)

        task = loop.create_task(run())
        _pending[key] = task
    else:
        response.headers["X-PhysSnap-Shared"] = "1"
    value, source = await asyncio.shield(task)
    result_source.set(source)
    return value


@app.get("/health")
async def health() -> dict:
    routing = get_model_routing_info()
    return {
        "status": "ok",
        "service": "physsnap-backend",
        "mode": routing["mode"],
        "vlm_model": routing["vlm_model"],
        "mentor_model": routing["mentor_model"],
    }


@app.get("/api/v1/presets", response_model=list[PhysicsSceneDSL])
async def list_presets(include_extended: bool = False) -> list[PhysicsSceneDSL]:
    scenes = get_preset_scenes()
    if include_extended:
        scenes.update(motion.motion_presets())
    return list(scenes.values())


async def _read_problem(image: Optional[UploadFile], hint_text: str) -> tuple[Optional[bytes], str]:
    limit = 10 * 1024 * 1024
    image_bytes = await image.read(limit + 1) if image is not None else None
    if image_bytes is not None and len(image_bytes) > limit:
        raise HTTPException(413, "请上传小于等于 10 MB 的图片")
    if not image_bytes and not hint_text.strip():
        raise HTTPException(422, "请上传题图或输入题目文字")
    return image_bytes, _image_type(image_bytes) if image_bytes else "image/jpeg"


@app.post("/api/v1/solve", response_model=ProblemSolution)
async def solve(
    response: Response,
    image: Optional[UploadFile] = File(default=None),
    hint_text: str = Form(default="", max_length=8000),
    model_base_url: str = Form(default=""),
    model_api_key: str = Form(default=""),
    model_name: str = Form(default=""),
) -> ProblemSolution:
    """提交单道物理题的题图或文字，直接获取题干、分步解答和答案，无需创建实验。"""
    started = time.perf_counter()
    image_bytes, image_mime = await _read_problem(image, hint_text)

    def operation():
        return solve_problem(image_bytes=image_bytes, image_mime=image_mime, hint_text=hint_text,
                             model_base_url=model_base_url, model_api_key=model_api_key, model_name=model_name)

    if any((model_base_url, model_api_key, model_name)):
        solution = await operation()
    else:
        key = ("solve", hashlib.sha256(image_bytes or b"").digest(), hint_text)
        solution = await _run_once(key, operation, response)
    _timing(response, started)
    if solution is None:
        source = result_source.get()
        code, message = {
            "unconfigured": (503, "未配置在线解题模型，请检查服务端模型设置。"),
            "unreadable": (422, "请保留一道清晰完整的物理题，包括图中标注和所求问题。"),
            "invalid_response": (502, "模型没有返回完整的解答过程，请重试。"),
        }.get(source, (502, "解题服务暂时无法处理本题，请检查模型设置或稍后重试。"))
        raise HTTPException(code, message, headers={"X-PhysSnap-Source": source,
                                                   "Server-Timing": response.headers["Server-Timing"]})
    return solution


@app.post("/api/v1/analyze", response_model=PhysicsSceneDSL)
async def analyze_problem(
    response: Response,
    image: Optional[UploadFile] = File(default=None),
    hint_text: str = Form(default=""),
    fallback_category: str = Form(default="inclined_plane"),
    model_base_url: str = Form(default=""),
    model_api_key: str = Form(default=""),
    model_name: str = Form(default=""),
) -> PhysicsSceneDSL:
    """上传物理题目图片或文字描述，返回标准化物理仿真场景 DSL（可携带请求级模型配置覆盖）"""
    started = time.perf_counter()
    image_bytes, image_mime = await _read_problem(image, hint_text)
    options = dict(
        image_bytes=image_bytes,
        image_mime=image_mime,
        hint_text=hint_text,
        fallback_category=fallback_category,
        model_base_url=model_base_url,
        model_api_key=model_api_key,
        model_name=model_name,
    )
    if image_bytes and not any((model_base_url, model_api_key, model_name)):
        key = ("image", hashlib.sha256(image_bytes).digest(), hint_text, fallback_category)
        scene = await _run_once(key, lambda: analyze_physics_problem(**options), response)
    else:
        scene = await analyze_physics_problem(**options)
    _timing(response, started)
    if image_bytes and not hint_text.strip() and result_source.get() in ("fallback", "mock"):
        status = 503 if result_source.get() == "fallback" else 422
        raise HTTPException(status, "未能可靠识别题图，请检查模型连接、重拍或补充题干。未使用示例代替原题。",
                            headers={"X-PhysSnap-Source": result_source.get(),
                                     "Server-Timing": response.headers["Server-Timing"]})
    return scene


def _timing(response: Response, started: float):
    response.headers["Server-Timing"] = f"app;dur={(time.perf_counter()-started)*1000:.2f}"
    response.headers["X-PhysSnap-Source"] = result_source.get()
    source = result_source.get()
    if source == "unmodelable":
        raise HTTPException(422, "题图不完整或超出支持范围，请保留清晰的单题、数值和示意图。",
                            headers={"X-PhysSnap-Source": source,
                                     "Server-Timing": response.headers["Server-Timing"]})
    if source in ("timeout", "connection"):
        message = ("在线请求超时，请稍后重试，无需重新裁图。" if source == "timeout"
                   else "连接在线模型服务失败。请检查网络后重试。")
        raise HTTPException(504 if source == "timeout" else 503, message,
                            headers={"X-PhysSnap-Source": source,
                                     "Server-Timing": response.headers["Server-Timing"]})
    if source in ("billing", "authentication"):
        message = ("模型服务商提示账户欠费或余额不足。请在服务商控制台检查余额，恢复服务后再试。"
                   if source == "billing" else "模型服务商未通过身份验证。请核对接口地址与 API Key 是否属于同一服务商。")
        raise HTTPException(503, message,
                            headers={"X-PhysSnap-Source": source,
                                     "Server-Timing": response.headers["Server-Timing"]})


@app.post("/api/v1/explain", response_model=ExplainResponse)
async def explain_change(req: ExplainRequest, response: Response) -> ExplainResponse:
    """当学生在手机上拖动参数滑块后，由 AI 物理导师结合引擎遥测数据实时讲解原理"""
    started = time.perf_counter()
    _validated(req.scene)
    def explain():
        return explain_parameter_change(req, model_base_url=req.model_base_url,
                                        model_api_key=req.model_api_key, model_name=req.model_name)
    if not any((req.model_base_url, req.model_api_key, req.model_name)):
        key = ("explain", hashlib.sha256(req.model_dump_json().encode()).digest())
        answer = await _run_once(key, explain, response)
    else:
        answer = await explain()
    _timing(response, started)
    return answer


def _validated(scene: PhysicsSceneDSL):
    try:
        if scene.category == "circuit":
            check_structure(scene)
        return validate_and_repair_scene(scene)
    except ValueError as exc:
        raise HTTPException(422, str(exc)) from exc


@app.post("/api/v1/trajectory")
async def get_trajectory(scene: PhysicsSceneDSL, samples: int = 101):
    """平抛至落地或弹簧一个周期，含两个端点。"""
    if scene.category not in motion.MODELS or not 2 <= samples <= 501:
        raise HTTPException(422, "仅支持 projectile 或 spring，采样点数为 2 到 501")
    return motion.trajectory(_validated(scene), samples)


@app.post("/api/v1/theory")
async def theory(scene: PhysicsSceneDSL):
    """根据当前场景独立复算理论值。"""
    return compute_theoretical_metrics(_validated(scene))


@app.post("/api/v1/knowledge-tree")
async def get_knowledge_tree(scene: PhysicsSceneDSL):
    """从求解目标反推所用定律和先修概念。"""
    return knowledge_tree(_validated(scene))


@app.post("/api/v1/walkthrough")
async def get_walkthrough(scene: PhysicsSceneDSL):
    """三幕控制变量实验，每幕带可直接应用的完整场景。"""
    try:
        return walkthrough(_validated(scene))
    except ValueError as exc:
        raise HTTPException(422, str(exc)) from exc
