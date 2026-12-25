r"""Draws the chart of website-intro.md: images/speed-intro-light.svg, lumiZip against Windows' tar.exe.

  python -I make-intro-chart.py

The numbers are medians in seconds, measured on 2026-12-25 (lumizip.md, under 속도, says what was found).
The page uses a PNG of it, images/speed-intro.png. Make it again with Edge or Chrome:

  msedge --headless=new --force-device-scale-factor=2 --window-size=808,516 --screenshot=images\speed-intro.png images\speed-intro-light.svg
"""
from pathlib import Path
GROUPS = (('소스 파일 5,041개, 176MB', (('ZIP', 0.65, 5.45), ('TGZ', 0.47, 5.11))),
          ('451MB 파일 1개', (('ZIP', 0.57, 22.03), ('TGZ', 0.50, 12.60))))
NAMES = ('lumiZip', 'Windows 기본 tar.exe')
INK, SOFT, GRID, BASE, BARS = '#191919', '#666666', '#e6e6e6', '#b8b8b8', ('#257de0', '#f47230')
W, LEFT, RIGHT, LONGEST, BAR, GAP, ROW = 760, 70, 80, 24, 26, 4, 78
scale = (W - LEFT - RIGHT) / LONGEST
def bar(x, y, w, color):
    r = min(6, w / 2)
    return f'<path fill="{color}" d="M{x} {y}h{w - r:.1f}a{r} {r} 0 0 1 {r} {r}v{BAR - 2 * r}a{r} {r} 0 0 1 -{r} {r}h-{w - r:.1f}z"/>'
out, y = [], 66
top = y - 12
for title, rows in GROUPS:
    out.append(f'<text x="0" y="{y + 8}" fill="{INK}" font-weight="600" stroke="#ffffff" stroke-width="6" paint-order="stroke">{title}</text>')
    y += 30
    for job, a, b in rows:
        out.append(f'<text x="{LEFT - 14}" y="{y + BAR + 8}" text-anchor="end" fill="{INK}">{job}</text>')
        for i, v in enumerate((a, b)):
            t = y + i * (BAR + GAP)
            out.append(bar(LEFT, t, v * scale, BARS[i]))
            best = i == 0
            out.append(f'<text x="{LEFT + v * scale + 10:.1f}" y="{t + 20}" fill="{INK if best else SOFT}"' + (' font-weight="600"' if best else '') + f'>{v:.2f}</text>')
        y += ROW
    y += 14
bottom = y - 22
grid = []
for s in range(0, 21, 5):
    x = LEFT + s * scale
    grid.append(f'<path stroke="{GRID if s else BASE}" d="M{x:.1f} {top}V{bottom}"/><text x="{x:.1f}" y="{bottom + 26}" text-anchor="middle" fill="{SOFT}">{s}초</text>')
legend = [f'<text x="0" y="24" fill="{SOFT}">압축에 걸린 시간, 짧을수록 빠름</text>']
for i, (n, x) in enumerate(zip(NAMES, (370, 500))):
    legend.append(f'<rect x="{x}" y="9" width="16" height="16" rx="3" fill="{BARS[i]}"/><text x="{x + 24}" y="24" fill="{INK}">{n}</text>')
says = '; '.join(f'{t} {j} {a:.2f}초 대 {b:.2f}초' for t, rows in GROUPS for j, a, b in rows)
h = bottom + 40
svg = (f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="-24 -16 {W + 48} {h + 32}" width="{W + 48}" height="{h + 32}" role="img" '
       f'font-family="\'Segoe UI\',\'Malgun Gothic\',\'Apple SD Gothic Neo\',\'Noto Sans KR\',sans-serif" font-size="18">'
       f'<title>lumiZip과 Windows 기본 tar.exe의 압축 시간 비교: {says}</title>' + ''.join(legend + grid + out) + '</svg>\n')
(Path(__file__).resolve().parent / 'images' / 'speed-intro-light.svg').write_text(svg, encoding='utf-8', newline='\n')
