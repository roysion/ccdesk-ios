# 生成 1024x1024 的 App 图标：深蓝到亮蓝的渐变，中间一个终端窗口和提示符。
# 用法：python tools/make-icon.py
from PIL import Image, ImageDraw, ImageFilter

S = 1024
img = Image.new("RGB", (S, S), "#0F1B3D")
draw = ImageDraw.Draw(img, "RGBA")

top = (15, 27, 61)
bottom = (46, 96, 255)
for y in range(S):
    t = y / (S - 1)
    e = t * t * (3 - 2 * t)
    r = round(top[0] + (bottom[0] - top[0]) * e)
    g = round(top[1] + (bottom[1] - top[1]) * e)
    b = round(top[2] + (bottom[2] - top[2]) * e)
    draw.line([(0, y), (S, y)], fill=(r, g, b, 255))

glow = Image.new("L", (S, S), 0)
ImageDraw.Draw(glow).ellipse([-380, -460, 620, 520], fill=110)
glow = glow.filter(ImageFilter.GaussianBlur(120))
overlay = Image.new("RGB", (S, S), "#5B8CFF")
img = Image.composite(overlay, img, glow.point(lambda v: v // 2))
draw = ImageDraw.Draw(img, "RGBA")

card = [176, 250, 848, 774]
draw.rounded_rectangle(card, radius=96, fill=(255, 255, 255, 26),
                       outline=(255, 255, 255, 70), width=7)

for i, colour in enumerate([(255, 95, 87, 235), (254, 188, 46, 235), (40, 200, 64, 235)]):
    cx = 268 + i * 58
    draw.ellipse([cx - 17, 322 - 17, cx + 17, 322 + 17], fill=colour)

draw.line([(300, 472), (404, 546), (300, 620)], fill=(255, 255, 255, 245), width=40, joint="curve")
for point in [(300, 472), (404, 546), (300, 620)]:
    draw.ellipse([point[0] - 20, point[1] - 20, point[0] + 20, point[1] + 20], fill=(255, 255, 255, 245))

draw.rounded_rectangle([452, 588, 664, 626], radius=19, fill=(255, 255, 255, 240))
draw.rounded_rectangle([300, 668, 566, 700], radius=16, fill=(255, 255, 255, 105))
draw.rounded_rectangle([300, 716, 470, 748], radius=16, fill=(255, 255, 255, 70))

target = "Sources/CCDesk/Assets.xcassets/AppIcon.appiconset/AppIcon-1024.png"
img.save(target, "PNG")
print("wrote", target, img.size)
