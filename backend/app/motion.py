"""Analytic 2-D launch and ideal one-dimensional SHM. SI units throughout."""
import math
from app.motion_exam import graph_state

from app.schemas import ParameterControl, PhysicsBody, PhysicsSceneDSL, Projectile, Spring

MODELS = {"projectile": Projectile, "spring": Spring}


def prepare_motion(scene):
    p = scene.motion
    if not isinstance(p, MODELS[scene.category]):
        raise ValueError("请保留原场景中的 motion 字段，回传与题型匹配的运动参数")
    # Recheck bounds after a text correction or an interactive edit.
    type(p).model_validate(p.model_dump())
    scene.engine, scene.circuit_netlist = "mechanics_2d", None
    scene.controls, scene.joints = [], []

    def control(name, label, unit, low, high, step):
        gravity = name == "gravity"
        value = getattr(scene.world if gravity else p, name)
        scene.controls.append(ParameterControl(
            id="ctrl_" + name, target_id="world" if gravity else "motion",
            property=name, label=label, current_value=value, unit=unit,
            min_value=min(low, value), max_value=max(high, value), step=step))

    if isinstance(p, Projectile):
        if scene.world.gravity < 1e-6:
            raise ValueError("平抛落地需要正的重力加速度")
        control("height_m", "下孔到杯口落差" if "cup_x_m" in scene.exam else "离地高度", "m", .1, 100, .1)
        control("speed_ms", "水平初速大小", "m/s", .1, 50, .1)
        control("gravity", "重力加速度", "m/s²", .1, 30, .1)
        vx = p.speed_ms if p.direction == "right" else -p.speed_ms
        scene.bodies = [PhysicsBody(id="ball", label="质点", shape="circle",
                                    y=p.height_m, vx=vx, friction=0, restitution=0)]
        scene.key_formulas = ["x = v₀ₓ t", "y = h − gt²/2", "t落 = √(2h/g)", "v落² = v₀² + 2gh"]
    else:
        control("mass_kg", "振子质量", "kg", .01, 5, .01)
        control("stiffness_n_m", "劲度系数", "N/m", 1, 500, 1)
        control("amplitude_m", "振幅", "m", .001, 1, .001)
        x, velocity = graph_state(p, scene.exam, 0)
        horizontal = p.axis == "horizontal"
        sign = -1 if scene.exam.get("positive_axis") in ("left", "up") else 1
        scene.bodies = [PhysicsBody(id="block", label="振子", x=sign*x if horizontal else 0,
                                    y=0 if horizontal else -sign*x, mass=p.mass_kg, friction=0,
                                    vx=sign*velocity if horizontal else 0,
                                    vy=0 if horizontal else -sign*velocity)]
        scene.key_formulas = ["F回 = −kx", "ω = √(k/m)", "T = 2π/ω", "x = x₀ cos(ωt)", "E振 = kA²/2"]
        if str(scene.exam.get("graph_start", "")).startswith("cross_"):
            scene.key_formulas[3] = "x = v₀ sin(ωt)/ω"
    return scene


def metrics(scene):
    p, g = scene.motion, scene.world.gravity
    if isinstance(p, Projectile):
        t = math.sqrt(2*p.height_m/g)
        return {**p.model_dump(), "gravity_ms2": g, "flight_time_s": t,
                "vx_ms": p.speed_ms if p.direction == "right" else -p.speed_ms,
                "range_m": p.speed_ms*t, "impact_vy_ms": -g*t,
                "impact_speed_ms": math.hypot(p.speed_ms, g*t),
                "impact_angle_deg": math.degrees(math.atan2(g*t, p.speed_ms))}
    w = math.sqrt(p.stiffness_n_m / p.mass_kg)
    result = {**p.model_dump(), "omega_rad_s": w, "period_s": math.tau/w, "frequency_hz": w/math.tau,
              "max_speed_ms": w*p.amplitude_m, "max_accel_ms2": w*w*p.amplitude_m,
              "max_restoring_force_n": p.stiffness_n_m*p.amplitude_m,
              "energy_j": p.stiffness_n_m*p.amplitude_m**2/2}
    if p.axis == "vertical":
        result["equilibrium_extension_m"] = p.mass_kg*g/p.stiffness_n_m
    return result


def trajectory(scene, samples):
    p, g = scene.motion, scene.world.gravity
    m = metrics(scene)
    points = []
    if isinstance(p, Projectile):
        duration = m["flight_time_s"]
        vx = scene.bodies[0].vx
        for i in range(samples):
            t = duration * (i/(samples-1))
            y = 0 if i == samples-1 else p.height_m-g*t*t/2
            points.append(dict(t_s=t, x_m=vx*t, y_m=y, vx_ms=vx, vy_ms=-g*t, ay_ms2=-g))
        axes = ("原点在下孔正下方杯口高度，右、上为正" if "cup_x_m" in scene.exam else
                "原点在抛出点正下方地面，右、上为正")
    else:
        duration = m["period_s"]
        for i in range(samples):
            t = duration * (i/(samples-1))
            x, v = graph_state(p, scene.exam, t)
            force = -p.stiffness_n_m*x
            points.append(dict(t_s=t, displacement_m=x, velocity_ms=v, accel_ms2=force/p.mass_kg,
                               restoring_force_n=force, kinetic_j=p.mass_kg*v*v/2,
                               potential_j=p.stiffness_n_m*x*x/2))
        direction = scene.exam.get("positive_axis", "right" if p.axis == "horizontal" else "down")
        axes = "位移从平衡位置起算，向" + {"right":"右","left":"左","up":"上","down":"下"}[direction] + "为正"
    return dict(axes=axes, duration_s=duration, points=points)


def motion_presets():
    return {kind: prepare_motion(PhysicsSceneDSL(scene_id="demo_"+kind, title=title, category=kind,
            problem_summary=summary, motion=p)) for kind, title, summary, p in (
        ("projectile", "平抛运动", "忽略阻力，质点水平抛出", Projectile(height_m=5, speed_ms=6)),
        ("spring", "弹簧振子", "光滑水平面，从振幅处静止释放", Spring(mass_kg=1, stiffness_n_m=40, amplitude_m=.1)),
    )}
