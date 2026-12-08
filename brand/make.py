#!/usr/bin/env python3
"""Draws brand/approute.png (3840x2160) around the program's real window. Needs Google Chrome.
make.py gift "30 дней с момента активации" draws brand/gift.png for giving away access keys.
make.py story "Ключ на 5 устройств" "30 дней с момента активации" draws brand/story.png (2160x3840)."""
import json, math, os, pathlib, subprocess, sys, tempfile, time

mode = sys.argv[1] if len(sys.argv) > 1 else "approute"
gift = sys.argv[2] if mode != "approute" else ""
width, height = (1080, 1920) if mode == "story" else (1920, 1080)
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
shape = f'<path d="M17 42C17 65 12.5 70.5 10 82{hem}C89 70.5 82.4 65 82.4 42Z"/><circle cx="47" cy="25" r="20"/><circle cx="29" cy="38" r="15"/><circle cx="68" cy="35" r="16"/>'
small = f'<svg viewBox="4 0 92 98"><g fill="#fff" stroke="#263347" stroke-width="7" stroke-linejoin="round">{shape}</g><g fill="#fff">{shape}</g><g fill="#263347"><ellipse cx="40" cy="50.5" rx="5" ry="7.500"/><ellipse cx="60" cy="50.5" rx="5" ry="7.500"/></g></svg>'

def wave(y, amp, length, phase, color, opacity):
    pts = " ".join(f"{x},{y + amp * math.sin(x / length + phase) + amp * .4 * math.sin(x / length * 2.1 + phase * 2):.1f}" for x in range(-80, 2001, 20))
    return f'<polygon points="-80,1180 {pts} 2000,1180" fill="{color}" opacity="{opacity}"/>'

# The key the ghost holds in the gift picture: a ring, a shaft and two teeth, drawn from its ring along +x.
outline = "M11.300 -3A11.700 11.700 0 1 0 11.300 3H53A3 3 0 0 0 53 -3ZM-6 0A5.500 5.500 0 1 1 5 0A5.500 5.500 0 1 1 -6 0Z"
teeth = '<rect x="39.500" y="0" width="5" height="9" rx="1.300"/><rect x="47.500" y="0" width="5" height="11.500" rx="1.300"/>'
metal = f'<path fill-rule="evenodd" d="{outline}"/>{teeth}'
key = f"""<g style="filter:drop-shadow(0 2px 2.500px rgba(38,66,104,.42))"><g transform="translate(87 58) rotate(166) scale(.94 -.94)">
<g fill="#16263f" transform="translate(-.3 1.200)">{metal}</g><g fill="url(#k)">{metal}</g>
<path d="M14 -1.500H52" stroke="#a9c8ea" stroke-width=".7" stroke-linecap="round" opacity=".75"/></g></g>
<g fill="url(#h)" style="filter:drop-shadow(0 1px 1.200px rgba(38,66,104,.45))"><ellipse cx="70" cy="61.300" rx="5" ry="6.200" transform="rotate(-14 70 61.300)"/><ellipse cx="57.500" cy="64.500" rx="5" ry="6.200" transform="rotate(-14 57.500 64.500)"/></g>""" if gift else ""
copy = (f"<h1>Ключ<br>в подарок</h1><p>{gift}.<br>Для Mac и Windows.</p>" if mode == "gift" else
        "<h1>Нет VPN,<br>нет сети</h1><p>Выбранные программы выходят в&nbsp;интернет только через VPN.</p>")

offer = f'<div class="offer"><b>{gift}</b><br>{sys.argv[3]}.<br>Для Mac и Windows.</div>' if mode == "story" else ""
# Phones cover about 250 px at the top of a story and 340 px at the bottom.
story = """body{width:1080px;height:1920px} .copy{left:84px;top:250px;width:912px} .name{font-size:44px;margin-bottom:20px} h1{font-size:164px}
 p{font-size:40px;width:760px;margin-top:28px} .ghost{left:205px;top:775px;width:640px;height:640px}
 .offer{position:absolute;left:84px;top:1408px;font-size:37px;line-height:1.32;font-weight:500} .offer b{font-size:80px;line-height:1.15;letter-spacing:-.03em;font-weight:700}""" if mode == "story" else ""

