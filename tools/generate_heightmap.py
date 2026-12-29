# /// script
# requires-python = ">=3.11"
# dependencies = [
#   "numpy>=1.26",
# ]
# ///
"""Gera um heightmap 16-bit (.r16) de 512x512 para o Terrain3D (Galego's Farm).

Formato: raw unsigned 16-bit little-endian (.r16), compatível com
Terrain3DUtil.load_image(..., r16_range, r16_size).
"""

from __future__ import annotations

import argparse
from pathlib import Path
import numpy as np


def _smoothstep(edge0: float, edge1: float, x: np.ndarray) -> np.ndarray:
    t = np.clip((x - edge0) / (edge1 - edge0), 0.0, 1.0)
    return t * t * (3.0 - 2.0 * t)


def _value_noise_2d(
    shape: tuple[int, int],
    grid_res: int,
    rng: np.random.Generator,
) -> np.ndarray:
    """Ruído 2D suave por interpolação bicúbica/quintic em grade regular."""
    h, w = shape
    grid = rng.uniform(0.0, 1.0, size=(grid_res + 1, grid_res + 1))

    y = np.linspace(0.0, grid_res, h, endpoint=False)
    x = np.linspace(0.0, grid_res, w, endpoint=False)
    yi, xi = np.meshgrid(y, x, indexing="ij")

    y0 = np.floor(yi).astype(np.int32)
    x0 = np.floor(xi).astype(np.int32)
    ty = yi - y0
    tx = xi - x0

    # Curva quintic (6t^5 - 15t^4 + 10t^3) para evitar artefatos na grade
    uy = ty * ty * ty * (ty * (ty * 6.0 - 15.0) + 10.0)
    ux = tx * tx * tx * (tx * (tx * 6.0 - 15.0) + 10.0)

    v00 = grid[y0, x0]
    v10 = grid[y0, x0 + 1]
    v01 = grid[y0 + 1, x0]
    v11 = grid[y0 + 1, x0 + 1]

    nx0 = v00 * (1.0 - ux) + v10 * ux
    nx1 = v01 * (1.0 - ux) + v11 * ux
    return nx0 * (1.0 - uy) + nx1 * uy


def _fbm(
    shape: tuple[int, int],
    base_res: int,
    octaves: int,
    lacunarity: float,
    gain: float,
    rng: np.random.Generator,
) -> np.ndarray:
    total = np.zeros(shape, dtype=np.float64)
    amplitude = 1.0
    norm = 0.0
    res = base_res
    for _ in range(octaves):
        total += amplitude * _value_noise_2d(shape, res, rng)
        norm += amplitude
        amplitude *= gain
        res = max(2, int(round(res * lacunarity)))
    return total / norm


def _ridged_fbm(
    shape: tuple[int, int],
    base_res: int,
    octaves: int,
    rng: np.random.Generator,
) -> np.ndarray:
    total = np.zeros(shape, dtype=np.float64)
    amplitude = 1.0
    norm = 0.0
    res = base_res
    for _ in range(octaves):
        n = _value_noise_2d(shape, res, rng) * 2.0 - 1.0
        ridge = 1.0 - np.abs(n)
        total += amplitude * (ridge * ridge)
        norm += amplitude
        amplitude *= 0.5
        res *= 2
    return total / norm


def _apply_dirt_road(
    height_m: np.ndarray,
    xx_m: np.ndarray,
    zz_m: np.ndarray,
    x_center: float,
    z_start: float,
    z_end: float,
    h_start: float,
    h_end: float,
    half_w: float,
    blend_w: float,
) -> np.ndarray:
    t = np.clip((zz_m - z_start) / (z_end - z_start), 0.0, 1.0)
    target_h = h_start * (1.0 - t) + h_end * t
    in_z = (zz_m >= z_start - 2.0) & (zz_m <= z_end + 1.5)
    x_dist = np.abs(xx_m - x_center)
    mask = np.where(in_z, 1.0 - _smoothstep(half_w, blend_w, x_dist), 0.0)
    end_fade = _smoothstep(z_start - 4.0, z_start + 2.0, zz_m) * (
        1.0 - _smoothstep(z_end - 2.0, z_end + 2.0, zz_m)
    )
    mask = mask * end_fade
    return height_m * (1.0 - mask) + target_h * mask


