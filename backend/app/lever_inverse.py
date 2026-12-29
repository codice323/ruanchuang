"""Horizontal equilibrium of two loads whose arms or weights may be unknown."""

import math
from typing import Annotated

from pydantic import BaseModel, Field

from app.lever import expand_lever
from app.schemas import PhysicsSceneDSL


BALANCE_PROMPT = """
杠杆静力反算：仅当题目明确要求或已处于水平平衡，支点左右各有一个竖直向下负载，杆重忽略或通过支点时，优先输出 category="lever" 和顶层 lever_balance 对象，代替 lever_loads。保留 scene_id、title、world、problem_summary、observed_text。不得把一般的“判断是否平衡”强行设为平衡。
lever_balance 只填写题图或文字直接给出的已知数字。左侧质量 left_kg 或左侧重量 left_weight_n 二选一，右侧 right_kg 或 right_weight_n 二选一。左、右力臂分别为 left_arm_m、right_arm_m，均为到支点的正距离（米）。若给出板重且作用线经过支点，用 beam_weight_n。若给出支点向上反力，用 reaction_n。单位 N 的力不能直接当 kg。m、W、? 等未知量请省略，不猜数、不填 0、不提前计算、不抄选择项。程序会由力和力矩平衡反推。题干摘要保留原始设问、单位及各选项。无足够信息时仍只提供已知量。
""".strip()

Positive = Annotated[float, Field(gt=0, allow_inf_nan=False)]
_MARKER = "水平杠杆静力反算"
_WEIGHTED = "板重通过支点"


class BalanceData(BaseModel, extra="forbid", strict=True):
    left_kg: Positive | None = None
    right_kg: Positive | None = None
    left_weight_n: Positive | None = None
    right_weight_n: Positive | None = None
    left_arm_m: Positive | None = None
    right_arm_m: Positive | None = None
    beam_weight_n: float = Field(default=0, ge=0, allow_inf_nan=False)
    reaction_n: Positive | None = None


def _weight(mass, weight, g):
    if mass is not None and weight is not None:
        raise ValueError("同一侧只填写一种原始单位，质量 kg 或重量 N")
    return mass * g if mass is not None else weight


def _check_positive(*values):
    if not all(math.isfinite(v) and v > 0 for v in values):
        raise ValueError("反算得到非正或无效的重量、质量或力臂，请核对单位和支撑力")


def expand_balance(scene: PhysicsSceneDSL, data: dict) -> None:
    """Solve Wl*l = Wr*r and optionally Wl+Wr = reaction−beam weight."""
    if scene.category != "lever":
        raise ValueError("lever_balance 仅适用于水平杠杆")
    g = scene.world.gravity
    _check_positive(g)
    b = BalanceData.model_validate(data)
    wl = _weight(b.left_kg, b.left_weight_n, g)
    wr = _weight(b.right_kg, b.right_weight_n, g)
    left, right = b.left_arm_m, b.right_arm_m
    missing = [label for label, value in (
        ("左侧重量", wl), ("右侧重量", wr), ("左力臂", left), ("右力臂", right)
    ) if value is None]
    if b.reaction_n is not None:
        total = b.reaction_n - b.beam_weight_n
        _check_positive(total)
        if wl is None and wr is None and left is not None and right is not None:
            wl, wr = total * right / (left + right), total * left / (left + right)
        elif wl is None and wr is not None:
            wl = total - wr
        elif wr is None and wl is not None:
            wr = total - wl
        elif wl is not None and wr is not None and not math.isclose(wl + wr, total, rel_tol=1e-7):
            raise ValueError("支撑力与两侧重力、板重之和不符")
    if sum(v is None for v in (left, right, wl, wr)) > 1:
        raise ValueError("力矩平衡条件不足，无法唯一确定缺失的负载和力臂")
    # Every remaining denominator is either a validated arm or a solved positive load.
    _check_positive(*(v for v in (wl, wr) if v is not None))
    if wl is None:
        wl = wr * right / left
    elif wr is None:
        wr = wl * left / right
    elif left is None:
        left = wr * right / wl
    elif right is None:
        right = wl * left / wr
    _check_positive(wl / g, wr / g, left, right, wl * left, wr * right)
    if not math.isclose(wl * left, wr * right, rel_tol=1e-7, abs_tol=1e-10):
        raise ValueError("题给左右力矩不等，不能作为已平衡的杠杆反算")
    if b.beam_weight_n:
        _check_positive(b.beam_weight_n / g)

    prior = len(scene.validation_notes)
    expand_lever(scene, [
        {"label": "左侧负载", "mass_kg": wl / g, "arm_m": -left},
        {"label": "右侧负载", "mass_kg": wr / g, "arm_m": right},
    ])
    if b.beam_weight_n:
        beam = next(body for body in scene.bodies if body.id == "beam")
        beam.mass = b.beam_weight_n / g
        beam.label = _WEIGHTED
        # The light-beam placeholder from expand_lever no longer applies.
        scene.validation_notes[prior:] = [n for n in scene.validation_notes[prior:] if "轻杆仿真质量" not in n]
    scene.key_formulas.extend(["W左 × d左 = W右 × d右", "支撑力 = W左 + W右 + 板重"])
    status = "反求" + "、".join(missing) if missing else "给定数据符合平衡条件"
    scene.validation_notes.append(f"{_MARKER}，{status}。正力臂从支点量起，重量按 g = {g:g} m/s² 换算。")


def balance_guidance(scene: PhysicsSceneDSL, theory: dict) -> str:
    """Use current DSL loads. Fall through to the general lever tutor after loss of balance."""
    if (scene.category != "lever" or theory.get("net_torque_nm") != 0
            or not any(n.startswith(_MARKER) for n in scene.validation_notes)):
        return ""
    bodies = {b.id: b for b in scene.bodies}
    if not all(key in bodies for key in ("load_0", "load_1", "beam")):
        return ""
    a, b, beam = (bodies[key] for key in ("load_0", "load_1", "beam"))
    g = scene.world.gravity
    wl, wr = a.mass * g, b.mass * g
    left, right = beam.x - a.x, b.x - beam.x
    if not (left > 0 and right > 0 and math.isclose(wl * left, wr * right, rel_tol=1e-7)):
        return ""
    board = beam.mass * g if beam.label == _WEIGHTED else 0
    return (
        "这是水平静力平衡的求解结果。按题干区分已知量和待求量，不能把反算值当作已知。"
        f"向上支撑力 {wl+wr+board:.7g} N 等于左重 {wl:.7g} N、右重 {wr:.7g} N 与板重 {board:.7g} N 之和。"
        "板重通过支点，力矩为零。若缺重量和距离，先由竖直力平衡求重量，再由力矩平衡求距离。"
        f"左侧 {a.mass:.7g} kg，{wl:.7g} N × {left:.7g} m = {wl*left:.7g} N·m（逆时针）。"
        f"右侧 {b.mass:.7g} kg，{wr:.7g} N × {right:.7g} m = {wr*right:.7g} N·m（顺时针）。"
        "力矩等大反向，合力矩为零。若两者重量不等，较重者离支点更近。"
        "仅回答题目所问，按原题单位作答，逐项覆盖各小问。若有选择题请核对选项。"
    )
