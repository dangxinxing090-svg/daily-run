#!/usr/bin/env python3
"""跑者骨架比例试验场。

用与 make_icons.py 相同的「笔画并集 → 模糊收圆 → 阈值」流程渲染多套
骨架变体，输出对比板，用于挑选头部大小、笔画粗细与姿态。

运行：cd app && python3 tool/try_runner.py
输出：build/icons/variants.png
"""

import math
import os
import sys

from PIL import Image, ImageDraw, ImageFilter

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
BUILD = os.path.join(ROOT, "build", "icons")

BG = (13, 116, 206)
INK = (253, 253, 252)
DASH = (173, 205, 235)

VARIANTS = [
    {
        "name": "A now",
        "head": (30.0, 9.0, 4.9),
        "w": 3.5, "corner": 3.8, "blur": 0.0018,
        "strokes": [
            [(27.0, 14.0), (19.5, 25.0)],
            [(19.5, 25.0), (28.0, 28.0), (26.0, 38.0)],
            [(19.5, 25.0), (12.0, 31.0), (6.0, 30.0)],
            [(24.5, 17.5), (33.0, 19.0), (36.0, 14.0)],
            [(23.5, 19.0), (14.5, 18.0), (10.5, 23.5)],
        ],
    },
    {
        # 头落进躯干端头当脖子，两臂两腿分开，前小腿向前斜出
        "name": "T1 neck",
        "head": (30.6, 9.4, 3.2),
        "w": 3.2, "corner": 3.2, "blur": 0.0012,
        "strokes": [
            [(29.2, 13.0), (20.6, 24.4)],
            [(20.6, 24.4), (28.2, 27.0), (30.6, 34.4)],
            [(20.6, 24.4), (13.4, 29.2), (8.0, 26.4)],
            [(27.4, 15.6), (32.6, 17.4), (34.6, 12.4)],
            [(26.8, 17.0), (20.8, 20.0), (15.8, 22.6)],
        ],
    },
    {
        # 前腿抬膝更高，后腿蹬得更远，跨步更大
        "name": "T2 stride",
        "head": (30.8, 9.2, 3.1),
        "w": 3.15, "corner": 3.0, "blur": 0.0011,
        "strokes": [
            [(29.4, 12.8), (20.4, 24.6)],
            [(20.4, 24.6), (28.8, 26.6), (28.0, 35.2)],
            [(20.4, 24.6), (12.6, 29.4), (6.6, 26.0)],
            [(27.6, 15.4), (33.2, 17.0), (35.4, 11.8)],
            [(26.6, 17.2), (20.4, 20.4), (15.0, 23.4)],
        ],
    },
    {
        # 后臂后上摆，与前腿形成对角，姿态更像冲刺
        "name": "T3 sprint",
        "head": (30.4, 9.6, 3.2),
        "w": 3.2, "corner": 3.2, "blur": 0.0012,
        "strokes": [
            [(29.0, 13.2), (20.8, 24.2)],
            [(20.8, 24.2), (28.4, 26.8), (29.6, 35.0)],
            [(20.8, 24.2), (13.6, 29.6), (7.4, 27.2)],
            [(27.2, 15.8), (33.0, 17.2), (35.0, 12.0)],
            [(26.6, 17.4), (20.2, 19.6), (15.4, 16.0)],
        ],
    },
    {
        # 笔画再细一档，头部略小，整体更轻盈
        "name": "T4 light",
        "head": (30.6, 9.6, 3.05),
        "w": 3.0, "corner": 3.0, "blur": 0.0011,
        "strokes": [
            [(29.0, 13.2), (20.8, 24.2)],
            [(20.8, 24.2), (28.4, 26.8), (29.6, 35.0)],
            [(20.8, 24.2), (13.6, 29.6), (7.4, 27.2)],
            [(27.2, 15.8), (33.0, 17.2), (35.0, 12.0)],
            [(26.6, 17.4), (20.4, 20.2), (15.2, 22.8)],
        ],
    },
]

SPEED = [
    [(3.6, 14.6), (6.6, 14.45), (9.6, 14.6)],
    [(2.6, 20.4), (5.4, 20.25), (8.2, 20.4)],
]
SPEED_W = 2.6


def rounded(pts, radius, per=90):
    if len(pts) < 3:
        return list(pts)
    out = [pts[0]]
    for i in range(1, len(pts) - 1):
        p0, p1, p2 = pts[i - 1], pts[i], pts[i + 1]
        v1 = (p0[0] - p1[0], p0[1] - p1[1])
        v2 = (p2[0] - p1[0], p2[1] - p1[1])
        l1, l2 = math.hypot(*v1), math.hypot(*v2)
        if l1 == 0 or l2 == 0:
            continue
        r = min(radius, l1 * 0.45, l2 * 0.45)
        a = (p1[0] + v1[0] / l1 * r, p1[1] + v1[1] / l1 * r)
        b = (p1[0] + v2[0] / l2 * r, p1[1] + v2[1] / l2 * r)
        out.append(a)
        for k in range(1, per + 1):
            t = k / per
            u = 1 - t
            out.append((
                u * u * a[0] + 2 * u * t * p1[0] + t * t * b[0],
                u * u * a[1] + 2 * u * t * p1[1] + t * t * b[1],
            ))
    out.append(pts[-1])
    return out