def generate_heightmap(
    size: int,
    seed: int,
    min_height: float,
    max_height: float,
    valley_height: float,
    hill_height: float,
    mountain_height: float,
) -> np.ndarray:
    rng = np.random.default_rng(seed)
    shape = (size, size)

    # Coordenadas em metros [-half, +half] e normalizadas [-1, 1] com centro em (0, 0)
    half_size = size * 0.5
    coords_m = np.linspace(-half_size, half_size, size, dtype=np.float64)
    zz_m, xx_m = np.meshgrid(coords_m, coords_m, indexing="ij")
    xx = xx_m / half_size
    zz = zz_m / half_size
    radius = np.sqrt(xx * xx + zz * zz)

    # Distorção orgânica da distância radial para o vale não parecer um círculo perfeito
    warp = (_fbm(shape, base_res=4, octaves=3, lacunarity=2.0, gain=0.5, rng=rng) - 0.5) * 0.22
    r_warped = np.clip(radius + warp, 0.0, 1.5)

    # Máscaras de transição: vale central -> colinas suaves -> montanhas nas bordas
    hill_mask = _smoothstep(0.34, 0.62, r_warped)
    mountain_mask = _smoothstep(0.64, 0.98, r_warped)

    # Micro-ondulação suave no vale central
    valley_noise = (_fbm(shape, base_res=6, octaves=3, lacunarity=2.0, gain=0.45, rng=rng) - 0.5) * 1.4
    # Colinas suaves ao redor
    hills_noise = _fbm(shape, base_res=5, octaves=4, lacunarity=2.0, gain=0.5, rng=rng)
    # Montanhas mais íngremes nas bordas/fundo
    mountains_noise = _ridged_fbm(shape, base_res=6, octaves=5, rng=rng)

    # Leve abertura frontal (+Z) e montanhas mais imponentes ao fundo (-Z)
    back_bias = _smoothstep(-0.2, 0.9, -zz) * 0.25 + 0.85

    height_m = valley_height + valley_noise
    height_m += hill_mask * (hills_noise * hill_height)
    height_m += mountain_mask * (mountains_noise * mountain_height * back_bias)

    # 1. Platô da Galego's Farm em (-53, -156) a 16.8 m (ampliado para sede 20x22 + churrasqueira + piscina)
    farm_dist = np.sqrt((xx_m + 53.0) ** 2 + (zz_m + 156.0) ** 2)
    farm_mask = 1.0 - _smoothstep(33.0, 46.0, farm_dist)
    height_m = height_m * (1.0 - farm_mask) + 16.8 * farm_mask

    # 1b. Escavação real da piscina em (-69.5, -143.0) (local -16.5, +13.0 na GalegosFarm)
    # Fundo do terreno rebaixado a 14.55 m (~2.25 m abaixo do platô) para eliminar colisão do Terrain3D na água
    pool_ex = np.maximum(np.abs(xx_m - (-69.5)) - 3.6, 0.0)
    pool_ez = np.maximum(np.abs(zz_m - (-143.0)) - 2.6, 0.0)
    pool_dist = np.sqrt(pool_ex * pool_ex + pool_ez * pool_ez)
    pool_mask = 1.0 - _smoothstep(0.0, 1.3, pool_dist)
    height_m = height_m * (1.0 - pool_mask) + 14.55 * pool_mask

    # 2. Traçado da Rodovia: faixa plana cortando o mapa
    road_z = -16.0 + 10.0 * np.sin(xx_m * 0.015)
    road_dist = np.abs(zz_m - road_z)
    road_mask = 1.0 - _smoothstep(5.5, 13.5, road_dist)
    height_m = height_m * (1.0 - road_mask) + 6.0 * road_mask

    # 3. Estradas de terra: da Galego's Farm (-53, -131.5 -> -23.14) e da Casa Próxima 1 (38, -106 -> -10.6)
    height_m = _apply_dirt_road(
        height_m, xx_m, zz_m, -53.0, -131.5, -23.14, 16.8, 6.0, 4.0, 9.5
    )
    height_m = _apply_dirt_road(
        height_m, xx_m, zz_m, 38.0, -106.0, -10.60, 11.4, 6.0, 3.0, 7.5
    )

    # 4. Platôs da vizinhança próxima (Capela e 2 casas próximas) e 4 casas distantes
    building_pads = [
        (20.0, -142.0, 11.4, 15.0, 23.0),  # Capela (~11x16 m)
        (38.0, -118.0, 11.4, 14.0, 22.0),  # Casa próxima 1 (~12x13 m)
        (52.0, -42.0, 6.5, 14.0, 22.0),    # Casa próxima 2 (~12x13 m)
        (135.0, 130.0, 11.5, 12.0, 20.0),  # Casa distante 1
        (-140.0, 125.0, 11.5, 12.0, 20.0), # Casa distante 2
        (140.0, -125.0, 14.0, 12.0, 20.0), # Casa distante 3
        (-155.0, 15.0, 9.0, 12.0, 20.0),   # Casa distante 4
    ]
    for bx, bz, bh, r_inner, r_outer in building_pads:
        b_dist = np.sqrt((xx_m - bx) ** 2 + (zz_m - bz) ** 2)
        b_mask = 1.0 - _smoothstep(r_inner, r_outer, b_dist)
        height_m = height_m * (1.0 - b_mask) + bh * b_mask

    # 5. Leito do Rio: canal sinuoso cortando o mapa ao sul (nível da água em 3.2 m)
    river_z = 68.0 + 18.0 * np.sin(xx_m * 0.022 + 0.6)
    river_dist = np.abs(zz_m - river_z)
    river_mask = 1.0 - _smoothstep(8.0, 22.0, river_dist)
    river_bed_height = 0.8
    height_m = height_m * (1.0 - river_mask) + river_bed_height * river_mask

    height_m = np.clip(height_m, min_height, max_height)
    return height_m