(tmp / "all.html").write_text(f"""<!doctype html><meta charset="utf-8"><style>
*{{box-sizing:border-box}} body{{margin:0;width:1920px;height:1080px;overflow:hidden;position:relative;color:#1d2b42;
 font-family:"Avenir Next",sans-serif;background:linear-gradient(165deg,#7fa9d8 0%,#a9c8e8 42%,#dbe8f5 78%,#eef4fa 100%)}}
.back{{position:absolute;inset:0;width:100%;height:100%}} .ghost{{position:absolute;left:735px;top:120px;width:900px;height:900px;overflow:visible;filter:drop-shadow(0 50px 60px rgba(45,84,132,.38))}}
.copy{{position:absolute;left:112px;top:300px;width:620px}} .name{{font-size:38px;font-weight:600;margin:0 0 26px}}
h1{{font-size:118px;line-height:.98;letter-spacing:-.035em;font-weight:700;margin:0}} p{{font-size:31px;line-height:1.36;font-weight:500;margin:34px 0 0;width:500px}}
.win{{position:absolute;right:64px;bottom:96px;width:459px;height:HEIGHTpx;border-radius:16px;overflow:hidden;border:1px solid rgba(255,255,255,.75);
 backdrop-filter:blur(34px) saturate(1.3);box-shadow:0 40px 80px rgba(30,62,104,.36),0 6px 18px rgba(30,62,104,.2)}}
iframe{{border:0;width:340px;height:700px;transform:scale(1.35);transform-origin:0 0;background:transparent}}
.bar{{position:absolute;left:0;right:0;bottom:0;height:66px;background:rgba(244,249,253,.66);backdrop-filter:blur(30px);border-top:1px solid rgba(255,255,255,.8);display:flex;align-items:center;justify-content:center;gap:18px}}
.bar .app svg{{width:38px;height:38px;display:block}} .tray{{position:absolute;right:40px;display:flex;align-items:center;gap:20px;font-size:17px;font-weight:500;line-height:1.25;text-align:right}}
.tray span{{width:48px;height:48px;border-radius:9px;background:rgba(255,255,255,.85);display:grid;place-items:center}} .tray svg{{width:30px;height:30px}}
{".win,.bar{display:none} .ghost{left:830px;top:85px}" if gift else ""}{story}
</style>
<svg class="back" viewBox="0 0 1920 1080" preserveAspectRatio="xMidYMid slice"><defs><filter id="soft"><feGaussianBlur stdDeviation="10"/></filter></defs>
<g filter="url(#soft)">{wave(720, 60, 330, .4, "#fff", .28)}{wave(830, 55, 270, 2.2, "#8fb4dc", .35)}{wave(910, 40, 240, 4.1, "#fff", .5)}</g></svg>
<svg class="ghost" viewBox="0 0 100 100"><defs>
<linearGradient id="g" gradientUnits="userSpaceOnUse" x1="30" y1="5" x2="62" y2="96"><stop stop-color="#fff"/><stop offset=".55" stop-color="#f3f8fd"/><stop offset="1" stop-color="#bdd4ec"/></linearGradient>
<linearGradient id="k" gradientUnits="userSpaceOnUse" x1="0" y1="-12" x2="0" y2="12"><stop stop-color="#4f86c6"/><stop offset="1" stop-color="#274d80"/></linearGradient>
<linearGradient id="h" x1="0" y1="0" x2="0" y2="1"><stop stop-color="#fff"/><stop offset="1" stop-color="#d5e4f3"/></linearGradient>
<clipPath id="c">{shape}</clipPath><filter id="b" x="-50%" y="-50%" width="200%" height="200%"><feGaussianBlur stdDeviation="3.2"/></filter></defs>
<g fill="url(#g)">{shape}</g>
<g clip-path="url(#c)"><g filter="url(#b)"><path d="M84 30C78 52 88 70 96 92L104 92L100 25Z" fill="#8fb1d6" opacity=".6"/>
<path d="M36 96C39 84 38 76 36 68C42 76 43 86 42 96ZM63 96C65 84 65 77 64 69C69 77 70 86 69 96Z" fill="#8fb1d6" opacity=".55"/>
<ellipse cx="40" cy="17" rx="13" ry="8" fill="#fff"/></g></g>
<g fill="#263347"><ellipse cx="37" cy="47" rx="3.700" ry="6"/><ellipse cx="54" cy="47" rx="3.700" ry="6"/></g>{key}</svg>
<div class="copy"><div class="name">AppRoute</div>{copy}</div>{offer}
<div class="win"><iframe src="ui.html"></iframe></div>
<div class="bar">{"".join(f'<div class="app">{s}</div>' for _, s in icons)}<div class="tray"><span>{small}</span><div>12:00</div></div></div>
<script>onload=()=>{{const b=document.querySelector("iframe").contentDocument.body;document.querySelector(".win").style.height=b.getBoundingClientRect().height*1.35+"px"}}</script>""".replace("HEIGHTpx", "760px"))

out = here / f"{mode}.png"
shot = tmp / "shot.png"
chrome = subprocess.Popen(["/Applications/Google Chrome.app/Contents/MacOS/Google Chrome", "--headless=new", "--disable-gpu", f"--user-data-dir={tmp}/profile",
    "--allow-file-access-from-files", "--hide-scrollbars", "--force-device-scale-factor=2", f"--window-size={width},{height}", "--virtual-time-budget=4000",
    f"--screenshot={shot}", f"file://{tmp}/all.html"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
for _ in range(80):
    if shot.exists() and shot.stat().st_size: break
    time.sleep(.5)
time.sleep(1)
chrome.terminate()
out.write_bytes(shot.read_bytes())
print(out)
