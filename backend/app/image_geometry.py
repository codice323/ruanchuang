"""Extract optional visual evidence on the server, including for plain mobile uploads."""
import asyncio
from io import BytesIO
import json
import logging
from threading import BoundedSemaphore

import numpy as np
from PIL import Image, ImageOps

from app.meter_geometry import meter_positions
from app.scale_geometry import dial_geometry
from app.wire_geometry import trace_wires


_slots = BoundedSemaphore(2)
_MAX_PIXELS = 4_000_000


def _extract(data: bytes) -> str:
    # Keep the slot until the actual worker finishes, even if the HTTP task times out.
    if not _slots.acquire(blocking=False):
        return ""
    try:
        with Image.open(BytesIO(data), formats=("JPEG", "PNG", "WEBP", "GIF")) as original:
            if original.width * original.height > 12_000_000 or min(original.size) < 60:
                return ""
            original.thumbnail((2304, 2304))
            if original.width * original.height > _MAX_PIXELS:
                original.thumbnail((2000, 2000))
            image = ImageOps.exif_transpose(original)
            if "A" in image.getbands() or "transparency" in image.info:
                rgba = image.convert("RGBA")
                image = Image.new("RGB", rgba.size, "white")
                image.paste(rgba, mask=rgba.getchannel("A"))
            rgb = np.asarray(image.convert("RGB"))
        ink = rgb.sum(axis=2, dtype=np.uint16) < 400
        marks, widths = dial_geometry(rgb[:, :, 0] < 130)
        if marks:
            hint = ("若为单摆测量题，请按从上到下顺序抄录图(a)和图(b)长刻线旁的印刷整数，"
                    f"分别填写 empty_labels 的 {len(marks[0])-1} 项和 loaded_labels 的 {len(marks[1])-1} 项。"
                    "main_mm 取图(b)主尺最后露出的半毫米或整毫米，不估读小数。"
                    "\n测微器刻线=" + json.dumps(marks))
            if all(0 < w < 1024 for row in widths for w in row):
                hint += "\n标注宽度=" + json.dumps(widths)
            return hint
        positions = meter_positions(ink)
        if positions:
            return ("若为电路题，下列矩形电阻可能与电流表直接相连。按行号和横坐标百分比核对原图，"
                    "用实际标注填写 ammeter_ohms。\n表端候选=" + json.dumps(positions))
        layout = trace_wires(ink)
        if layout:
            return ("若为电路题，请核对矩形电阻的端点候选。每项为行号、横坐标百分比、左端和右端节点，"
                    "同名表示导线相连，P 和 N 为外侧导线。阻值和电压必须读图。\n视觉端点=" + json.dumps(layout))
    except (OSError, ValueError, SyntaxError, Image.DecompressionBombError, EOFError) as exc:
        logging.getLogger("uvicorn.error").info("Skipping diagram hints: %s", type(exc).__name__)
    finally:
        _slots.release()
    return ""


async def diagram_hint(data: bytes, deadline: float) -> str:
    """Leave the model most of the shared deadline. Pixel hints are optional."""
    budget = min(2.0, (deadline - asyncio.get_running_loop().time()) * .1)
    if budget <= 0 or len(data) < 32:
        return ""
    try:
        async with asyncio.timeout(budget):
            return await asyncio.to_thread(_extract, data)
    except TimeoutError:
        return ""
