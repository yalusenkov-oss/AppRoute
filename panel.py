#!/usr/bin/env python3
"""Shows access keys and downloads, refreshed every minute:  ./panel.py   (Ctrl+C closes it)"""
import datetime, json, pathlib, re, subprocess, sys, time

here = pathlib.Path(__file__).resolve().parent
private = pathlib.Path.home() / ".approute-release"
repo = re.search(r'^REPO="?([^"\s]+)', (here / "release.conf").read_text(), re.M)[1]
live = sys.stdout.isatty()

def color(code, text): return f"\033[{code}m{text}\033[0m" if live else text
def title(text): return "\n" + color("1;36", text)

def keys(used):
    path, rows, working = private / "keys.tsv", [], 0
    for line in path.read_text().splitlines() if path.exists() else []:
        number, name, term, *revoked = line.split("\t")
        end = re.fullmatch(r"до (\d+)\.(\d+)\.(\d+)", term)
        if revoked: status = color(31, "отозван")
        elif end and datetime.date(*map(int, end.groups()[::-1])) < datetime.datetime.now(datetime.timezone.utc).date(): status = color(33, "закончился")
        else: status = color(32, "работает"); working += 1
        rows.append(f"  {number}  {name[:30]:30}  {term[:24]:24}  {used.get(number, "-"):>9}  {status}")
    return [title(f"Ключи: {len(rows)}, работают: {working}"), color(2, f"  {'Номер':8}  {'Кому':30}  {'Срок':24}  {'Активаций':>9}"), *(rows or ["  Ключей пока нет"])]

def history(total):
    """GitHub has only totals, so earlier ones are kept here. Returns the total about a day ago and its time."""
    path, now = private / "stats.tsv", time.time()
    old = [tuple(map(int, l.split("\t"))) for l in path.read_text().splitlines()] if path.exists() else []
    if not old or now - old[-1][0] >= 3600:
        old.append((int(now), total))
        with path.open("a") as f: f.write(f"{int(now)}\t{total}\n")
    return next((x for x in reversed(old) if now - x[0] >= 86400), old[0])

def downloads():
    out = subprocess.run(["gh", "api", f"repos/{repo}/releases?per_page=100"], capture_output=True, text=True, timeout=30)
    if out.returncode: raise RuntimeError(out.stderr.strip() or "GitHub не ответил")
    rows, sums, used = [], [0, 0, 0], {}
    for release in json.loads(out.stdout):
        count = {a["name"]: a["download_count"] for a in release["assets"]}
        if release["tag_name"] == "keys":
            used = {name.removesuffix(".txt"): n for name, n in count.items()}
            continue
        row = [sum(n for name, n in count.items() if "Mac" in name),
               sum(n for name, n in count.items() if "Windows" in name or name.endswith(".exe")), count.get("update.json", 0)]
        sums = [a + b for a, b in zip(sums, row)]
        rows.append((release["tag_name"].lstrip("v"), row))
    line = lambda name, r: f"  {name:8}{r[0]:>6}{r[1]:>10}"
    since, before = history(sums[2])
    return used, [title("Скачивания, вместе с обновлениями"), color(2, f"  {'Версия':8}{'Mac':>6}{'Windows':>10}"),
            *(line(*r) for r in rows[:8]), color(1, line("Всего", sums)),
            title("Активность"),
            f"  AppRoute искал обновления {sums[2]} раз, из них {sums[2] - before} с {time.strftime('%d.%m %H:%M', time.localtime(since))}",
            color(2, "  Каждая программа делает это при запуске и раз в сутки.")]

last, used = [], {}
try:
    while True:
        note = "обновлено " + time.strftime("%H:%M")
        try: used, last = downloads()
        except (RuntimeError, OSError, ValueError, subprocess.TimeoutExpired) as e: note = color(31, f"GitHub недоступен: {str(e)[:80]}")
        text = "\n".join([color(1, "AppRoute") + "  " + note, *keys(used), *last, "",
                          color(2, "Новый ключ: ./key.sh \"Имя\" 30    Отозвать: ./key.sh revoke НОМЕР")])
        print(("\033[2J\033[3J\033[H" if live else "") + text, flush=True)
        if not live: break
        time.sleep(60)
except KeyboardInterrupt:
    print()
