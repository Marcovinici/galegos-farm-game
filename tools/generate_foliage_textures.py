# /// script
# requires-python = ">=3.11"
# dependencies = [
#   "numpy>=1.26",
#   "pillow>=10.0",
# ]
# ///
"""Gera texturas alpha-cutout realistas para grama, folhas de árvore e casca de tronco."""

from __future__ import annotations

from pathlib import Path
import numpy as np
from PIL import Image, ImageDraw, ImageFilter


def generate_grass_blades(out_path: Path, size: int = 512) -> None:
    img = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    draw = ImageDraw.Draw(img)
    rng = np.random.default_rng(42)

    # Desenha múltiplas lâminas de grama curvadas da base (y=size) para cima
    for _ in range(42):
        base_x = rng.uniform(size * 0.08, size * 0.92)
        height = rng.uniform(size * 0.45, size * 0.92)
        lean = rng.uniform(-size * 0.14, size * 0.14)
        base_w = rng.uniform(6.0, 13.0)

        # Cor verde natural com variação de tom (base mais escura, ponta mais clara/dourada)
        r_base = int(rng.uniform(42, 68))
        g_base = int(rng.uniform(82, 118))
        b_base = int(rng.uniform(22, 42))

        steps = 16
        pts_left = []
        pts_right = []
        for s in range(steps + 1):
            t = s / steps
            y = size - t * height
            x_center = base_x + lean * (t * t)
            half_w = base_w * (1.0 - t) ** 0.75
            pts_left.append((x_center - half_w, y))
            pts_right.append((x_center + half_w, y))

        poly = pts_left + list(reversed(pts_right))
        draw.polygon(poly, fill=(r_base, g_base, b_base, 255))

    # Suaviza levemente e aplica gradiente vertical de iluminação
    arr = np.array(img, dtype=np.float32)
    y_grad = np.linspace(1.22, 0.62, size, dtype=np.float32)[:, None, None]
    arr[:, :, :3] = np.clip(arr[:, :, :3] * y_grad, 0, 255)
    Image.fromarray(arr.astype(np.uint8), "RGBA").save(out_path)


def generate_leaf_cluster(out_path: Path, size: int = 512) -> None:
    img = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    draw = ImageDraw.Draw(img)
    rng = np.random.default_rng(108)

    cx, cy = size * 0.5, size * 0.52
    # Ramos finos internos
    for _ in range(10):
        ang = rng.uniform(0, 2 * np.pi)
        length = rng.uniform(size * 0.18, size * 0.38)
        ex = cx + np.cos(ang) * length
        ey = cy + np.sin(ang) * length
        draw.line([(cx, cy), (ex, ey)], fill=(64, 48, 32, 255), width=4)

    # Dezenas de folhas ovais ao redor do centro formando uma copa densa
    for _ in range(160):
        ang = rng.uniform(0, 2 * np.pi)
        dist = (rng.uniform(0.0, 1.0) ** 0.65) * (size * 0.40)
        lx = cx + np.cos(ang) * dist
        ly = cy + np.sin(ang) * dist
        leaf_len = rng.uniform(22.0, 42.0)
        leaf_wid = leaf_len * rng.uniform(0.42, 0.62)
        leaf_ang = ang + rng.uniform(-0.8, 0.8)

        # Variação realista de verde folha
        shade = rng.uniform(0.72, 1.18)
        r = int(np.clip(48 * shade + rng.uniform(-6, 8), 20, 110))
        g = int(np.clip(92 * shade + rng.uniform(-8, 12), 45, 165))
        b = int(np.clip(32 * shade + rng.uniform(-5, 6), 15, 75))

        # Polígono de folha pontuda
        cos_a, sin_a = np.cos(leaf_ang), np.sin(leaf_ang)
        pts = []
        for u, v in [(-0.5, 0.0), (-0.15, 0.5), (0.2, 0.42), (0.55, 0.0), (0.2, -0.42), (-0.15, -0.5)]:
            px = lx + (u * leaf_len * cos_a - v * leaf_wid * sin_a)
            py = ly + (u * leaf_len * sin_a + v * leaf_wid * cos_a)
            pts.append((px, py))
        draw.polygon(pts, fill=(r, g, b, 255))

    img.save(out_path)


def generate_bark(out_path: Path, size: int = 512) -> None:
    rng = np.random.default_rng(77)
    # Ruído esticado verticalmente para sulcos de casca de árvore
    low_res = rng.uniform(0.0, 1.0, size=(32, 128)).astype(np.float32)
    base = Image.fromarray((low_res * 255).astype(np.uint8), "L").resize((size, size), Image.Resampling.BICUBIC)
    fine = rng.normal(0.0, 14.0, size=(size, size)).astype(np.float32)

    b_arr = np.array(base, dtype=np.float32) + fine
    b_norm = np.clip(b_arr / 255.0, 0.0, 1.0)

    rgb = np.zeros((size, size, 3), dtype=np.uint8)
    rgb[:, :, 0] = np.clip(58 + b_norm * 54, 0, 255).astype(np.uint8)
    rgb[:, :, 1] = np.clip(42 + b_norm * 40, 0, 255).astype(np.uint8)
    rgb[:, :, 2] = np.clip(28 + b_norm * 26, 0, 255).astype(np.uint8)
    Image.fromarray(rgb, "RGB").filter(ImageFilter.SHARPEN).save(out_path)


def main() -> None:
    out_dir = Path("assets/textures/foliage")
    out_dir.mkdir(parents=True, exist_ok=True)
    generate_grass_blades(out_dir / "grass_blades_albedo.png")
    generate_leaf_cluster(out_dir / "leaf_cluster_albedo.png")
    generate_bark(out_dir / "bark_albedo.png")
    print("Texturas de vegetação geradas em:", out_dir)


if __name__ == "__main__":
    main()
