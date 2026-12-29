"""Recover only uniquely determined quantities from explicitly read SI observations."""
from __future__ import annotations

import math
import re
from pydantic import BaseModel, ConfigDict, Field
from typing import Literal

from app.conditions import extract_givens, normalize
from app.schemas import WorldConfig


GUIDE = """
考试图题补充规则（优先）。同一装置的连续小问视为一题，逐项保留所有所求量，不把选择项或问号当已知量。图中数据和文字须互补。
以下反算题只给简短的标准顶层字段及 measurements，不输出 bodies/joints/controls，未知字段省略。用 SI 单位；计算交给程序，严禁估角、代入选项或凭空填写缺少的数值。
平抛：给落地时间时写 flight_time_s，无需填未知高度。打靶时中途经过目标的时间与距离分别写 target_time_s、target_x_m，不得当成落地。保留比较、轨迹和作图问题。
弹簧：若给振动能量，必填 energy_j，不填未知 amplitude_m。若给原长另写 rest_length_m。水平弹簧请看墙在左还是右，写 fixed_end=left/right；向右偏移记 start=positive，右墙压缩是正。竖直向下拉开也为正。
单摆：无初速，偏离竖直线向左为负、向右为正，同时写 side=left/right。已知相对最低点提升高度时给 rise_m，不填估计角度。允许大于15°小于90°。保留受力图、径向、切向各小问。
斜面：若题述匀速下滑，必须写 constant_speed=true，给出 angle_deg 或 friction 之一即可，已知的速率和路程分别写 speed_ms 与 distance_m。区分功和功的大小。
定滑轮 category 必须为 pulley。若未知一侧质量，给出已知侧 left_kg 或 right_kg、下落侧 descending=left/right、fall_time_s、impact_speed_ms，勿将未知量代入。若题给 g，原样保留在摘要与 world.gravity。保留“证明加速度为…”及其分数和单位，不把待证结论当已知条件。
一维碰撞：按图初始左右位置排序，向右为正。left_vx/right_vx 为碰前，left_after/right_after 为已知碰后速度。可用 left_after_j/right_after_j 及 left_after_direction/right_after_direction=left/right 表示碰后动能及方向。给出这些额外条件，留空待求初速度或未知 restitution。不要把末速填成初速。
"""


class Observations(BaseModel):
    model_config = ConfigDict(extra="forbid", allow_inf_nan=False)
    flight_time_s: float | None = Field(default=None, gt=0)
    target_time_s: float | None = Field(default=None, gt=0)
    target_x_m: float | None = Field(default=None, gt=0)
    energy_j: float | None = Field(default=None, gt=0)
    rest_length_m: float | None = Field(default=None, gt=0)
    fixed_end: Literal["left", "right"] | None = None
    rise_m: float | None = Field(default=None, gt=0)
    side: Literal["left", "right"] | None = None
    constant_speed: bool = False
    speed_ms: float | None = Field(default=None, gt=0)
    distance_m: float | None = Field(default=None, gt=0)
    descending: Literal["left", "right"] | None = None
    fall_time_s: float | None = Field(default=None, gt=0)
    impact_speed_ms: float | None = Field(default=None, gt=0)
    left_after: float | None = None
    right_after: float | None = None
    left_after_j: float | None = Field(default=None, ge=0)
    right_after_j: float | None = Field(default=None, ge=0)
    left_after_direction: Literal["left","right"] | None = None
    right_after_direction: Literal["left","right"] | None = None


_FIELDS = {
    "projectile": ("flight_time_s","target_time_s","target_x_m"),
    "spring": ("energy_j","rest_length_m","fixed_end"),
    "inclined_plane": ("constant_speed","speed_ms","distance_m"),
    "pendulum": ("rise_m","side"),
    "pulley": ("fall_time_s","impact_speed_ms","descending"),
    "collision": ("left_after","right_after","left_after_j","right_after_j",
                  "left_after_direction","right_after_direction"),
}


def _number(d, key, positive=False):
    v = d.get(key)
    if type(v) not in (int,float) or not math.isfinite(v) or (positive and v <= 0):
        raise ValueError(f"请核对题设数值 {key}")
    return v


