#!/usr/bin/env python3
"""生成 AppIcon.appiconset/AppIcon-1024.png（1024x1024，RGB 无 alpha）。

配色刻意避开小红书主色：靛蓝→紫渐变 + 白色笔记卡片 + 青色强调点。
用法: python Tools/make_icon.py [输出路径]
"""
import sys
from pathlib import Path

from PIL import Image, ImageDraw, ImageFilter

S = 1024
out = Path(sys.argv[1]) if len(sys.argv) > 1 else (
    Path(__file__).resolve().parent.parent
    / "Resources" / "Assets.xcassets" / "AppIcon.appiconset" / "AppIcon-1024.png"
)

# 1) 竖向渐变底
grad = Image.new("RGB", (1, S))
for y in range(S):
    t = y / (S - 1)
    grad.putpixel((0, y), (
        int(58 + (124 - 58) * t),
        int(76 + (58 - 76) * t),
        int(214 + (237 - 214) * t),
    ))
bg = grad.resize((S, S), Image.BILINEAR)

# 2) 卡片投影
shadow = Image.new("L", (S, S), 0)
ImageDraw.Draw(shadow).rounded_rectangle((232, 224, 792, 848), radius=72, fill=150)
shadow = shadow.filter(ImageFilter.GaussianBlur(28))
bg = Image.composite(Image.new("RGB", (S, S), (24, 22, 70)), bg, shadow)

# 3) 白色笔记卡片
d = ImageDraw.Draw(bg)
d.rounded_rectangle((232, 200, 792, 824), radius=72, fill=(255, 255, 255))
d.rounded_rectangle((272, 240, 752, 560), radius=40, fill=(220, 224, 255))
d.rounded_rectangle((272, 606, 640, 634), radius=14, fill=(58, 60, 84))
d.rounded_rectangle((272, 660, 520, 688), radius=14, fill=(150, 154, 178))
d.rounded_rectangle((272, 714, 560, 742), radius=14, fill=(150, 154, 178))
d.ellipse((656, 686, 744, 774), fill=(0, 199, 190))

out.parent.mkdir(parents=True, exist_ok=True)
bg.save(out, format="PNG", optimize=True)
print(f"wrote {out} {bg.size} {bg.mode} {out.stat().st_size}B")
