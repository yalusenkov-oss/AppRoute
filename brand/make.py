#!/usr/bin/env python3
"""Draws brand/approute.png (3840x2160) around the program's real window. Needs Google Chrome."""
import json, math, os, pathlib, subprocess, tempfile, time

here = pathlib.Path(__file__).resolve().parent
tmp = pathlib.Path(tempfile.mkdtemp())

def svg(body, bg):
    return (f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 32 32"><rect width="32" height="32" rx="8" fill="{bg}"/>'
            f'<g fill="none" stroke="#fff" stroke-width="2.4" stroke-linecap="round" stroke-linejoin="round">{body}</g></svg>')
icons = [
    ("Браузер", svg('<circle cx="16" cy="16" r="8.5"/><path d="M7.5 16h17M16 7.5c5 5 5 12 0 17c-5-5-5-12 0-17"/>', "#4f86c6")),
    ("Мессенджер", svg('<path d="M8 10.5h16v10H15l-4.500 4v-4H8z"/>', "#5aa9a0")),
    ("Музыка", svg('<path d="M13 21.500v-11l9-2v11"/><circle cx="10.800" cy="21.500" r="2.300"/><circle cx="19.800" cy="19.500" r="2.300"/>', "#8a7cc8")),
]

# The program's own page with sample data. 203.0.113.x is reserved for examples.
state = dict(enabled=True, working=True, vpn="Мой VPN", vpnApp=None, ip="203.0.113.24", country="AT", countryOK=True, access="", version="1.0",
             apps=[dict(name=n, path=n, icon="x") for n, _ in icons])
ui = (here.parent / "windows/ui.html").read_text()
ui = ui.replace("</script>\n</html>", f"""update({json.dumps(state)});
const art = {json.dumps([s for _, s in icons])};
document.querySelectorAll(".row img").forEach((e, i) => e.src = "data:image/svg+xml," + encodeURIComponent(art[i]));
</script>
</html>""")
(tmp / "ui.html").write_text(ui)

# The ghost of Sources/Ghost.swift on its 100x100 grid.
hem = "".join(f"L{10 + 82 * i / 90:.2f} {88 - 6 * math.cos(6 * math.pi * i / 90):.2f}" for i in range(91))
shape = f'<path d="M17 42C17 65 12.5 70.5 10 82{hem}C89 70.5 83 65 83 42Z"/><circle cx="47" cy="25" r="20"/><circle cx="29" cy="38" r="15"/><circle cx="68" cy="35" r="16"/>'
small = f'<svg viewBox="4 0 92 98"><g fill="#fff" stroke="#263347" stroke-width="7" stroke-linejoin="round">{shape}</g><g fill="#fff">{shape}</g><g fill="#263347"><ellipse cx="40" cy="50.5" rx="5" ry="7.500"/><ellipse cx="60" cy="50.5" rx="5" ry="7.500"/></g></svg>'

def wave(y, amp, length, phase, color, opacity):
    pts = " ".join(f"{x},{y + amp * math.sin(x / length + phase) + amp * .4 * math.sin(x / length * 2.1 + phase * 2):.1f}" for x in range(-80, 2001, 20))
    return f'<polygon points="-80,1180 {pts} 2000,1180" fill="{color}" opacity="{opacity}"/>'

