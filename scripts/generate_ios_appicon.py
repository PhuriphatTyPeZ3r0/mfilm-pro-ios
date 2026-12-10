#!/usr/bin/env python3
"""Generates 2x supersampled (2048 -> 1024px LANCZOS) Apple HIG iOS 26/27 Liquid Glass AppIcon set:
- AppIcon-Default.png  (Machined Anodized Titanium + Multi-Coated Convex Glass Lens + Kodak Amber Dot)
- AppIcon-Dark.png     (Smoked Obsidian Liquid Glass + Luminous Specular Rings + CineStill Halation Dot)
- AppIcon-Tinted.png   (High-Contrast Monochrome Luminance Geometry for iOS 26/27 Tinted & Clear Glass)
"""

import json
import math
from pathlib import Path
from PIL import Image, ImageDraw, ImageFilter

OUT_DIR = Path(__file__).resolve().parent.parent / "MFilmPro" / "Resources" / "Assets.xcassets" / "AppIcon.appiconset"
ROOT_ASSETS = OUT_DIR.parent
SIZE = 1024
SS = 2
W = SIZE * SS
CX = W // 2
CY = W // 2


def lerp_color(c1, c2, t):
    return tuple(int(round(a + (b - a) * t)) for a, b in zip(c1, c2))


def make_radial_bg(inner_rgb, outer_rgb):
    gsize = 256
    g = Image.new("RGB", (gsize, gsize))
    px = g.load()
    gc = gsize / 2.0
    max_r = math.hypot(gc, gc)
    for y in range(gsize):
        for x in range(gsize):
            d = math.hypot(x - gc, y - gc) / max_r
            t = min(1.0, d ** 1.1)
            px[x, y] = lerp_color(inner_rgb, outer_rgb, t)
    return g.resize((W, W), Image.Resampling.BICUBIC)


def draw_knurling_ticks(draw, cx, cy, r_in, r_out, count, color, width):
    for i in range(count):
        a = math.radians(i * (360.0 / count))
        x0 = cx + r_in * math.cos(a)
        y0 = cy + r_in * math.sin(a)
        x1 = cx + r_out * math.cos(a)
        y1 = cy + r_out * math.sin(a)
        draw.line([(x0, y0), (x1, y1)], fill=color, width=width)


def draw_true_overlapping_iris(draw, cx, cy, r_outer, r_inner, n_blades, seam_color, width):
    """Draws authentic tangent-line optical iris blade seams from the inner pupil outward."""
    for i in range(n_blades):
        a = math.radians(i * (360.0 / n_blades) - 12.0)
        # Tangent point on inner aperture circle
        tx = cx + r_inner * math.cos(a)
        ty = cy + r_inner * math.sin(a)
        # Tangent direction vector
        dx = -math.sin(a)
        dy = math.cos(a)
        # Length from tangent point to outer glass circle: sqrt(r_outer^2 - r_inner^2)
        seg_len = math.sqrt(max(r_outer * r_outer - r_inner * r_inner, 1.0))
        ex = tx + dx * seg_len
        ey = ty + dy * seg_len
        draw.line([(tx, ty), (ex, ey)], fill=seam_color, width=width)


