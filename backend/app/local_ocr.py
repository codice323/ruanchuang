"""Optional Windows OCR for local demos. Disabled by default. No network calls."""
import asyncio
import logging
import os
from pathlib import Path
import subprocess
from tempfile import TemporaryDirectory
import threading


_slots = threading.BoundedSemaphore(2)


def _recognize(image: bytes) -> str:
    if not _slots.acquire(blocking=False):
        return ""
    try:
        # Never pass the uploaded filename or form fields to a shell.
        executable = Path(os.environ["SystemRoot"]) / "System32/WindowsPowerShell/v1.0/powershell.exe"
        script = Path(__file__).with_name("windows_ocr.ps1")
        with TemporaryDirectory(prefix="physsnap-") as folder:
            path = Path(folder) / "upload.img"
            path.write_bytes(image)
            result = subprocess.run(
                [str(executable), "-NoProfile", "-NonInteractive", "-ExecutionPolicy", "RemoteSigned",
                 "-File", str(script), str(path)],
                capture_output=True, encoding="utf-8-sig", errors="replace", timeout=12,
                creationflags=subprocess.CREATE_NO_WINDOW, check=True,
            )
            return result.stdout.strip()
    except (OSError, subprocess.SubprocessError) as exc:
        logging.getLogger("uvicorn.error").warning("local OCR failed: %s", type(exc).__name__)
        return ""
    finally:
        _slots.release()


async def read_local_image(image: bytes) -> str:
    if os.name != "nt" or os.getenv("PHYSSNAP_WINDOWS_OCR", "0") != "1":
        return ""
    if not image.startswith((b"\x89PNG\r\n\x1a\n", b"\xff\xd8\xff")):
        return ""
    return await asyncio.to_thread(_recognize, image)
