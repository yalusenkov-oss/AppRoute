#!/usr/bin/env python3
"""Shows installs, daily users and downloads, refreshed every minute:  ./panel.py   (Ctrl+C closes it)"""
import json, pathlib, re, subprocess, sys, time

here = pathlib.Path(__file__).resolve().parent
private = pathlib.Path.home() / ".approute-release"
repo = re.search(r'^REPO="?([^"\s]+)', (here / "release.conf").read_text(), re.M)[1]
live = sys.stdout.isatty()

def color(code, text): return f"\033[{code}m{text}\033[0m" if live else text
def title(text): return "\n" + color("1;36", text)

def history(name, total):
    """GitHub has only totals, so earlier ones are kept here. Returns the total about a day ago and its time."""
    path, now = private / f"{name}.tsv", time.time()
    old = [tuple(map(int, l.split("\t"))) for l in path.read_text().splitlines()] if path.exists() else []
    if not old or now - old[-1][0] >= 3600:
        old.append((int(now), total))
        with path.open("a") as f: f.write(f"{int(now)}\t{total}\n")
    return next((x for x in reversed(old) if now - x[0] >= 86400), old[0])

def downloads():
    out = subprocess.run(["gh", "api", f"repos/{repo}/releases?per_page=100"], capture_output=True, text=True, timeout=30)
    if out.returncode: raise RuntimeError(out.stderr.strip() or "GitHub не ответил")
    rows, sums, stats = [], [0, 0], {}
    for release in json.loads(out.stdout):
        count = {a["name"]: a["download_count"] for a in release["assets"]}
        if release["tag_name"] == "stats":
            stats = count
            continue
        row = [sum(n for name, n in count.items() if "Mac" in name),
               sum(n for name, n in count.items() if "Windows" in name or name.endswith(".exe"))]
        sums = [a + b for a, b in zip(sums, row)]
        rows.append((release["tag_name"].lstrip("v"), row))
    installed, active = stats.get("installed.txt", 0), stats.get("active.txt", 0)
    since, before = history("active", active)
    _, installed_before = history("installed", installed)
    when = time.strftime("%d.%m %H:%M", time.localtime(since))
    line = lambda name, r: f"  {name:8}{r[0]:>6}{r[1]:>10}"
    return [title("Пользователи"),
            f"  Установок всего       {color(1, installed)}   (+{installed - installed_before} с {when})",
            (f"  Пользовались за сутки {color(1, active - before)}" if 20 * 3600 <= time.time() - since <= 30 * 3600 else
             f"  Отметок с {when}  {color(1, active - before)}   (за сутки станет видно, когда панель проработает день)"),
            color(2, "  Каждая копия AppRoute отмечается раз в сутки, пока запущена. Числа примерные."),
            title("Скачивания, вместе с обновлениями"), color(2, f"  {'Версия':8}{'Mac':>6}{'Windows':>10}"),
            *(line(*r) for r in rows[:8]), color(1, line("Всего", sums))]

last = []
try:
    while True:
        note = "обновлено " + time.strftime("%H:%M")
        try: last = downloads()
        except (RuntimeError, OSError, ValueError, subprocess.TimeoutExpired) as e: note = color(31, f"GitHub недоступен: {str(e)[:80]}")
        text = "\n".join([color(1, "AppRoute") + "  " + note, *last])
        print(("\033[2J\033[3J\033[H" if live else "") + text, flush=True)
        if not live: break
        time.sleep(60)
except KeyboardInterrupt:
    print()
