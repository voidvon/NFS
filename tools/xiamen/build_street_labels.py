"""Rasterize the shared road and shop lettering using the game's existing fonts."""
from pathlib import Path

from xiamen_geo import OUTPUT

from PIL import Image, ImageDraw, ImageFont

ASSETS = Path(__file__).resolve().parents[2] / "assets"
# Rows are indexed by StageScenery.LABEL_EDGES. Use local names that also
# work on the reverse route, without implying a direction to the next exit.
LABELS = [
    ("演武大桥", "YANWU BRIDGE"), ("鹭江道", "LUJIANG RD"),
    ("镇海路", "ZHENHAI RD"), ("虎园路", "HUYUAN RD"),
    ("白鹭洲", "BAILUZHOU"), ("狐尾山", "HUWEI HILL"),
    ("湖滨南路", "HUBIN SOUTH RD"), ("白城", "BAICHENG"),
    ("龙虎山路", "LONGHUSHAN RD"), ("文屏路", "WENPING RD"),
    ("文屏立交", "WENPING IC"), ("龙虎北路", "LONGHU NORTH RD"),
    ("梅海岭", "MEIHAILING"), ("东坪山", "DONGPING HILL"),
    ("云顶岩", "YUNDING ROCK"),
    ("海风茶馆", ""), ("沙茶面", ""), ("鹭岛花店", ""), ("骑楼书屋", ""), ("海鲜小吃", ""),
]


def build():
    atlas = Image.new("L", (512, 240))
    draw = ImageDraw.Draw(atlas)
    cn = ImageFont.truetype(ASSETS / "fonts/YouSheBiaoTiHei-Subset.ttf", 25)
    latin = ImageFont.truetype(ASSETS / "fonts/ChakraPetch-BoldItalic.ttf", 11)
    for i, (name, roman) in enumerate(LABELS):
        x, y = (i % 4) * 128 + 64, (i // 4) * 48
        for text, font, cy in [(name, cn, 17 if roman else 24), (roman, latin, 35)]:
            if not text:
                continue
            left, top, right, bottom = draw.textbbox((0, 0), text, font=font)
            assert right - left <= 120 and bottom - top <= 30, text
            draw.text((x - (left + right) // 2, y + cy - (top + bottom) // 2), text, 255, font=font)
    out = OUTPUT / "assets/textures/env/street_labels.png"
    out.parent.mkdir(parents=True, exist_ok=True)
    atlas.save(out, optimize=True)


if __name__ == "__main__":
    build()
