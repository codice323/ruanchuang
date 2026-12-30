"""Recover an experimental pendulum from raw micrometer and timing observations."""
from __future__ import annotations

import math
import re
import json

from pydantic import BaseModel, Field

GUIDE = """
单摆测 g 实验（螺旋测微器和多次过最低点计时）用 measurements：
string_m 摆线长，zero_mm 空载读数、clamped_mm 夹球读数（均为毫米，保留到0.001；记得看半毫米），
first_pass、last_pass 最低点计数，elapsed_s 间隔，pi_squared 若指定，dial_shift 为 up 或 down（角度盘相对正确位置的移动），dial_deg 表盘示数。
螺旋测微器水平基准线与活动刻度每差一小格为0.010 mm。先看主尺再加活动尺。视觉给的长线偏移为基准线到长线的距离，向下为正，小格为单位。
若提供“测微器刻线”，不要猜 zero_mm、clamped_mm。改为在 measurements 中填 empty_labels、loaded_labels 两个数字数组（图a和图b每组从上到下的长刻线旁印的数字），main_mm 为图b主尺已露出的最后一条整毫米或半毫米刻度值。程序据实测线距作插值，勿自行估读小数。
初始角可用演示值，不把角度盘读数当实际释放角。不要输出预估的摆长、g 或自编质量，不要漏读图中两组示数。
"""

class Timing(BaseModel, extra="forbid", allow_inf_nan=False):
    string_m: float = Field(gt=0, le=100)
    zero_mm: float = Field(gt=-.5, lt=.5)
    clamped_mm: float = Field(gt=0,le=500)
    first_pass: int = Field(ge=0)
    last_pass: int = Field(gt=0)
    elapsed_s: float = Field(gt=0)
    pi_squared: float = Field(default=math.pi**2,gt=9,lt=10)
    dial_shift: str = Field(pattern="^(up|down)$")
    dial_deg: float = Field(gt=0,lt=90)


def _interpolate(labels, offsets, *, zero):
    """Infer the sleeve datum reading for a 50-division, 0.5 mm thimble."""
    if not isinstance(labels,list) or len(labels)!=len(offsets) or len(labels)<2:
        raise ValueError("请按图中长刻线自上而下逐一抄录对应数字")
    if any(type(x) not in (int,float) or x%5 or not 0<=x<50 for x in labels):
        raise ValueError("请核对测微器长刻线上的数字")
    delta=(labels[0]-labels[1])%50
    if delta not in (5,45) or any((a-b)%50!=delta for a,b in zip(labels,labels[1:])):
        raise ValueError("长刻线标注与等分刻度不一致")
    direction=1 if delta==5 else -1
    estimates=[n+direction*d for n,d in zip(labels,offsets)]
    ref=estimates[0]
    delta=[(x-ref+25)%50-25 for x in estimates]
    if max(delta)-min(delta)>.45:
        raise ValueError("未能从图上可靠定位零线，请重新核对刻度")
    reading=(ref+sum(delta)/len(delta))%50
    if zero and reading>25:
        reading-=50
    return round(reading/100,3)


def _ordered_labels(labels, spans):
    """Reorder only when separate optical evidence unambiguously supports it."""
    if not isinstance(labels,list) or not isinstance(spans,list) or len(labels)!=len(spans):
        return labels
    if not spans or not all(type(w) is int and 0<w<1024 for w in spans):
        return labels
    if not all(type(v) is int for v in labels) or max(spans)<1.55*min(spans):
        return labels
    cut=(max(spans)+min(spans))/2
    expected=[w>=cut for w in spans]
    actual=[v>=10 for v in labels]
    if expected!=actual and actual[::-1]==expected:
        return labels[::-1]
    return labels


def resolve_scale(scene, data, hint):
    raw=hint.partition("测微器刻线=")[2].splitlines()
    if not raw or scene.category!="pendulum":
        return
    d=data.get("measurements")
    if not isinstance(d,dict) or not ({"first_pass","last_pass","empty_labels","string_m"} & d.keys()):
        return
    try:
        marks=json.loads(raw[0])
    except ValueError:
        return
    if not isinstance(marks,list) or len(marks)!=2 or not all(
        isinstance(row,list) and 3<=len(row)<=10 and
        all(type(v) in (int,float) and -100<=v<=100 for v in row) for row in marks):
        return
    main=d.pop("main_mm",None)
    if type(main) not in (int,float) or not 0<=main<=500 or main%.5:
        raise ValueError("填 main_mm 为夹球时主尺露出的最后整毫米或半毫米，另给 empty_labels 和 loaded_labels")
    lines=hint.partition("标注宽度=")[2].splitlines()
    try:
        widths=json.loads(lines[0]) if lines else None
    except ValueError:
        widths=None
    if not isinstance(widths,list) or len(widths)!=2:
        widths=[None,None]
    for i,key in enumerate(("empty_labels","loaded_labels")):
        labels=d.pop(key,None)
        checked=_ordered_labels(labels,widths[i])
        if checked!=labels:
            scene.validation_notes.append("长刻线读序与标注字宽相反，已按图中上下位置校正。")
        d["zero_mm" if i==0 else "clamped_mm"]=(0 if i==0 else main)+_interpolate(
            checked,marks[i][1:],zero=i==0)
    scene.validation_notes.append("用活动尺长刻线标注和水平基准线的像素间距估读，按 0.01 mm/格换算。")


