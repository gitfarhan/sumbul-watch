"""Rasterize a TTF into a 1-bit BMFont (.fnt + .png) for Connect IQ.

usage: uv run --with pillow python tools/make_font.py FONT.ttf SIZE OUT_BASENAME [CHARS]
Glyphs are thresholded (no antialiasing) for a crisp brutalist look.
"""

import sys
from pathlib import Path

from PIL import Image, ImageDraw, ImageFont

ttf, size, out = sys.argv[1], int(sys.argv[2]), Path(sys.argv[3])
chars = sys.argv[4] if len(sys.argv) > 4 else "".join(chr(c) for c in range(32, 127))

font = ImageFont.truetype(ttf, size)
ascent, descent = font.getmetrics()
line_h = ascent + descent
adv = round(font.getlength("M"))  # monospace advance

glyphs = []
for ch in chars:
    # Render each glyph in a full line-height cell so yoffset stays simple.
    cell = Image.new("L", (adv + 4, line_h), 0)
    ImageDraw.Draw(cell).text((0, 0), ch, font=font, fill=255)
    bw = cell.point(lambda v: 255 if v >= 128 else 0)
    box = bw.getbbox()
    if box is None:  # space
        glyphs.append((ch, None, 0, 0))
        continue
    glyphs.append((ch, bw.crop(box), box[0], box[1]))

# Pack into rows.
W = 512
x = y = 0
row_h = 0
placed = []
for ch, img, xo, yo in glyphs:
    w, h = (img.size if img else (0, 0))
    if x + w + 1 > W:
        x, y, row_h = 0, y + row_h + 1, 0
    placed.append((ch, img, x, y, w, h, xo, yo))
    x += w + 1
    row_h = max(row_h, h)
H = y + row_h + 1

atlas = Image.new("RGBA", (W, H), (0, 0, 0, 0))
for ch, img, px, py, w, h, xo, yo in placed:
    if img:
        white = Image.new("RGBA", img.size, (255, 255, 255, 255))
        atlas.paste(white, (px, py), img)

png = out.with_suffix(".png")
atlas.save(png)
lines = [
    f'info face="{Path(ttf).stem}" size={size} bold=0 italic=0 charset="" unicode=1 stretchH=100 smooth=0 aa=1 padding=0,0,0,0 spacing=1,1',
    f"common lineHeight={line_h} base={ascent} scaleW={W} scaleH={H} pages=1 packed=0",
    f'page id=0 file="{png.name}"',
    f"chars count={len(placed)}",
]
for ch, img, px, py, w, h, xo, yo in placed:
    lines.append(
        f"char id={ord(ch)} x={px} y={py} width={w} height={h} xoffset={xo} yoffset={yo} xadvance={adv} page=0 chnl=15"
    )
out.with_suffix(".fnt").write_text("\n".join(lines) + "\n")
print(f"{out.name}: size={size} line={line_h} adv={adv} atlas={W}x{H} glyphs={len(placed)}")
