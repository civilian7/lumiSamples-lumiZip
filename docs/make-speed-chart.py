"""Draws the speed comparison of the README: images/speed-*.svg, each for a light and a dark page.

  python -I make-speed-chart.py

The numbers are medians of five runs in seconds; README.md says how they were measured and has them as a table.
"""
from pathlib import Path

VERSIONS = ('lumiZip 0.7.0', '반디집 8.02 베타')
JOBS = ('압축', '자기가 만든 ZIP 풀기', '상대가 만든 ZIP 풀기')
RESULTS = {
    '큰 파일 1개, 1.06GB': ((0.83, 3.24), (0.48, 2.79), (1.54, 2.71)),
    '여러 종류의 파일 12개, 212MB': ((0.27, 0.69), (0.21, 0.24), (0.16, 0.23)),
    '소스 파일 4,138개, 98MB': ((0.42, 0.96), (2.71, 2.94), (2.58, 2.91)),
}
THEMES = {
    'light': dict(ink='#191919', soft='#666666', grid='#e6e6e6', base='#b8b8b8', bars=('#257de0', '#f47230')),
    'dark': dict(ink='#efefef', soft='#9c9c9c', grid='#30363d', base='#6e7681', bars=('#338ced', '#e76624')),
}
WIDTH, LEFT, RIGHT, LONGEST = 760, 196, 60, 3.5
BAR, BETWEEN, ROW = 14, 2, 44


def bar(x, y, width, color):
    r = min(4, width / 2)
    return (f'<path fill="{color}" d="M{x} {y}h{width - r:.1f}a{r} {r} 0 0 1 {r} {r}v{BAR - 2 * r}'
            f'a{r} {r} 0 0 1 -{r} {r}h-{width - r:.1f}z"/>')


def chart(results, theme):
    c = THEMES[theme]
    scale = (WIDTH - LEFT - RIGHT) / LONGEST
    out, y = [], 58
    titles = len(results) > 1
    grid_top = y - 12
    for name, rows in results.items():
        if titles:
            out.append(f'<text x="0" y="{y + 6}" fill="{c["ink"]}" font-weight="600">{name}</text>')
            y += 24
        for job, pair in zip(JOBS, rows):
            out.append(f'<text x="{LEFT - 12}" y="{y + BAR + 6}" text-anchor="end" fill="{c["ink"]}">{job}</text>')
            for i, value in enumerate(pair):
                top = y + i * (BAR + BETWEEN)
                best = value == min(pair)
                out.append(bar(LEFT, top, value * scale, c['bars'][i]))
                out.append(f'<text x="{LEFT + value * scale + 6:.1f}" y="{top + 12}" fill="{c["ink"] if best else c["soft"]}"'
                           f'{" font-weight=" + chr(34) + "600" + chr(34) if best else ""}>{value:.2f}</text>')
            y += ROW
        y += 12 if titles else 0
    bottom = y - (18 if titles else 6)
    grid = []
    for second in range(4):
        x = LEFT + second * scale
        grid.append(f'<path stroke="{c["grid"] if second else c["base"]}" d="M{x:.1f} {grid_top}V{bottom}"/>'
                    f'<text x="{x:.1f}" y="{bottom + 18}" text-anchor="middle" fill="{c["soft"]}">{second}초</text>')
    legend = [f'<text x="0" y="16" fill="{c["soft"]}">걸린 시간, 짧을수록 빠름</text>']
    for i, version in enumerate(VERSIONS):
        x = LEFT + 24 + i * 124
        legend.append(f'<rect x="{x}" y="5" width="12" height="12" rx="2" fill="{c["bars"][i]}"/>'
                      f'<text x="{x + 18}" y="16" fill="{c["ink"]}">{version}</text>')
    says = '; '.join(f'{name} {job} {a:.2f}초 대 {b:.2f}초' for name, rows in results.items() for job, (a, b) in zip(JOBS, rows))
    height = bottom + 28
    return (f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {WIDTH} {height}" width="{WIDTH}" height="{height}" role="img" '
            f'font-family="\'Segoe UI\',\'Malgun Gothic\',\'Apple SD Gothic Neo\',\'Noto Sans KR\',sans-serif" font-size="13">'
            f'<title>lumiZip과 반디집의 속도 비교: {says}</title>' + ''.join(legend + grid + out) + '</svg>\n')


folder = Path(__file__).resolve().parent / 'images'
first = dict([next(iter(RESULTS.items()))])
for theme in THEMES:
    for name, results in (('speed-large', first), ('speed-all', RESULTS)):
        (folder / f'{name}-{theme}.svg').write_text(chart(results, theme), encoding='utf-8', newline='\n')