def _collision(d, o):
    m, n = (_number(d, k, True) for k in ('left_kg', 'right_kg'))
    for side, mass in (("left",m),("right",n)):
        key = side+"_after"
        if key+"_j" not in o:
            continue
        energy = o[key+"_j"]
        direction = o.get(key+"_direction")
        if energy and not direction:
            raise ValueError("由末动能求末速，还须给出方向")
        velocity = math.sqrt(2*energy/mass)*(-1 if direction == 'left' else 1)
        if key in o and not math.isclose(o[key],velocity,abs_tol=1e-4):
            raise ValueError("末速与末动能冲突")
        o[key] = velocity
    if "left_after" not in o and "right_after" not in o:
        return
    # Momenta on the two sides of the collision must be identical.
    left, right = o.get('left_after'), o.get('right_after')
    if 'left_vx' not in d or 'right_vx' not in d:
        if left is None or right is None:
            raise ValueError("需要两个末速度才能由动量反求一个初速度")
        p = m*left+n*right
        if 'left_vx' not in d:
            d['left_vx']=(p-n*_number(d,'right_vx'))/m
        else:
            d['right_vx']=(p-m*_number(d,'left_vx'))/n
    u, v = _number(d,"left_vx"),_number(d,"right_vx")
    if u<=v:
        raise ValueError("碰前相对速度应使两物体靠近")
    p = m*u+n*v
    if left is None:
        left=(p-n*right)/m
    if right is None:
        right=(p-m*left)/n
    if not math.isclose(p,m*left+n*right,rel_tol=1e-5,abs_tol=1e-6):
        raise ValueError("碰前、碰后动量不守恒，核对方向")
    e=(right-left)/(u-v)
    if 'restitution' in d and not math.isclose(_number(d,'restitution'),e,abs_tol=1e-5):
        raise ValueError("题给恢复系数和碰后状态冲突")
    if not -1e-8<=e<=1+1e-8:
        raise ValueError("该碰撞不满足被动碰撞模型")
    d['restitution']=min(1,max(0,e))


def _pulley_gravity(scene, d, observed):
    """Check a requested proof against independent Atwood predictions, never solve g from a."""
    summary = scene.problem_summary
    # Separate 'take g=…' from its preceding word before the generic parser strips spaces.
    observed = re.sub(r"(?i)(?<![a-z0-9])g\s*(?:=|:|取|为|is\s+)", "重力加速度=", observed)
    given = extract_givens(observed, "pulley").get("gravity")
    if given is None:
        given = extract_givens(summary, "pulley").get("gravity")
    if given is not None:
        if not 0 < given <= 30:
            raise ValueError("请核对定滑轮题中明确给出的重力加速度和单位")
        scene.world.gravity = given
        scene.exam["gravity_stated"] = True
    g = scene.world.gravity
    if not all(k in d for k in ("left_kg", "right_kg")):
        return g

    # A target is a check, not a measurement. Ignore ordinary requests "find a".
    for text in (observed, summary):
        if not re.search(r"证明|证得|求证|验证|\b(?:show|prove|verify)\b", text, re.I):
            continue
        text = normalize(text).replace("−", "-").replace("⁄", "/")
        match = re.search(
            r"(?:加速度|acceleration|(?<![a-z])a=)[^。;!?]{0,64}?"
            r"(?<![\d./])(\d+(?:\.\d+)?)(?:/(\d+))?\)?m(?:/s\^?2|[·⋅]?s\^?-2)", text)
        if not match:
            continue
        denom = float(match[2] or 1)
        if not denom:
            raise ValueError("待证加速度分母不能为零")
        target = float(match[1]) / denom
        if not math.isfinite(target):
            raise ValueError("待证加速度无效")
        left, right = (_number(d, k, True) for k in ("left_kg", "right_kg"))
        ratio = abs(left - right) / (left + right)
        # Only compare the normal terrestrial setting and its common rounded approximation.
        # Preserve explicit gravity and do not fit arbitrary constants to the desired answer.
        tol = 1e-8 if match[2] else 0.5 * 10 ** -len(match[1].partition(".")[2])
        matches = math.isclose(ratio*g, target, abs_tol=tol)
        if (not matches and given is None and math.isclose(g, WorldConfig().gravity, abs_tol=.02)
                and math.isclose(ratio*round(g), target, abs_tol=tol)):
            g = scene.world.gravity = float(round(g))
            matches = True
            scene.validation_notes.append(f"题面未注明 g，按常用取整近似 g={g:g} m/s² 验证题给结论")
        scene.exam["pulley_proof_matches"] = matches
        if not matches:
            scene.validation_notes.append(f"按 g={g:g} m/s² 独立计算的加速度与待证值不符，请核对题设")
        break
    return g


