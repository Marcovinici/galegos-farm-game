# /// script
# requires-python = ">=3.11"
# dependencies = []
# ///
"""Automatiza exports locais multiplataforma do Galego's Farm (Godot 4.8) e empacota em dist/.

Uso:
    uv run tools/export_all.py
    uv run tools/export_all.py --targets linux windows
    uv run tools/export_all.py --targets web --no-package
    uv run tools/export_all.py --godot /caminho/para/Godot_v4.8-stable_linux.x86_64

Observação:
    - Por padrão exporta `linux`, `windows` e `web` (mantendo `tools/deploy_web.py` intacto
      para o deploy da branch `gh-pages`).
    - O alvo `android` também é suportado via `--targets android` caso OpenJDK 17 e
      Android SDK estejam configurados localmente; sem eles, use o GitHub Actions
      (`.github/workflows/release.yml`).
"""

from __future__ import annotations

import argparse
from dataclasses import dataclass
import os
from pathlib import Path
import shutil
import stat
import subprocess
import sys
import tarfile
import zipfile


ROOT = Path(__file__).resolve().parent.parent
BUILD_DIR = ROOT / "build"
DIST_DIR = ROOT / "dist"


@dataclass(frozen=True)
class ExportTarget:
    key: str
    preset_name: str
    build_subdir: str
    output_filename: str
    required_files: tuple[str, ...]
    package_format: str | None  # "tar.gz", "zip", "copy", ou None
    package_name: str | None
    archive_root_dir: str | None = None


TARGETS: dict[str, ExportTarget] = {
    "linux": ExportTarget(
        key="linux",
        preset_name="Linux",
        build_subdir="linux",
        output_filename="galegos_farm.x86_64",
        required_files=(
            "galegos_farm.x86_64",
            "galegos_farm.pck",
            "libterrain.linux.release.x86_64.so",
            "libwebrtc_native.linux.template_release.x86_64.so",
        ),
        package_format="tar.gz",
        package_name="galegos-farm-linux-x86_64.tar.gz",
        archive_root_dir="galegos-farm-linux",
    ),
    "windows": ExportTarget(
        key="windows",
        preset_name="Windows Desktop",
        build_subdir="windows",
        output_filename="galegos_farm.exe",
        required_files=(
            "galegos_farm.exe",
            "galegos_farm.pck",
            "libterrain.windows.release.x86_64.dll",
            "libwebrtc_native.windows.template_release.x86_64.dll",
        ),
        package_format="zip",
        package_name="galegos-farm-windows-x86_64.zip",
        archive_root_dir="galegos-farm-windows",
    ),
    "web": ExportTarget(
        key="web",
        preset_name="Web",
        build_subdir="web",
        output_filename="index.html",
        required_files=(
            "index.html",
            "index.pck",
            "libterrain.web.release.wasm32.nothreads.wasm",
        ),
        package_format=None,
        package_name=None,
    ),
    "android": ExportTarget(
        key="android",
        preset_name="Android",
        build_subdir="android",
        output_filename="galegos_farm.apk",
        required_files=("galegos_farm.apk",),
        package_format="copy",
        package_name="galegos-farm-android-arm64.apk",
    ),
}


def find_godot_binary(explicit_path: str | None) -> Path | None:
    if explicit_path:
        p = Path(explicit_path).expanduser()
        return p if p.is_file() else None

    env_bin = os.environ.get("GODOT_BIN")
    if env_bin:
        p = Path(env_bin).expanduser()
        if p.is_file():
            return p

    for cmd in ("godot4", "godot"):
        found = shutil.which(cmd)
        if found:
            return Path(found)

    search_dirs = [
        Path.home() / "Programas",
        Path.home() / ".local" / "bin",
        Path.home() / ".local" / "opt",
        Path.home() / "Applications",
        Path.home() / "Downloads",
        Path.home() / "Desktop",
        Path.home() / "Documents",
        Path.home() / "Documentos",
        Path("/opt"),
        Path("/usr/local/bin"),
        Path("/usr/bin"),
    ]
    for directory in search_dirs:
        if not directory.is_dir():
            continue
        for candidate in sorted(directory.rglob("*"), reverse=True):
            if (
                candidate.is_file()
                and os.access(candidate, os.X_OK)
                and "godot" in candidate.name.lower()
                and not candidate.name.endswith((".desktop", ".png", ".svg", ".tpz", ".zip"))
            ):
                return candidate
    return None


def run(cmd: list[str], cwd: Path = ROOT) -> None:
    print(f"$ {' '.join(cmd)}")
    subprocess.run(cmd, cwd=cwd, check=True)


def clean_dir(path: Path) -> None:
    path.mkdir(parents=True, exist_ok=True)
    for item in path.iterdir():
        if item.is_dir():
            shutil.rmtree(item)
        else:
            item.unlink()


