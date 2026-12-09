"""Draws the README screenshots from an invented mailbox (see demo_mail.py).

Needs: pyte (pip install pyte), Google Chrome, cwebp, and a built mt.

    python3 Scripts/screenshots.py .build/release/mt docs
"""
import fcntl, os, pty, select, shutil, struct, subprocess, sys, tempfile, termios, time
from pathlib import Path

import pyte
sys.path.insert(0, str(Path(__file__).parent))
import demo_mail

CHROME = "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
BADGES = "alex@northwind.example work\nalex.rivera@fastmail.example home\nhello@riverastudio.example side\n"

ANSI16 = ["#1b1d23", "#e06c75", "#98c379", "#e5c07b", "#61afef", "#c678dd", "#56b6c2", "#abb2bf",
          "#5c6370", "#ff7b86", "#b5e890", "#f0d28c", "#7ec3ff", "#d896ee", "#74d4df", "#ffffff"]
NAMES = ["black", "red", "green", "brown", "blue", "magenta", "cyan", "white"]
FG, BG = "#d7dae0", "#16181d"


def colour(value, default):
    if value == "default":
        return default
    if value in NAMES:
        return ANSI16[NAMES.index(value)]
    if value.startswith("bright") and value[6:] in NAMES:
        return ANSI16[8 + NAMES.index(value[6:])]
    return "#" + value if len(value) == 6 else default


def run(mt, args, env, rows, cols, keys=(), settle=1.2):
    """Runs mt on a terminal, sends keys, and returns the drawn screen."""
    pid, fd = pty.fork()
    if pid == 0:
        fcntl.ioctl(0, termios.TIOCSWINSZ, struct.pack("HHHH", rows, cols, 0, 0))
        os.execve(mt, [mt, *args], env)
    screen = pyte.Screen(cols, rows)
    stream = pyte.ByteStream(screen)

    def drain(seconds):
        end = time.time() + seconds
        while time.time() < end:
            if select.select([fd], [], [], 0.1)[0]:
                try:
                    data = os.read(fd, 65536)
                except OSError:
                    return
                if not data:
                    return
                stream.feed(data)

    drain(settle)
    for key in keys:
        os.write(fd, key.encode())
        drain(0.6)
    snapshot = [[screen.buffer[y][x] for x in range(cols)] for y in range(rows)]
    try:
        os.write(fd, b"qq")
        drain(0.3)
        os.kill(pid, 9)
    except OSError:
        pass
    os.waitpid(pid, 0)
    os.close(fd)
    return snapshot


def html(rows, title, prompt):
    # Drop blank rows at the end.
    while rows and all(c.data == " " and c.bg == "default" for c in rows[-1]):
        rows.pop()
    lines = []
    for row in rows:
        runs, current, text = [], None, ""
        for cell in row:
            fg, bg = colour(cell.fg, FG), colour(cell.bg, "")
            if cell.reverse:
                fg, bg = bg or BG, fg
            style = (fg, bg, cell.bold, cell.italics, cell.underscore)
            if style != current and text:
                runs.append((current, text)); text = ""
            current = style
            text += cell.data
        runs.append((current, text))
        spans = ""
        for (fg, bg, bold, italic, underline), chunk in runs:
            css = f"color:{fg};width:{len(chunk)}ch;"
            css += f"background:{bg};" if bg else ""
            css += "font-weight:700;" if bold else ""
            css += "font-style:italic;" if italic else ""
            css += "text-decoration:underline;" if underline else ""
            chunk = chunk.replace("&", "&amp;").replace("<", "&lt;").replace("✉", "✉︎")
            spans += f'<span style="{css}">{chunk}</span>'
        lines.append(f'<div class="row">{spans}</div>')
    return f"""<!doctype html><meta charset="utf-8"><style>
body{{margin:0;padding:34px 38px 42px;background:linear-gradient(135deg,#2b3550,#4a3d63 55%,#6b4a63)}}
.win{{display:inline-block;background:{BG};border-radius:11px;box-shadow:0 22px 60px rgba(0,0,0,.5),0 0 0 1px rgba(255,255,255,.08);overflow:hidden}}
.bar{{height:34px;background:#23262d;display:flex;align-items:center;padding:0 14px;gap:8px;color:#8b909b;font:13px -apple-system,sans-serif}}
.bar i{{width:12px;height:12px;border-radius:50%;display:block}}
.bar b{{flex:1;text-align:center;font-weight:500;margin-right:44px}}
.term{{padding:14px 18px 18px;font:15px/21px Menlo,monospace;color:{FG};font-variant-ligatures:none}}
.row{{white-space:pre;height:21px}}
.row span{{display:inline-block;white-space:pre}}
.prompt span{{display:inline}}
</style><div class="win"><div class="bar"><i style="background:#ff5f57"></i><i style="background:#febc2e"></i><i style="background:#28c840"></i><b>{title}</b></div>
<div class="term">{prompt}{"".join(lines)}</div></div>"""


def shoot(page, out_png, width, height):
    subprocess.run([CHROME, "--headless=new", "--disable-gpu", "--hide-scrollbars", "--force-device-scale-factor=2",
                    f"--window-size={width},{height}", f"--screenshot={out_png}", f"file://{page}"],
                   check=True, capture_output=True)


def main(mt, out):
    mt, out = os.path.abspath(mt), Path(out)
    out.mkdir(parents=True, exist_ok=True)
    work = Path(tempfile.mkdtemp())
    (work / "config").mkdir()
    (work / "config" / "badges").write_text(BADGES)
    demo_mail.build(work / "mail")
    env = {"PATH": os.environ["PATH"], "TERM": "xterm-256color", "TERM_PROGRAM": "iTerm.app", "LANG": "en_US.UTF-8",
           "HOME": str(work), "MT_MAIL_DIR": str(work / "mail"), "MT_CONFIG_DIR": str(work / "config")}
    first_id = 20427
    shots = [  # name, args, rows, cols, keys, window title, command shown
        ("cover", ["ui"], 22, 100, ["j", "j"], "mt ui", None),
        ("list", [], 24, 100, [], "Terminal", "mt"),
        ("read", [str(first_id)], 34, 100, [], "Terminal", f"mt {first_id}"),
        ("search", ["invioce", "pdf", "from", "dana"], 8, 100, [], "Terminal", "mt invioce pdf from dana"),
        ("ui-read", ["ui"], 30, 100, ["\r"], "mt ui", None),
    ]
    for name, args, rows, cols, keys, title, shown in shots:
        screen = run(mt, args, env, rows, cols, keys)
        prompt = ""
        if shown:
            prompt = f'<div class="row prompt"><span style="color:#98c379">❯</span> <span style="color:#abb2bf">{shown}</span></div>'
        page = work / f"{name}.html"
        page.write_text(html(screen, title, prompt), encoding="utf-8")
        used = sum(1 for _ in screen) + (1 if shown else 0)
        png = work / f"{name}.png"
        shoot(page, png, int(cols * 9.03 + 36 + 76), int(used * 21 + 34 + 32 + 76))
        subprocess.run(["cwebp", "-quiet", "-q", "92", str(png), "-o", str(out / f"{name}.webp")], check=True)
        shutil.copy(png, work / f"keep-{name}.png")
        print("wrote", out / f"{name}.webp")
    shutil.rmtree(work)


if __name__ == "__main__":
    main(sys.argv[1], sys.argv[2])