def prepare(scene,data):
    values=data.get("measurements")
    if not isinstance(values,dict) or not ({"clamped_mm","string_m","first_pass","last_pass"} & values.keys()):
        if "螺旋测微器" in scene.problem_summary and "最低点" in scene.problem_summary:
            raise ValueError("请读取两幅测微器和计时数据，使用单摆测 g 实验 measurements，不按普通单摆建模。")
        return
    p=Timing.model_validate(values)
    diameter=p.clamped_mm-p.zero_mm
    count=p.last_pass-p.first_pass
    if diameter<=0 or count<=0:
        raise ValueError("摆球直径与计数之差必须大于零")
    length=p.string_m+diameter/2000
    period=2*p.elapsed_s/count
    g=4*p.pi_squared*length/period**2
    if not 0<g<=30:
        raise ValueError("由计时、计数和长度得到的重力加速度超出当前仿真范围，请核对单位")
    scene.world.gravity=g
    scene.exam.update(p.model_dump(), kind="pendulum_timing",diameter_mm=diameter,
                      measured_length_m=length,measured_period_s=period,measured_g=g)
    data["measurements"]=dict(length_m=length,angle_deg=-3)
    scene.validation_notes.append("摆线长度加半径为有效摆长。相邻两次经过最低点相差半个周期。未给实际释放角，动画以向左 3° 演示。")
    if "无法建模" in scene.problem_summary:
        raise ValueError("数据足以反算摆长和重力，保留原题设问并去除无法建模标记")


def is_special(scene):
    return scene.category=="pendulum" and scene.exam.get("kind")=="pendulum_timing"


def guidance(scene,theory):
    if not is_special(scene):return ""
    e=scene.exam
    compare="大于" if e["dial_shift"]=="up" else "小于"
    reason=("角度盘上移靠近悬点，同一实际摆角下摆线与刻度盘的交点更靠近零刻线，读数偏小"
            if e["dial_shift"]=="up" else
            "角度盘下移远离悬点，同一实际摆角下摆线与刻度盘的交点更远离零刻线，读数偏大")
    return (f"本题为实验测量，按以下核对过的数据逐空讲解。空载 {e['zero_mm']:.3f} mm，"
            f"夹球 {e['clamped_mm']:.3f} mm，作差求直径 {e['diameter_mm']:.3f} mm。"
            f"{reason}，故实际摆角{compare}示数。按上述几何理由简述。"
            f"线长加半个直径得摆长 {100*e['measured_length_m']:.3g} cm。"
            f"相邻过最低点间隔为半周期，{e['last_pass']-e['first_pass']} 次间隔，"
            f"测量周期 {e['measured_period_s']:.3g} s。用小角度公式与指定 π²={e['pi_squared']:g} "
            f"计算 g={e['measured_g']:.3g} m/s²。动画释放角仅为示意，切勿代入实验。")


def issue(scene,text,theory):
    if not is_special(scene):return ""
    e=scene.exam
    digits=[float(n) for n in re.findall(r"(?<![\d.])-?\d+(?:\.\d+)?",text.replace("−","-"))]
    for key in ("zero_mm","clamped_mm","diameter_mm","measured_period_s","measured_g"):
        if not any(abs(v-e[key])<=.00051 if key.endswith("mm") else math.isclose(v,e[key],rel_tol=.004)
                   for v in digits):
            return guidance(scene,theory)
    if not any(math.isclose(v,e["measured_length_m"]*scale,rel_tol=.002) for v in digits for scale in (100,1)):
        return guidance(scene,theory)
    up=e["dial_shift"]=="up"
    if not re.search("大于|>|＞" if up else "小于|<|＜",text):
        return guidance(scene,theory)
    if re.search(r"(?:弧长|偏移量|水平距离|读数|示数)(?:会|将|变得|反而)?(?:变大|增大|偏大|变长|增多)"
                 if up else r"(?:弧长|偏移量|水平距离|读数|示数)(?:会|将|变得|反而)?(?:变小|减小|偏小|变短|减少)",text):
        return guidance(scene,theory)
    return ""