def resolve(scene, values, *, transcript=""):
    if not isinstance(values,dict):
        raise ValueError("需提供结构化的 measurements")
    cat, g = scene.category, scene.world.gravity
    d={k:v for k,v in values.items() if v is not None}
    if cat=="projectile" and "time_s" in d and "flight_time_s" not in d and "height_m" not in d:
        d["flight_time_s"]=d.pop("time_s")
    o=Observations.model_validate({k:d.pop(k) for k in _FIELDS.get(cat,()) if k in d}).model_dump(
        exclude_none=True,exclude_defaults=True)
    scene.exam.update(o)
    if cat == "pulley":
        g = _pulley_gravity(scene, d, transcript)
    if not o:
        return d
    if cat == "projectile":
        if "flight_time_s" in o:
            h=g*o["flight_time_s"]**2/2
            if "height_m" in d and not math.isclose(h,_number(d,"height_m"),rel_tol=.01):
                raise ValueError("落地时间与高度不符，区分到达目标和落地")
            d.setdefault("height_m",h)
        if "target_x_m" in o and "target_time_s" in o:
            v=o["target_x_m"]/o["target_time_s"]
            if "speed_ms" in d and not math.isclose(v,_number(d,"speed_ms"),rel_tol=.005):
                raise ValueError("水平位移与初速时间不符")
            d["speed_ms"]=v
            if g*o["target_time_s"]**2/2>_number(d,"height_m",True)+1e-5:
                raise ValueError("目标点位于地面下")
    elif cat=="spring":
        if "energy_j" in o:
            d["amplitude_m"]=math.sqrt(2*o["energy_j"]/_number(d,"stiffness_n_m",True))
        if o.get("fixed_end") and d.get("axis","horizontal")!="horizontal":
            raise ValueError("竖直弹簧不设左右固定端")
    elif cat=="pendulum":
        side=o.get("side")
        if "rise_m" in o:
            ratio=o["rise_m"]/_number(d,"length_m",True)
            if ratio>=1:
                raise ValueError("当前单摆支持端点静止释放且偏角小于90°")
            if not side and "angle_deg" not in d:
                raise ValueError("按图补充初始偏向 side")
            angle=math.degrees(2*math.asin(math.sqrt(ratio/2)))
            d["angle_deg"]=math.copysign(angle,_number(d,'angle_deg') if 'angle_deg' in d else 1)
        if side:
            d["angle_deg"]=abs(_number(d,"angle_deg"))*(-1 if side=='left' else 1)
    elif cat=="inclined_plane" and o.get("constant_speed"):
        if "angle_deg" in d:
            mu=math.tan(math.radians(_number(d,"angle_deg",True)))
            if 'friction' in d and not math.isclose(mu,_number(d,"friction"),abs_tol=.001):
                raise ValueError("匀速下滑要求 μ=tanθ，请只提供题图明确给出的量")
            d["friction"]=mu
        else:
            d["angle_deg"]=math.degrees(math.atan(_number(d,"friction",True)))
    elif cat=="pulley" and ("impact_speed_ms" in o or "fall_time_s" in o):
        if not all(k in o for k in ("impact_speed_ms","fall_time_s","descending")):
            raise ValueError("请给定静止下落侧、末速和经历时间")
        a=o["impact_speed_ms"]/o["fall_time_s"]
        if a>=g:
            raise ValueError("定滑轮加速度必须小于重力加速度")
        down,up=("left_kg","right_kg") if o["descending"]=="left" else ("right_kg","left_kg")
        if down not in d:
            d[down]=_number(d,up,True)*(g+a)/(g-a)
        expected=_number(d,down,True)*(g-a)/(g+a)
        if up in d and not math.isclose(expected,_number(d,up),rel_tol=.005):
            raise ValueError("两端质量与给定加速度不一致，请勿把猜测值作为已知质量")
        d[up]=expected
    elif cat=="collision":
        _collision(d,o)
    scene.validation_notes.append("按题给观测量与物理约束确定仿真初始条件")
    return d


