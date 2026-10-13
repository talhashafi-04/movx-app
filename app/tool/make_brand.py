"""Draws the movx "Joint" mark (shoulder, elbow, wrist; angle at the elbow) and writes the app's icons.

    python tool/make_brand.py        # PNGs are rasterised by headless Chromium (Playwright)

The same geometry is drawn in Dart by lib/brand.dart (JointMark).
"""
import math, subprocess
from pathlib import Path

INK, PAPER, JOINT = "#121A26", "#F4F5F2", "#FF5A1F"
APP = Path(__file__).resolve().parent.parent
JX, JY = 50.0, 73.0          # elbow (the measured joint)
HALF = 33.0                  # half the V's opening, degrees (66 overall)
ARM = 60.0
STROKE = 10.0


def end(sign):
    a = math.radians(HALF)
    return JX + sign * ARM * math.sin(a), JY - ARM * math.cos(a)


def mark(ink, joint, arc=True, gap=16.0):
    a = math.radians(HALF)
    out = []
    for sign, knob in ((-1, 8.5), (1, 7.5)):
        ex, ey = end(sign)
        sx, sy = JX + sign * gap * math.sin(a), JY - gap * math.cos(a)
        out.append(f'<line x1="{sx:.2f}" y1="{sy:.2f}" x2="{ex:.2f}" y2="{ey:.2f}" stroke="{ink}" stroke-width="{STROKE}" stroke-linecap="round"/>')
        out.append(f'<circle cx="{ex:.2f}" cy="{ey:.2f}" r="{knob}" fill="{ink}"/>')
    if arc:
        r, s = 23.0, math.radians(31)
        x0, y0 = JX - r * math.sin(s), JY - r * math.cos(s)
        x1, y1 = JX + r * math.sin(s), JY - r * math.cos(s)
        out.append(f'<path d="M{x0:.2f} {y0:.2f} A{r} {r} 0 0 1 {x1:.2f} {y1:.2f}" fill="none" stroke="{joint}" stroke-width="6" stroke-linecap="round"/>')
    out.append(f'<circle cx="{JX}" cy="{JY}" r="10" fill="{joint}"/>')
    return "\n".join(out)


def svg(body, size=100, bg=None, radius=0, scale=1.0):
    off = (1 - scale) * 50
    rect = f'<rect width="100" height="100" rx="{radius}" fill="{bg}"/>' if bg else ""
    return (f'<svg xmlns="http://www.w3.org/2000/svg" width="{size}" height="{size}" viewBox="0 0 100 100">{rect}'
            f'<g transform="translate({off} {off}) scale({scale})">{body}</g></svg>')


JOBS = []


def png(svg_text, path, size):
    path.parent.mkdir(parents=True, exist_ok=True)
    JOBS.append({"svg": svg_text, "out": str(path), "size": size})


RENDER = """
const { chromium } = require(process.env.PW);
(async () => {
  const jobs = JSON.parse(require('fs').readFileSync(process.argv[2], 'utf8'));
  const b = await chromium.launch();
  for (const j of jobs) {
    const p = await b.newPage({ viewport: { width: j.size, height: j.size } });
    await p.setContent(`<html><body style="margin:0;background:transparent">${j.svg.replace(/width="\\d+" height="\\d+"/, `width="${j.size}" height="${j.size}"`)}</body></html>`);
    await p.screenshot({ path: j.out, omitBackground: true, clip: { x: 0, y: 0, width: j.size, height: j.size } });
    await p.close();
  }
  await b.close();
})();
"""


def render():
    import json, os, tempfile
    with tempfile.TemporaryDirectory() as d:
        Path(d, "jobs.json").write_text(json.dumps(JOBS))
        Path(d, "render.js").write_text(RENDER)
        pw = subprocess.run(["npm", "root", "-g"], capture_output=True, text=True).stdout.strip() + "/playwright"
        subprocess.run(["node", str(Path(d, "render.js")), str(Path(d, "jobs.json"))], check=True, env={**os.environ, "PW": pw})


def main():
    brand = APP / "assets" / "brand"
    brand.mkdir(parents=True, exist_ok=True)
    (brand / "mark.svg").write_text(svg(mark(INK, JOINT)))
    (brand / "mark_on_ink.svg").write_text(svg(mark(PAPER, JOINT), bg=INK, radius=22, scale=0.8))
    small = lambda: mark(PAPER, JOINT, arc=False)
    res = APP / "android" / "app" / "src" / "main" / "res"
    for d, s in {"mdpi": 48, "hdpi": 72, "xhdpi": 96, "xxhdpi": 144, "xxxhdpi": 192}.items():
        png(svg(mark(PAPER, JOINT), bg=INK, radius=22, scale=0.72), res / f"mipmap-{d}" / "ic_launcher.png", s)
        # adaptive icon layers are 108dp with a 72dp safe zone
        fg = s * 108 // 48
        png(svg(mark(PAPER, JOINT), scale=0.5), res / f"mipmap-{d}" / "ic_launcher_foreground.png", fg)
        png(svg(mark("#000000", "#000000"), scale=0.5), res / f"mipmap-{d}" / "ic_launcher_monochrome.png", fg)
    web = APP / "web"
    png(svg(small(), bg=INK, radius=22, scale=0.8), web / "favicon.png", 32)
    for s in (192, 512):
        png(svg(mark(PAPER, JOINT), bg=INK, radius=22, scale=0.72), web / "icons" / f"Icon-{s}.png", s)
        png(svg(mark(PAPER, JOINT), bg=INK, scale=0.6), web / "icons" / f"Icon-maskable-{s}.png", s)
    png(svg(mark(PAPER, JOINT), bg=INK, radius=22, scale=0.8), APP / "build" / "brand_preview.png", 400)
    render()


if __name__ == "__main__":
    main()