def render_variant(mode: str) -> Image.Image:
    if mode == "default":
        bg = make_radial_bg((42, 44, 52), (16, 17, 21)).convert("RGBA")
        outer_bevel = (145, 150, 162, 255)
        barrel_fill = (20, 21, 26, 255)
        tick_color = (102, 108, 120, 210)
        mid_ring_fill = (26, 29, 36, 255)
        mid_ring_edge = (192, 198, 210, 235)
        iris_ring_fill = (18, 21, 28, 255)
        seam_color = (78, 86, 102, 210)
        glass_inner = (16, 30, 58)
        glass_outer = (6, 9, 18)
        pupil_fill = (5, 7, 13, 255)
        pupil_edge = (110, 125, 152, 200)
        coat_1 = (84, 178, 255, 150)   # Optical sapphire multi-coating
        coat_2 = (242, 172, 62, 135)   # Warm Kodak amber counter-glint
        dot_glow = (238, 150, 44, 170)
        dot_core = (246, 184, 66, 255)
        rim_spec = (255, 255, 255, 195)
    elif mode == "dark":
        bg = make_radial_bg((18, 20, 26), (5, 5, 8)).convert("RGBA")
        outer_bevel = (175, 182, 198, 255)
        barrel_fill = (10, 11, 15, 255)
        tick_color = (116, 124, 140, 215)
        mid_ring_fill = (16, 18, 24, 255)
        mid_ring_edge = (224, 230, 244, 245)
        iris_ring_fill = (12, 14, 20, 255)
        seam_color = (94, 106, 128, 220)
        glass_inner = (14, 26, 54)
        glass_outer = (4, 6, 12)
        pupil_fill = (3, 4, 8, 255)
        pupil_edge = (135, 150, 180, 215)
        coat_1 = (98, 194, 255, 165)
        coat_2 = (250, 118, 52, 150)   # CineStill halation counter-glint
        dot_glow = (255, 112, 36, 200)
        dot_core = (255, 192, 76, 255)
        rim_spec = (255, 255, 255, 230)
    else:  # tinted (pure high-contrast monochrome for iOS 26/27 Tinted / Clear Glass)
        bg = make_radial_bg((28, 28, 28), (8, 8, 8)).convert("RGBA")
        outer_bevel = (235, 235, 235, 255)
        barrel_fill = (20, 20, 20, 255)
        tick_color = (168, 168, 168, 215)
        mid_ring_fill = (32, 32, 32, 255)
        mid_ring_edge = (248, 248, 248, 245)
        iris_ring_fill = (28, 28, 28, 255)
        seam_color = (185, 185, 185, 225)
        glass_inner = (64, 64, 64)
        glass_outer = (14, 14, 14)
        pupil_fill = (10, 10, 10, 255)
        pupil_edge = (225, 225, 225, 225)
        coat_1 = (245, 245, 245, 145)
        coat_2 = (210, 210, 210, 115)
        dot_glow = (255, 255, 255, 150)
        dot_core = (255, 255, 255, 255)
        rim_spec = (255, 255, 255, 240)

    draw = ImageDraw.Draw(bg, "RGBA")

    # 1. Outer precision machined titanium lens barrel
    r_barrel = int(W * 0.365)
    draw.ellipse([CX - r_barrel, CY - r_barrel, CX + r_barrel, CY + r_barrel], fill=barrel_fill, outline=outer_bevel, width=int(6.5 * SS))

    # 2. Focus ring knurling ticks
    draw_knurling_ticks(draw, CX, CY, r_barrel - int(22 * SS), r_barrel - int(9 * SS), 72, tick_color, max(2, int(2.2 * SS)))

    # 3. Inner recessed silver aperture ring
    r_mid = int(W * 0.285)
    draw.ellipse([CX - r_mid, CY - r_mid, CX + r_mid, CY + r_mid], fill=mid_ring_fill, outline=mid_ring_edge, width=int(4.5 * SS))

    # 4. Mechanical 7-blade iris ring (clean tangent seams, zero gaps!)
    r_glass = int(W * 0.248)
    r_pupil = int(W * 0.148)
    iris_layer = Image.new("RGBA", (W, W), (0, 0, 0, 0))
    idraw = ImageDraw.Draw(iris_layer, "RGBA")
    idraw.ellipse([CX - r_glass, CY - r_glass, CX + r_glass, CY + r_glass], fill=iris_ring_fill)
    draw_true_overlapping_iris(idraw, CX, CY, r_glass, r_pupil, 7, seam_color, int(3.2 * SS))

    glass_mask = Image.new("L", (W, W), 0)
    ImageDraw.Draw(glass_mask).ellipse([CX - r_glass, CY - r_glass, CX + r_glass, CY + r_glass], fill=255)
    bg.paste(iris_layer, (0, 0), glass_mask)

    # 5. Deep recessed multi-coated convex central optical pupil
    pupil_grad = make_radial_bg(glass_inner, glass_outer).convert("RGBA")
    pupil_mask = Image.new("L", (W, W), 0)
    ImageDraw.Draw(pupil_mask).ellipse([CX - r_pupil, CY - r_pupil, CX + r_pupil, CY + r_pupil], fill=255)
    bg.paste(pupil_grad, (0, 0), pupil_mask)

    draw = ImageDraw.Draw(bg, "RGBA")
    r_core = int(W * 0.088)
    draw.ellipse([CX - r_core, CY - r_core, CX + r_core, CY + r_core], fill=pupil_fill)
    draw.ellipse([CX - r_pupil, CY - r_pupil, CX + r_pupil, CY + r_pupil], outline=pupil_edge, width=int(3.0 * SS))

    # 6. Smooth convex glass multi-coating reflections across the entire optical dome
    glint_layer = Image.new("RGBA", (W, W), (0, 0, 0, 0))
    gd = ImageDraw.Draw(glint_layer, "RGBA")
    # Smooth upper-left sapphire curved dome reflection
    gd.ellipse(
        [CX - int(W * 0.16), CY - int(W * 0.175), CX + int(W * 0.02), CY - int(W * 0.02)],
        fill=coat_1,
    )
    # Soft lower-right warm amber/halation optical bounce
    gd.ellipse(
        [CX + int(W * 0.025), CY + int(W * 0.035), CX + int(W * 0.145), CY + int(W * 0.145)],
        fill=coat_2,
    )
    glint_layer = glint_layer.filter(ImageFilter.GaussianBlur(radius=20 * SS))
    # Add crisp specular pinpoint on top of soft dome reflection
    pin_layer = Image.new("RGBA", (W, W), (0, 0, 0, 0))
    ImageDraw.Draw(pin_layer, "RGBA").ellipse(
        [CX - int(W * 0.095), CY - int(W * 0.105), CX - int(W * 0.055), CY - int(W * 0.065)],
        fill=(255, 255, 255, 225),
    )
    pin_layer = pin_layer.filter(ImageFilter.GaussianBlur(radius=4 * SS))
    glint_combined = Image.alpha_composite(glint_layer, pin_layer)
    bg = Image.alpha_composite(bg, Image.composite(glint_combined, Image.new("RGBA", (W, W), (0, 0, 0, 0)), glass_mask))

    # 7. Directional Liquid Glass top-left specular bevel arcs
    spec_layer = Image.new("RGBA", (W, W), (0, 0, 0, 0))
    sd = ImageDraw.Draw(spec_layer, "RGBA")
    sd.arc([CX - r_barrel, CY - r_barrel, CX + r_barrel, CY + r_barrel], start=205, end=330, fill=rim_spec, width=int(5.5 * SS))
    sd.arc([CX - r_mid, CY - r_mid, CX + r_mid, CY + r_mid], start=210, end=325, fill=rim_spec, width=int(3.8 * SS))
    spec_layer = spec_layer.filter(ImageFilter.GaussianBlur(radius=2.5 * SS))
    bg = Image.alpha_composite(bg, spec_layer)

    # 8. Signature Leica/M-Film glowing Amber index dot tucked safely inside iOS 27 squircle corner
    dot_x = int(CX + W * 0.285)
    dot_y = int(CY - W * 0.285)
    dot_r = int(W * 0.036)
    glow_layer = Image.new("RGBA", (W, W), (0, 0, 0, 0))
    ImageDraw.Draw(glow_layer, "RGBA").ellipse(
        [dot_x - dot_r * 2.1, dot_y - dot_r * 2.1, dot_x + dot_r * 2.1, dot_y + dot_r * 2.1],
        fill=dot_glow,
    )
    glow_layer = glow_layer.filter(ImageFilter.GaussianBlur(radius=16 * SS))
    bg = Image.alpha_composite(bg, glow_layer)

    fdraw = ImageDraw.Draw(bg, "RGBA")
    fdraw.ellipse([dot_x - dot_r, dot_y - dot_r, dot_x + dot_r, dot_y + dot_r], fill=dot_core)
    fdraw.ellipse(
        [dot_x - int(dot_r * 0.42), dot_y - int(dot_r * 0.42), dot_x - int(dot_r * 0.08), dot_y - int(dot_r * 0.08)],
        fill=(255, 255, 255, 230),
    )

    return bg.convert("RGB").resize((SIZE, SIZE), Image.Resampling.LANCZOS)