def save_r16(height_m: np.ndarray, output_path: Path, min_height: float, max_height: float) -> None:
    output_path.parent.mkdir(parents=True, exist_ok=True)
    span = max(max_height - min_height, 1e-6)
    norm = np.clip((height_m - min_height) / span, 0.0, 1.0)
    u16 = np.round(norm * 65535.0).astype("<u2")
    output_path.write_bytes(u16.tobytes())


def main() -> None:
    parser = argparse.ArgumentParser(description="Gera heightmap 16-bit (.r16) para o Terrain3D.")
    parser.add_argument("--seed", type=int, default=42, help="Semente aleatória (padrão: 42)")
    parser.add_argument("--size", type=int, default=512, help="Tamanho em pixels/metros (padrão: 512)")
    parser.add_argument("--min-height", type=float, default=0.0, help="Altura mínima do range R16 (m)")
    parser.add_argument("--max-height", type=float, default=90.0, help="Altura máxima do range R16 (m)")
    parser.add_argument("--valley-height", type=float, default=6.2, help="Altura base do vale central (m)")
    parser.add_argument("--hill-height", type=float, default=20.0, help="Altura adicional das colinas (m)")
    parser.add_argument("--mountain-height", type=float, default=75.0, help="Altura adicional das montanhas (m)")
    parser.add_argument(
        "--output",
        type=Path,
        default=Path("terrain/heightmap_512.r16"),
        help="Arquivo .r16 de saída (padrão: terrain/heightmap_512.r16)",
    )
    args = parser.parse_args()

    height_m = generate_heightmap(
        size=args.size,
        seed=args.seed,
        min_height=args.min_height,
        max_height=args.max_height,
        valley_height=args.valley_height,
        hill_height=args.hill_height,
        mountain_height=args.mountain_height,
    )
    save_r16(height_m, args.output, args.min_height, args.max_height)
    print(
        f"Heightmap gerado: {args.output} ({args.size}x{args.size}, uint16 LE)\n"
        f"  r16_range: ({args.min_height}, {args.max_height})\n"
        f"  min/max reais: {height_m.min():.2f} m / {height_m.max():.2f} m"
    )


if __name__ == "__main__":
    main()