def export_target(godot_bin: Path, target: ExportTarget, keep_build: bool) -> Path:
    out_dir = BUILD_DIR / target.build_subdir
    if keep_build:
        out_dir.mkdir(parents=True, exist_ok=True)
    else:
        clean_dir(out_dir)

    if target.key == "android":
        if not os.environ.get("ANDROID_HOME") and not os.environ.get("ANDROID_SDK_ROOT"):
            print(
                "Aviso: ANDROID_HOME/ANDROID_SDK_ROOT não está definido no ambiente.\n"
                "Se o export Android falhar localmente, gere o .apk via GitHub Actions "
                "(.github/workflows/release.yml).",
                file=sys.stderr,
            )

    out_file = out_dir / target.output_filename
    run([
        str(godot_bin),
        "--headless",
        "--path",
        str(ROOT),
        "--export-release",
        target.preset_name,
        str(out_file),
    ])

    for stray_import in out_dir.glob("*.import"):
        stray_import.unlink()

    if target.key == "linux" and out_file.is_file():
        current_mode = out_file.stat().st_mode
        out_file.chmod(current_mode | stat.S_IXUSR | stat.S_IXGRP | stat.S_IXOTH)

    missing = [name for name in target.required_files if not (out_dir / name).is_file()]
    if missing:
        raise RuntimeError(
            f"Exportação '{target.preset_name}' terminou sem arquivos esperados em {out_dir}: "
            + ", ".join(missing)
        )

    return out_dir


def package_target(target: ExportTarget, build_subdir: Path) -> Path | None:
    if not target.package_format or not target.package_name:
        return None

    DIST_DIR.mkdir(parents=True, exist_ok=True)
    dest = DIST_DIR / target.package_name

    if target.package_format == "tar.gz":
        assert target.archive_root_dir is not None
        with tarfile.open(dest, "w:gz") as tar:
            for item in sorted(build_subdir.rglob("*")):
                rel = item.relative_to(build_subdir)
                arcname = str(Path(target.archive_root_dir) / rel)
                tar.add(item, arcname=arcname, recursive=False)
        return dest

    if target.package_format == "zip":
        assert target.archive_root_dir is not None
        with zipfile.ZipFile(dest, "w", compression=zipfile.ZIP_DEFLATED) as zf:
            for item in sorted(build_subdir.rglob("*")):
                if item.is_dir():
                    continue
                rel = item.relative_to(build_subdir)
                arcname = str(Path(target.archive_root_dir) / rel)
                zf.write(item, arcname=arcname)
        return dest

    if target.package_format == "copy":
        shutil.copy2(build_subdir / target.output_filename, dest)
        return dest

    raise ValueError(f"Formato de empacotamento desconhecido: {target.package_format}")


def format_size(path: Path) -> str:
    size_mb = path.stat().st_size / (1024 * 1024)
    return f"{size_mb:.1f} MB"


def main() -> int:
    parser = argparse.ArgumentParser(
        description="Exporta presets do Galego's Farm (Godot 4.8) e empacota em dist/."
    )
    parser.add_argument(
        "--targets",
        nargs="+",
        choices=list(TARGETS.keys()),
        default=["linux", "windows", "web"],
        help="Alvos a exportar (padrão: linux windows web).",
    )
    parser.add_argument("--godot", help="Caminho para o executável do Godot 4.8.")
    parser.add_argument(
        "--no-package",
        action="store_true",
        help="Apenas exporta para build/ sem gerar pacotes .tar.gz/.zip em dist/.",
    )
    parser.add_argument(
        "--keep-build",
        action="store_true",
        help="Não limpa build/<alvo>/ antes de exportar.",
    )
    args = parser.parse_args()

    godot_bin = find_godot_binary(args.godot)
    if godot_bin is None:
        print(
            "Erro: executável do Godot não encontrado automaticamente.\n"
            "Passe o caminho com: uv run tools/export_all.py --godot /caminho/para/Godot_v4.8",
            file=sys.stderr,
        )
        return 1

    BUILD_DIR.mkdir(parents=True, exist_ok=True)
    (BUILD_DIR / ".gdignore").touch(exist_ok=True)

    print(f"Usando Godot: {godot_bin}")
    produced_packages: list[Path] = []

    for key in args.targets:
        target = TARGETS[key]
        print(f"\n=== Exportando {target.preset_name} ({target.key}) ===")
        out_dir = export_target(godot_bin, target, keep_build=args.keep_build)
        print(f"OK -> {out_dir}")
        if not args.no_package:
            pkg = package_target(target, out_dir)
            if pkg is not None:
                produced_packages.append(pkg)
                print(f"Pacote -> {pkg} ({format_size(pkg)})")

    print("\n=== Concluído ===")
    if produced_packages:
        print("Pacotes gerados em dist/:")
        for pkg in produced_packages:
            print(f"  - {pkg.name} ({format_size(pkg)})")
    if "web" in args.targets:
        print("Dica: para publicar build/web no GitHub Pages, rode: uv run tools/deploy_web.py")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