def main():
    OUT_DIR.mkdir(parents=True, exist_ok=True)
    (ROOT_ASSETS / "Contents.json").write_text(
        json.dumps({"info": {"author": "xcode", "version": 1}}, indent=2) + "\n",
        encoding="utf-8",
    )

    files = {
        "default": "AppIcon-Default.png",
        "dark": "AppIcon-Dark.png",
        "tinted": "AppIcon-Tinted.png",
    }
    for mode, fname in files.items():
        img = render_variant(mode)
        img.save(OUT_DIR / fname, format="PNG", optimize=True)
        print(f"Generated {OUT_DIR / fname} ({img.size[0]}x{img.size[1]})")

    contents = {
        "images": [
            {
                "filename": "AppIcon-Default.png",
                "idiom": "universal",
                "platform": "ios",
                "size": "1024x1024",
            },
            {
                "appearances": [{"appearance": "luminosity", "value": "dark"}],
                "filename": "AppIcon-Dark.png",
                "idiom": "universal",
                "platform": "ios",
                "size": "1024x1024",
            },
            {
                "appearances": [{"appearance": "luminosity", "value": "tinted"}],
                "filename": "AppIcon-Tinted.png",
                "idiom": "universal",
                "platform": "ios",
                "size": "1024x1024",
            },
        ],
        "info": {"author": "xcode", "version": 1},
    }
    (OUT_DIR / "Contents.json").write_text(json.dumps(contents, indent=2) + "\n", encoding="utf-8")


if __name__ == "__main__":
    main()