def render(v, size=384, fill=0.83, with_dash=True):
    head = v["head"]
    strokes = v["strokes"]
    w, corner, blur_ratio = v["w"], v["corner"], v["blur"]

    xs, ys = [], []
    for line in strokes:
        r = w / 2
        for x, y in rounded(line, corner):
            xs += [x - r, x + r]
            ys += [y - r, y + r]
    hx, hy, hr = head
    xs += [hx - hr, hx + hr]
    ys += [hy - hr, hy + hr]
    if with_dash:
        # 与 make_icons.py 一致：速度线也计入取景，不会被裁到画面外
        for line in SPEED:
            r = SPEED_W / 2
            for x, y in rounded(line, 1.6):
                xs += [x - r, x + r]
                ys += [y - r, y + r]
    x0, x1, y0, y1 = min(xs), max(xs), min(ys), max(ys)
    scale = min(size * fill / (x1 - x0), size * fill / (y1 - y0))
    cx, cy = (x0 + x1) / 2, (y0 + y1) / 2

    def tf(p):
        return (size / 2 + (p[0] - cx) * scale, size / 2 + (p[1] - cy) * scale)

    mask = Image.new("L", (size, size), 0)
    d = ImageDraw.Draw(mask)
    c = tf((hx, hy))
    rad = hr * scale
    d.ellipse([c[0] - rad, c[1] - rad, c[0] + rad, c[1] + rad], fill=255)
    for line in strokes:
        pts = [tf(p) for p in rounded(line, corner)]
        sw = w * scale
        d.line(pts, fill=255, width=int(round(sw)), joint="curve")
        for p in pts:
            d.ellipse([p[0] - sw / 2, p[1] - sw / 2,
                       p[0] + sw / 2, p[1] + sw / 2], fill=255)
    mask = mask.filter(ImageFilter.GaussianBlur(size * blur_ratio)).point(
        lambda x: 255 if x >= 128 else 0)

    img = Image.new("RGBA", (size, size), BG + (255,))
    img.paste(Image.new("RGBA", (size, size), INK + (255,)), (0, 0), mask)

    if with_dash:
        dm = Image.new("L", (size, size), 0)
        dd = ImageDraw.Draw(dm)
        for line in SPEED:
            pts = [tf(p) for p in rounded(line, 1.6)]
            sw = SPEED_W * scale
            dd.line(pts, fill=255, width=int(round(sw)), joint="curve")
            for p in pts:
                dd.ellipse([p[0] - sw / 2, p[1] - sw / 2,
                            p[0] + sw / 2, p[1] + sw / 2], fill=255)
        img.paste(Image.new("RGBA", (size, size), DASH + (255,)), (0, 0), dm)

    corner_m = Image.new("L", (size, size), 0)
    ImageDraw.Draw(corner_m).rounded_rectangle(
        [0, 0, size - 1, size - 1], radius=int(size * 0.223), fill=255)
    img.putalpha(corner_m)
    return img


def main():
    tile = 300
    small = 96
    pad = 26
    cols = len(VARIANTS)
    row1 = tile + 54
    row2 = small + 40
    width = pad * 2 + cols * (tile + pad)
    height = pad + row1 + row2 + pad + 20

    sheet = Image.new("RGBA", (width, height), (247, 246, 243, 255))
    draw = ImageDraw.Draw(sheet)

    for i, v in enumerate(VARIANTS):
        x = pad + i * (tile + pad)
        big = render(v, size=tile)
        sheet.paste(big, (x, pad), big)
        draw.text((x, pad + tile + 10), v["name"], fill=(40, 38, 34, 255))
        draw.text((x, pad + tile + 30),
                  f"w{v['w']} r{v['head'][2]} blur{v['blur']}",
                  fill=(120, 116, 108, 255))

        s = render(v, size=small)
        sy = pad + row1
        sheet.paste(s, (x + (tile - small) // 2, sy), s)
        draw.text((x + (tile - small) // 2, sy + small + 8), "96",
                  fill=(120, 116, 108, 255))

        tiny = render(v, size=44)
        sheet.paste(tiny, (x + (tile - small) // 2 + small + 18, sy + 26), tiny)

    out = os.path.join(BUILD, "variants.png")
    os.makedirs(BUILD, exist_ok=True)
    sheet.convert("RGB").save(out)
    print("wrote", os.path.relpath(out, ROOT))
    return 0


if __name__ == "__main__":
    sys.exit(main())
