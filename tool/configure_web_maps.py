"""Generate the client-only Maps config before Flutter packages web assets."""

import json
import os
from pathlib import Path
import re

key = os.environ.get("MUSICIANS_MAPS_WEB_KEY", "")
if not re.fullmatch(r"[a-zA-Z0-9_-]{30,100}", key):
    raise SystemExit("Set a valid MUSICIANS_MAPS_WEB_KEY before building for web.")

target = Path(__file__).resolve().parents[1] / "web" / "maps_config.js"
target.write_text(f"window.musiciansMapsKey = {json.dumps(key)};\n", encoding="utf-8")
