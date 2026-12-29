# /// script
# requires-python = ">=3.11"
# dependencies = []
# ///
"""Automatiza a exportação Web (nothreads) no Godot 4.8 e o deploy na branch gh-pages.

Uso:
    uv run tools/deploy_web.py
    uv run tools/deploy_web.py --godot /caminho/para/Godot_v4.8-stable_linux.x86_64
    uv run tools/deploy_web.py --export-only
"""

from __future__ import annotations

import argparse
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile


ROOT = Path(__file__).resolve().parent.parent
BUILD_WEB = ROOT / "build" / "web"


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


def export_web(godot_bin: Path) -> None:
    BUILD_WEB.mkdir(parents=True, exist_ok=True)
    (ROOT / "build" / ".gdignore").touch(exist_ok=True)

    # Limpa build anterior para não subir sobras antigas
    for item in BUILD_WEB.iterdir():
        if item.is_dir():
            shutil.rmtree(item)
        else:
            item.unlink()

    run([
        str(godot_bin),
        "--headless",
        "--path",
        str(ROOT),
        "--export-release",
        "Web",
        str(BUILD_WEB / "index.html"),
    ])

    for stray_import in BUILD_WEB.glob("*.import"):
        stray_import.unlink()

    if not (BUILD_WEB / "index.html").is_file():
        raise RuntimeError("Exportação concluída sem gerar build/web/index.html")


def push_gh_pages(branch: str, remote: str, message: str) -> None:
    with tempfile.TemporaryDirectory(prefix="galegos-gh-pages-") as tmp_dir:
        wt_path = Path(tmp_dir) / "site"
        branch_exists = subprocess.run(
            ["git", "show-ref", "--verify", "--quiet", f"refs/heads/{branch}"],
            cwd=ROOT,
        ).returncode == 0

        try:
            if branch_exists:
                run(["git", "worktree", "add", "-f", str(wt_path), branch])
                for existing in wt_path.iterdir():
                    if existing.name == ".git":
                        continue
                    if existing.is_dir():
                        shutil.rmtree(existing)
                    else:
                        existing.unlink()
            else:
                run(["git", "worktree", "add", "--orphan", "-b", branch, str(wt_path)])

            for src in BUILD_WEB.iterdir():
                dst = wt_path / src.name
                if src.is_dir():
                    shutil.copytree(src, dst)
                else:
                    shutil.copy2(src, dst)

            run(["git", "add", "-A"], cwd=wt_path)
            status = subprocess.run(
                ["git", "status", "--porcelain"],
                cwd=wt_path,
                capture_output=True,
                text=True,
                check=True,
            ).stdout.strip()
            if not status:
                print("Nenhuma alteração no build Web; nada para enviar.")
                return

            run(["git", "commit", "-m", message], cwd=wt_path)
            run(["git", "push", "-f", remote, branch], cwd=wt_path)
        finally:
            subprocess.run(
                ["git", "worktree", "remove", "--force", str(wt_path)],
                cwd=ROOT,
                stdout=subprocess.DEVNULL,
                stderr=subprocess.DEVNULL,
            )


def main() -> int:
    parser = argparse.ArgumentParser(description="Exporta Web (Release) e publica no GitHub Pages.")
    parser.add_argument("--godot", help="Caminho para o executável do Godot 4.8")
    parser.add_argument("--branch", default="gh-pages", help="Branch de deploy (padrão: gh-pages)")
    parser.add_argument("--remote", default="origin", help="Remote Git (padrão: origin)")
    parser.add_argument("--message", default="Deploy Web build", help="Mensagem de commit")
    parser.add_argument("--export-only", action="store_true", help="Apenas exporta para build/web sem fazer push")
    args = parser.parse_args()

    godot_bin = find_godot_binary(args.godot)
    if godot_bin is None:
        print(
            "Erro: executável do Godot não encontrado automaticamente.\n"
            "Passe o caminho com: uv run tools/deploy_web.py --godot /caminho/para/Godot_v4.8",
            file=sys.stderr,
        )
        return 1

    print(f"Usando Godot: {godot_bin}")
    export_web(godot_bin)
    if not args.export_only:
        push_gh_pages(args.branch, args.remote, args.message)
        print("Deploy concluído!")
    else:
        print(f"Exportação concluída em: {BUILD_WEB}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
