"""Run offline regression tests and one genuine image smoke test. Cloud calls require --online."""
import argparse
import math
import os
from pathlib import Path
import re
import subprocess
import sys


ROOT = Path(__file__).resolve().parent
IMAGE = ROOT / "tests" / "fixtures" / "pendulum.png"


def require(condition, message):
    if not condition:
        raise SystemExit("检查失败：" + message)


def check_pendulum_answer(answer, expected):
    text = answer["explanation"]
    for field in (text, answer["next_suggestion"]):
        require(not re.search(r"[$\\]", field), "讲解或建议中出现未渲染的公式标记")
    seconds = re.findall(r"(?<![\d./-])(\d+(?:\.\d+)?)\s*(?:秒|s(?![a-zA-Z/²]))", text, re.I)
    require(any(abs(float(value) - expected) <= .0005 for value in seconds),
            "讲解未包含正确的单摆周期（单位 s，保留三位小数）")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--online", action="store_true", help="将样本图片和讲解请求交给已配置的模型，可能计费")
    args = parser.parse_args()
    env = dict(os.environ, VLM_API_KEY="", PYTHONDONTWRITEBYTECODE="1")
    subprocess.run([sys.executable, "-B", "-X", "utf8", "-m", "pytest", "tests", "-q",
                    "-p", "no:cacheprovider"], cwd=ROOT, env=env, check=True)
    if not args.online:
        os.environ["VLM_API_KEY"] = ""
        os.environ["PHYSSNAP_WINDOWS_OCR"] = "1"
        require(sys.platform == "win32", "离线识图需要 Windows 中文 OCR，其他系统可单独运行 pytest。")
    from fastapi.testclient import TestClient
    from app.main import app
    from app.conditions import extract_givens

    with TestClient(app) as client:
        mode = client.get("/health").json()["mode"]
        require(mode == ("online" if args.online else "mock"), "检查 backend/.env 的 VLM_API_KEY")
        print("测试图片", IMAGE)
        def post(endpoint, **kwargs):
            response = client.post("/api/v1/" + endpoint, **kwargs)
            response.raise_for_status()
            source = response.headers.get("X-PhysSnap-Source", "local")
            print(f"{endpoint}  {source}  {response.elapsed.total_seconds()*1000:.1f} ms")
            if not args.online and endpoint == "analyze":
                require(source == "local-ocr", "Windows OCR 不可用，请检查简体中文 OCR 语言包及文件权限。")
            if args.online and endpoint in ("analyze", "explain"):
                if endpoint == "analyze" and source == "fallback":
                    print(response.json()["validation_notes"])
                require(source in ("online", "repaired"), "云端已降级，不计为在线通过")
            return response.json()

        # Supply pixels only, without question text, category or values.
        scene = post("analyze", files={"image": ("problem.png", IMAGE.read_bytes(), "image/png")})
        if args.online:
            print("题目摘要", scene["problem_summary"])
            print("校验记录", scene["validation_notes"])
        if not args.online:
            print("OCR", scene["problem_summary"])
            givens = extract_givens(scene["problem_summary"], "pendulum")
            require(givens.get("length") == .2 and givens.get("gravity") == 9.8 and givens.get("angle") == 5,
                    f"未能从题图提取全部已知量，识别结果为 {givens}")
        require(scene["category"] == "pendulum", f"题型错误 {scene['category']}")
        rope = next(j for j in scene["joints"] if j["type"] == "distance")
        slider = next(c for c in scene["controls"] if c["property"] == "length")
        bodies = {b["id"]: b for b in scene["bodies"]}
        pivot, bob = bodies[rope["body_a"]], bodies[rope["body_b"]]
        dx = bob["x"] - pivot["x"] - rope["anchor_a"][0]
        dy = bob["y"] - pivot["y"] - rope["anchor_a"][1]
        require(math.isclose(math.hypot(dx, dy), .2, abs_tol=1e-6), "几何摆长错误")
        require(abs(math.degrees(math.atan2(abs(dx), -dy)) - 5) < .2, "初始偏角错误")
        require(rope["length"] == slider["current_value"] == .2 and slider["unit"] == "m", "摆长与滑块不一致")
        theory = post("theory", json=scene)
        expected = 2 * math.pi * math.sqrt(.2 / 9.8)
        require(theory["gravity_ms2"] == 9.8 and abs(theory["small_angle_period_s"] - expected) <= .0005,
                f"理论值错误 {theory}")
        print("摆长 0.20 m，滑块 0.20 m，偏角 5°，周期", theory["small_angle_period_s"], "s")
        answer = post("explain", json={"scene": scene, "changed_param": "按题目设置摆长，求小角度周期，单位秒，保留三位小数"})
        print(answer["explanation"], answer["next_suggestion"])
        check_pendulum_answer(answer, expected)
        tree = post("knowledge-tree", json=scene)
        acts = post("walkthrough", json=scene)["acts"]
        require(tree["nodes"] and tree["edges"] and len(acts) == 3, "导学内容缺失")
        require(acts[1]["metrics"]["small_angle_period_s"] == round(expected * math.sqrt(2), 3),
                "对照实验的周期错误")
        print(acts[2]["text"])
        print("PASS", "在线模型" if args.online else "Windows 本地 OCR + 离线后端，未调用云端")


if __name__ == "__main__":
    main()
