#!/usr/bin/env python3
"""Draws mac/background.png, the picture behind the icons in the disk image (640x440 points, 2x). Needs Google Chrome."""
import math, pathlib, subprocess, tempfile, time
here, tmp = pathlib.Path(__file__).parent, pathlib.Path(tempfile.mkdtemp())
hem = "".join(f"L{10 + 82 * i / 90:.2f} {88 - 6 * math.cos(6 * math.pi * i / 90):.2f}" for i in range(91))
ghost = f'<path d="M17 42C17 65 12.5 70.5 10 82{hem}C89 70.5 83 65 83 42Z"/><circle cx="47" cy="25" r="20"/><circle cx="29" cy="38" r="15"/><circle cx="68" cy="35" r="16"/>'
(tmp / "a.html").write_text(f"""<!doctype html><meta charset="utf-8"><style>
body{{margin:0;width:640px;height:440px;overflow:hidden;position:relative;text-align:center;color:#1d2b42;font-family:"Avenir Next",sans-serif;
 background:linear-gradient(170deg,#b9d2ec 0%,#d3e3f3 45%,#eef4fa 100%)}}
h1{{margin:30px 0 0;font-size:25px;font-weight:700;letter-spacing:-.01em}} p{{margin:5px 0 0;font-size:14px;font-weight:500;color:#3a4d69}}
svg{{position:absolute}}</style>
<h1>Перетащи AppRoute в «Программы»</h1><p>Если macOS не откроет его с первого раза, загляни в инструкцию</p>
<svg style="left:272px;top:163px" width="96" height="44" viewBox="0 0 96 44" fill="none" stroke="#4f78a8" stroke-width="5" stroke-linecap="round" stroke-linejoin="round"><path d="M6 22H88M72 7l16 15-16 15"/></svg>
<svg style="left:-46px;top:300px;opacity:.55" width="200" height="200" viewBox="0 0 100 100"><g fill="#fff">{ghost}</g></svg>
""")
out = here / "background.png"
shot = tmp / "shot.png"
chrome = subprocess.Popen(["/Applications/Google Chrome.app/Contents/MacOS/Google Chrome", "--headless=new", "--disable-gpu", f"--user-data-dir={tmp}/profile",
    "--hide-scrollbars", "--force-device-scale-factor=2", "--window-size=640,440", f"--screenshot={shot}", f"file://{tmp}/a.html"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
for _ in range(80):
    if shot.exists() and shot.stat().st_size: break
    time.sleep(.5)
time.sleep(1)
chrome.terminate()
out.write_bytes(shot.read_bytes())
subprocess.run(["sips", "-s", "dpiWidth", "144", "-s", "dpiHeight", "144", out], check=True, stdout=subprocess.DEVNULL)
print(out)