(tmp / "all.html").write_text(f"""<!doctype html><meta charset="utf-8"><style>
*{{box-sizing:border-box}} body{{margin:0;width:1920px;height:1080px;overflow:hidden;position:relative;color:#1d2b42;
 font-family:"Avenir Next",sans-serif;background:linear-gradient(165deg,#7fa9d8 0%,#a9c8e8 42%,#dbe8f5 78%,#eef4fa 100%)}}
.back{{position:absolute;inset:0}} .ghost{{position:absolute;left:735px;top:120px;width:900px;height:900px;overflow:visible;filter:drop-shadow(0 50px 60px rgba(45,84,132,.38))}}
.copy{{position:absolute;left:112px;top:300px;width:620px}} .name{{font-size:38px;font-weight:600;margin:0 0 26px}}
h1{{font-size:118px;line-height:.98;letter-spacing:-.035em;font-weight:700;margin:0}} p{{font-size:31px;line-height:1.36;font-weight:500;margin:34px 0 0;width:500px}}
.win{{position:absolute;right:64px;bottom:96px;width:459px;height:HEIGHTpx;border-radius:16px;overflow:hidden;border:1px solid rgba(255,255,255,.75);
 backdrop-filter:blur(34px) saturate(1.3);box-shadow:0 40px 80px rgba(30,62,104,.36),0 6px 18px rgba(30,62,104,.2)}}
iframe{{border:0;width:340px;height:700px;transform:scale(1.35);transform-origin:0 0;background:transparent}}
.bar{{position:absolute;left:0;right:0;bottom:0;height:66px;background:rgba(244,249,253,.66);backdrop-filter:blur(30px);border-top:1px solid rgba(255,255,255,.8);display:flex;align-items:center;justify-content:center;gap:18px}}
.bar .app svg{{width:38px;height:38px;display:block}} .tray{{position:absolute;right:40px;display:flex;align-items:center;gap:20px;font-size:17px;font-weight:500;line-height:1.25;text-align:right}}
.tray span{{width:48px;height:48px;border-radius:9px;background:rgba(255,255,255,.85);display:grid;place-items:center}} .tray svg{{width:30px;height:30px}}
</style>
<svg class="back" viewBox="0 0 1920 1080"><defs><filter id="soft"><feGaussianBlur stdDeviation="10"/></filter></defs>
<g filter="url(#soft)">{wave(720, 60, 330, .4, "#fff", .28)}{wave(830, 55, 270, 2.2, "#8fb4dc", .35)}{wave(910, 40, 240, 4.1, "#fff", .5)}</g></svg>
<svg class="ghost" viewBox="0 0 100 100"><defs>
<linearGradient id="g" gradientUnits="userSpaceOnUse" x1="30" y1="5" x2="62" y2="96"><stop stop-color="#fff"/><stop offset=".55" stop-color="#f3f8fd"/><stop offset="1" stop-color="#bdd4ec"/></linearGradient>
<clipPath id="c">{shape}</clipPath><filter id="b" x="-50%" y="-50%" width="200%" height="200%"><feGaussianBlur stdDeviation="3.2"/></filter></defs>
<g fill="url(#g)">{shape}</g>
<g clip-path="url(#c)"><g filter="url(#b)"><path d="M84 30C78 52 88 70 96 92L104 92L100 25Z" fill="#8fb1d6" opacity=".6"/>
<path d="M36 96C39 84 38 76 36 68C42 76 43 86 42 96ZM63 96C65 84 65 77 64 69C69 77 70 86 69 96Z" fill="#8fb1d6" opacity=".55"/>
<ellipse cx="40" cy="17" rx="13" ry="8" fill="#fff"/></g></g>
<g fill="#263347"><ellipse cx="37" cy="47" rx="3.700" ry="6"/><ellipse cx="54" cy="47" rx="3.700" ry="6"/></g></svg>
<div class="copy"><div class="name">AppRoute</div><h1>Нет VPN,<br>нет сети</h1><p>Выбранные программы выходят в интернет только через VPN.</p></div>
<div class="win"><iframe src="ui.html"></iframe></div>
<div class="bar">{"".join(f'<div class="app">{s}</div>' for _, s in icons)}<div class="tray"><span>{small}</span><div>12:00</div></div></div>
<script>onload=()=>{{const b=document.querySelector("iframe").contentDocument.body;document.querySelector(".win").style.height=b.getBoundingClientRect().height*1.35+"px"}}</script>""".replace("HEIGHTpx", "760px"))

out = here / "approute.png"
shot = tmp / "shot.png"
chrome = subprocess.Popen(["/Applications/Google Chrome.app/Contents/MacOS/Google Chrome", "--headless=new", "--disable-gpu", f"--user-data-dir={tmp}/profile",
    "--allow-file-access-from-files", "--hide-scrollbars", "--force-device-scale-factor=2", "--window-size=1920,1080", "--virtual-time-budget=4000",
    f"--screenshot={shot}", f"file://{tmp}/all.html"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
for _ in range(80):
    if shot.exists() and shot.stat().st_size: break
    time.sleep(.5)
time.sleep(1)
chrome.terminate()
out.write_bytes(shot.read_bytes())
print(out)
