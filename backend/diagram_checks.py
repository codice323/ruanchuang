"""Independent reference conditions. No fixture data is passed to the vision model."""
import math
import re

from app.circuit import circuit_metrics
from app.schemas import PhysicsSceneDSL


def require(condition, message):
    if not condition:
        raise ValueError(message)


def verify(case, data):
    scene = data["analyze"]
    for endpoint in ("analyze", "explain"):
        sources = {"online", "repaired"}
        if case == "pulley" and endpoint == "explain":
            sources.add("hybrid")
        require(data["sources"].get(endpoint) in sources, endpoint + " 未通过在线校验")
    require(data["case"] == scene["category"] == case, "题型错误")
    metrics = data["theory"]
    answer = data["explain"]
    text = answer["explanation"].replace("−", "-").replace("－", "-")
    require(answer["next_suggestion"].strip() and not re.search(r"[$\\]", text + answer["next_suggestion"]),
            "建议为空或包含未渲染的数学标记")
    moving = sorted((b for b in scene["bodies"] if b["body_type"] == "dynamic" and b["id"] != "beam"),
                    key=lambda b: b["x"])

    def result(key, value, unit):
        require(math.isclose(metrics[key], value, abs_tol=.00051), f"{key} 理论值错误")
        readings = re.findall(r"(?<![\d.])([+-]?\s*\d+(?:\.\d+)?)\s*(?:" + unit + r")", text)
        require(any(math.isclose(float(x.replace(" ", "")), value, abs_tol=.0051) for x in readings),
                f"导师答案缺少正确的 {key} 数值或单位")

    if case in ("inclined_plane", "pulley", "lever"):
        require(scene["world"]["gravity"] == 9.8, "重力参数错误")
    accel_unit = r"m/s[²2]|m/s\^2|米每二次方秒"
    if case == "inclined_plane":
        require(len(moving) == 1 and moving[0]["mass"] == 5 and moving[0]["friction"] == .2,
                "识别的质量或摩擦因数不符")
        require(metrics["angle_deg"] == 30, "倾角错误")
        result("theoretical_accel_ms2", 9.8 * (.5 - .2 * math.sqrt(3)/2), accel_unit)
    elif case == "pulley":
        require("向上" in text and "向下" in text and "向右" not in text, "定滑轮两侧合力方向错误")
        require(not re.search(r"受力平衡|合力为零|平衡了.{0,6}净力", text), "正在加速的物块被误称为平衡")
        require([b["mass"] for b in moving] == [3, 5], "两端质量或方向错误")
        result("theoretical_accel_ms2", 2.45, accel_unit)
        result("theoretical_tension_n", 36.75, r"N(?![a-zA-Z])|牛顿")
    elif case == "lever":
        pivot = next(j for j in scene["joints"] if j["type"] == "revolute")
        x = next(b["x"] for b in scene["bodies"] if b["id"] == pivot["body_a"]) + pivot["anchor_a"][0]
        require([(b["mass"], round(b["x"]-x, 6)) for b in moving] == [(3, -1), (2, 2)],
                "砝码质量或力臂错误")
        result("net_torque_nm", -9.8, r"N\s*[·⋅×*]?\s*m|牛[·顿]*米")
        require(metrics["counterclockwise_nm"] == 29.4 and metrics["clockwise_nm"] == 39.2,
                "力矩分量错误")
        require("右" in text and "右" in metrics["tilt_direction"], "杠杆方向错误")
    elif case == "collision":
        # The diagram sets no value for g. On a frictionless table only horizontal motion matters.
        require(all(b["vy"] == 0 and b["friction"] == 0 for b in moving), "未满足光滑水平碰撞条件")
        require([(b["mass"], b["vx"], b["restitution"]) for b in moving] == [(3, 4, 1), (1, 0, 1)],
                "初速度、恢复系数或质量错误")
        require("右" in text and not re.search("反向弹|向左运动|发生反弹", text), "碰后速度方向缺失或矛盾")
        # Momentum and kinetic energy conservation give v_A=2 and v_B=6.
        for ball, v in zip(moving, [2, 6]):
            idx = [b["id"] for b in scene["bodies"] if b["body_type"] == "dynamic"].index(ball["id"])
            result(f"theoretical_v{idx+1}_after_ms", v, r"m/s(?![²2])|米每秒")
    elif case == "circuit":
        parts = [s.split() for s in scene["circuit_netlist"].splitlines() if s.strip()]
        require([float(p[8]) for p in parts if p[0] == "v"] == [24] and
                sorted(float(p[6]) for p in parts if p[0] == "r") == [4, 6] and
                [p[6] for p in parts if p[0] == "s"] == ["0"], "电源、电阻或开关不符")
        result("equivalent_resistance_ohm", 10, r"Ω|欧姆")
        result("total_current_a", 2.4, r"A(?![a-zA-Z])|安培")
        opened = circuit_metrics(PhysicsSceneDSL.model_validate(scene), {"switch_closed": False})
        require(opened["total_current_a"] == 0, "断开开关后仍有电流，检查旁路连线")
    tree = data["knowledge-tree"]
    acts = data["walkthrough"]["acts"]
    require(tree["nodes"] and tree["edges"] and tree["metrics"] == metrics, "知识树异常")
    require([a["phase"] for a in acts] == ["predict", "test", "explain"] and
            acts[0]["metrics"] == metrics and acts[1]["metrics"] != metrics and
            acts[1]["metrics"] == acts[2]["metrics"] and acts[1]["scene"] != scene,
            "三幕对照实验未产生有效变化")