def guidance(scene, metrics):
    o=scene.exam
    cat=scene.category
    if "unavailable" in metrics:
        return ""
    if cat == "spring" and scene.motion:
        m=scene.motion
        steps = (f"平衡处静伸长为 mg/k，弹簧原长加静伸长才是平衡长度。"
                 f"平衡长度={o['rest_length_m']+metrics['equilibrium_extension_m']:.6g} m。"
                 if "rest_length_m" in o and "equilibrium_extension_m" in metrics else "")
        if "energy_j" in o:
            steps+=f"由 E=kA²/2 反求 A=√(2E/k)={m.amplitude_m:.6g} m。"
        if m.axis=="horizontal":
            toward="右" if m.start=="positive" else "左"
            steps+=f"外力保持位移时向{toward}，大小 kA={metrics['max_restoring_force_n']:.6g} N。回复力与外力反向，外力与位移同向。"
        return steps+f"周期 T=2π√(m/k)={metrics['period_s']:.6g} s，题目有几个小问就逐一作答。"
    if cat=="projectile":
        if "target_x_m" in o and "target_time_s" in o:
            return (f"中途目标的水平距离为 {o['target_x_m']:g} m，命中时间 {o['target_time_s']:g} s，"
                    "用水平位移除以命中时间求初速度。后续轨迹只作延长参考。")
        if 'flight_time_s' in o:
            return (f"已知落地时间 {o['flight_time_s']:g} s。轨迹是从水平切线起向下弯曲的抛物线，"
                    f"水平距离={metrics['range_m']:.6g} m，如题目要求请描述画法。")
    if cat=='inclined_plane' and o.get("constant_speed"):
        s="匀速下滑时合力为零，a=0，μ=tanθ。按题设反求未知量，若求角度请用 arctan μ 给出角度数值。"
        if 'distance_m' in o:
            s+=f"摩擦力的功为 {-metrics['weight_n']*math.sin(math.radians(metrics['angle_deg']))*o['distance_m']:.6g} J，功的大小取绝对值。"
        return s
    if cat == "pulley":
        intro = ("题面明确给出" if o.get("gravity_stated") else "明确说明本次计算假设")
        intro += f" g={scene.world.gravity:g} m/s²。"
        equations = "下落侧质量 M、上升侧质量 m，分别列 Mg−T=Ma、T−mg=ma。"
        if "fall_time_s" in o:
            return (intro + "先从静止用 a=v/t 求加速度。" + equations
                    + "未知质量是反算结果，不得当作已知。先给出含 g 的符号解 T=M(g−a)=m(g+a)，"
                    "再按所取 g 报告两侧方向、加速度、张力和未知质量及单位。")
        if "pulley_proof_matches" in o:
            check = ("给出待证分数的化简过程，结尾核对待证值。" if o["pulley_proof_matches"]
                     else "计算值与待证值不一致，明确指出矛盾，不要更改题给 g。")
            return (intro + equations + "消去张力独立推导 a=(M−m)g/(M+m)，再求 T。"
                    "不能将待证值代为已知条件。" + check)
    if cat=='collision':
        if "left_after_j" in o or "right_after_j" in o:
            elastic = [b for b in scene.bodies if b.body_type == "dynamic"]
            rule = ("弹性碰撞系统总动能守恒。" if elastic and math.isclose(elastic[0].restitution, 1)
                    else "不要假定碰撞前后总动能相等。")
            return rule + "由末动能求有方向的末速度，再用动量守恒反推初速度，需给出方向和数值。"
        if "left_after" in o or "right_after" in o:
            return "题给末速度与初速度需严格区分。按实际质量逐项回答所问车的初动量大小、方向和末速度方向及数值。"
    if cat=='pendulum' and "nonlinear_period_s" in metrics:
        angle=abs(metrics["initial_angle_deg"])
        if angle>15:
            return ("大摆角只按机械能与牛顿第二定律计算，不得把小角近似当成真实周期。"
                    "重力竖直向下、绳张力指向悬点；释放时径向加速度为零，切向大小 g|sinθ|。"
                    "最低点切向加速度为零，径向加速度 v²/L，角速度大小 v/L，张力 mg+mv²/L。"
                    "逐项报告所问数值和单位，不要遗漏受力图的文字说明。")
    return ""
