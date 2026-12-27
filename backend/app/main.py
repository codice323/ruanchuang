from __future__ import annotations

from pathlib import Path
from typing import Optional

from dotenv import load_dotenv
from fastapi import FastAPI, File, Form, UploadFile
from fastapi.middleware.cors import CORSMiddleware

from app.presets import get_preset_scenes
from app.schemas import ExplainRequest, ExplainResponse, PhysicsSceneDSL
from app.vlm_service import (
    analyze_physics_problem,
    explain_parameter_change,
    get_model_routing_info,
)

load_dotenv(Path(__file__).resolve().parent.parent / ".env")

app = FastAPI(
    title="PhysSnap API - AI 拍题物理仿真后端",
    version="0.1.0",
)

app.add_middleware(
    CORSMiddleware,
    allow_origins=["*"],
    allow_credentials=True,
    allow_methods=["*"],
    allow_headers=["*"],
)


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
async def list_presets() -> list[PhysicsSceneDSL]:
    """返回内置 6 大经典物理实验场景（滑轮组、斜面、杠杆、碰撞、单摆、电路）"""
    return list(get_preset_scenes().values())


@app.post("/api/v1/analyze", response_model=PhysicsSceneDSL)
async def analyze_problem(
    image: Optional[UploadFile] = File(default=None),
    hint_text: str = Form(default=""),
    fallback_category: str = Form(default="inclined_plane"),
    model_base_url: str = Form(default=""),
    model_api_key: str = Form(default=""),
    model_name: str = Form(default=""),
) -> PhysicsSceneDSL:
    """上传物理题目图片或文字描述，返回标准化物理仿真场景 DSL（可携带请求级模型配置覆盖）"""
    image_bytes = await image.read() if image is not None else None
    image_mime = image.content_type or "image/jpeg" if image is not None else "image/jpeg"
    return await analyze_physics_problem(
        image_bytes=image_bytes,
        image_mime=image_mime,
        hint_text=hint_text,
        fallback_category=fallback_category,
        model_base_url=model_base_url,
        model_api_key=model_api_key,
        model_name=model_name,
    )


@app.post("/api/v1/explain", response_model=ExplainResponse)
async def explain_change(req: ExplainRequest) -> ExplainResponse:
    """当学生在手机上拖动参数滑块后，由 AI 物理导师结合引擎遥测数据实时讲解原理"""
    return await explain_parameter_change(
        req,
        model_base_url=req.model_base_url,
        model_api_key=req.model_api_key,
        model_name=req.model_name,
    )
