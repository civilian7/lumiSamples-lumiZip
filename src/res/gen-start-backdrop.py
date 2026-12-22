r'''gen-start-backdrop: the picture behind the start page's place for files - Namsan, N Seoul Tower and the city, as in
lumiStudio's About (lumi: source/ide/tools/gen-about-backdrop.py), here wide -> start-backdrop.png beside this file
(the STARTBACKDROP resource; LumiZip.StartView draws it, its opacity there).
  python -I gen-start-backdrop.py
Drawn at four times the size and scaled down (smooth edges). The tower is near the right edge, which is always shown.
'''
import math
from pathlib import Path
from PIL import Image, ImageDraw

WIDTH, HEIGHT = 2700, 900
SUPER = 4
GREY = (110, 110, 110)
# each layer's opacity (0..1): the far ridges, Namsan, the tower, the city
FAR, HILL, TOWER, CITY = 0.35, 0.6, 0.92, 0.78
# Namsan: a long, gentle ridge (of the width; past the right edge), its crest under the tower
NAMSAN_LEFT, NAMSAN_RIGHT, NAMSAN_CREST, NAMSAN_BASE, NAMSAN_RISE = 0.25, 1.3, 0.875, 0.9, 0.22


def hill(width, height, left, right, crest, base, rise):
    """a smooth hill from left to right (of the width), its top rise over base (of the height) at crest, closed
    along the bottom"""
    points = [(left * width, height)]
    for step in range(121):
        x = left + (right - left) * step / 120
        span = crest - left if x < crest else right - crest
        along = min(1.0, abs(x - crest) / span)
        points.append((x * width, (base - rise * (0.5 + 0.5 * math.cos(math.pi * along))) * height))
    points.append((right * width, height))
    return points


def main():
    size = (WIDTH * SUPER, HEIGHT * SUPER)
    width, height = size

    def far(draw):
        draw.polygon(hill(width, height, -0.2, 0.3, 0.05, 0.9, 0.1), fill=255)
        draw.polygon(hill(width, height, 0.12, 0.62, 0.38, 0.9, 0.17), fill=255)
        draw.polygon(hill(width, height, 0.7, 1.2, 1.0, 0.9, 0.18), fill=255)

    def namsan(draw):
        draw.polygon(hill(width, height, NAMSAN_LEFT, NAMSAN_RIGHT, NAMSAN_CREST, NAMSAN_BASE, NAMSAN_RISE), fill=255)

    tower_x = NAMSAN_CREST * width
    foot = (NAMSAN_BASE - NAMSAN_RISE) * height + 2 * SUPER
    step = height * 0.56 / 100

    def at(x, y):
        """the tower's own frame: x across from its axis, y down from the antenna's tip (0) to its foot (100)"""
        return (tower_x + x * step, foot - (100 - y) * step)

    def tower(draw):
        def taper(top_half, bottom_half, top, bottom):
            draw.polygon([at(-bottom_half, bottom), at(bottom_half, bottom), at(top_half, top), at(-top_half, top)], fill=255)

        def band(half, top, bottom, value=255, round_by=0):
            box = [at(-half, top), at(half, bottom)]
            if round_by:
                draw.rounded_rectangle(box, radius=round_by * step, fill=value)
            else:
                draw.rectangle(box, fill=value)

        # the building at its foot, a step over it
        taper(5.2, 6.4, 95, 100)
        band(3.4, 92, 95)
        # the shaft, narrowing up to the observatory
        taper(1.5, 2.3, 50, 92)
        # the observatory: a drum, its windows' bands lighter between solid rims; the deck over it narrower
        band(5.2, 41, 50, 140, 0.6)
        band(5.3, 41, 42.6, 255, 0.4)
        band(5.3, 45, 46.2)
        band(5.6, 48.6, 50, 255, 0.4)
        taper(3.6, 4.4, 37.6, 41)
        band(4.2, 39, 39.8)
        # the neck to the antenna
        taper(1.6, 2.6, 34.5, 37.6)
        # the antenna: its lower mast, a platform, the upper mast thinning to the tip, a ring on it
        band(0.9, 19, 34.5)
        band(1.7, 18, 19.2)
        taper(0.25, 0.55, 1, 18)
        band(1.1, 9, 9.8)

    blocks = [(0.00, 0.05, 0.07), (0.05, 0.04, 0.11), (0.09, 0.06, 0.08), (0.15, 0.03, 0.14), (0.18, 0.05, 0.09),
              (0.23, 0.04, 0.12), (0.27, 0.06, 0.06), (0.33, 0.04, 0.10), (0.37, 0.05, 0.15), (0.42, 0.04, 0.08),
              (0.46, 0.06, 0.11), (0.52, 0.03, 0.07), (0.55, 0.05, 0.13), (0.60, 0.04, 0.09), (0.64, 0.06, 0.06),
              (0.70, 0.04, 0.10), (0.74, 0.05, 0.08), (0.79, 0.03, 0.12), (0.82, 0.06, 0.07), (0.88, 0.04, 0.10),
              (0.92, 0.05, 0.13), (0.97, 0.03, 0.08)]

    def city(draw):
        # the blocks are one height wide: they repeat, each time others being the tall ones
        for turn in range(3):
            for index, (left, wide, _) in enumerate(blocks):
                tall = blocks[(index + turn * 7) % len(blocks)][2]
                x = (turn + left) * height
                draw.rectangle([x, height * (1 - tall), x + wide * height - 2 * SUPER, height], fill=255)

    # each layer covers what is behind it (a nearer hill hides the far ridge, not shows it through): the opacity
    # of a point is its front layer's
    opacity_map = Image.new('L', size, 0)
    for draw_on, opacity in ((far, FAR), (namsan, HILL), (tower, TOWER), (city, CITY)):
        mask = Image.new('L', size, 0)
        draw_on(ImageDraw.Draw(mask))
        opacity_map.paste(int(255 * opacity), mask=mask)
    picture = Image.new('RGBA', size, GREY + (0,))
    picture.putalpha(opacity_map)
    picture = picture.resize((WIDTH, HEIGHT), Image.LANCZOS)
    out = Path(__file__).resolve().parent / 'start-backdrop.png'
    picture.save(out, optimize=True)
    print(out, picture.size)


if __name__ == '__main__':
    main()
