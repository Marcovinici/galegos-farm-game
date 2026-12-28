# AGENTS.md — Galego's Farm

## Visão Geral
- **Projeto:** Galego's Farm
- **Engine:** Godot 4.8 (Forward+)
- **Linguagem de gameplay/editor:** GDScript
- **Terreno:** Plugin `Terrain3D` (`1.1.0`) em `addons/terrain_3d/`
- **Ferramentas offline:** Python gerenciado via `uv` em `tools/`

## Hardware-Alvo e Performance
- **Sistema:** Pop!_OS (Linux)
- **RAM / VRAM:** 8 GB RAM, RTX 3050 (6 GB VRAM)
- **Meta:** mínimo de 30 FPS em 1080p.
- Evite recursos pesados desnecessários (ex.: Volumetric Fog contínuo, texturas 4K no terreno). Prefira texturas 1K para terreno/props e 2K para HDRI do céu.

## Estrutura de Pastas
- `scenes/` — Cenas `.tscn` do projeto (cena principal: `res://scenes/main.tscn`)
- `scripts/` — Scripts GDScript
- `assets/textures/` — Texturas PBR (albedo, normal, roughness/height)
- `assets/models/` — Modelos 3D (`.glb`, `.gltf`)
- `assets/sky/` — HDRIs (`.exr`, `.hdr`) para o `PanoramaSkyMaterial`
- `assets/audio/` — Efeitos sonoros e músicas
- `terrain/` — Dados binários/regiões persistidos do `Terrain3D`
- `tools/` — Scripts Python (executados com `uv run`)
- `docs/` — Documentação e notas de design

## Regras para Agentes e Colaboradores
1. **Respeite o escopo da etapa atual:** não crie sistemas futuros (personagem jogável, NPCs, inventário, plantio) antes de serem solicitados.
2. **Não invente APIs:** ao usar `Terrain3D` ou Godot 4.8, consulte os arquivos reais em `addons/terrain_3d/` e `demo/` antes de escrever código.
3. **Python sempre com `uv`:** scripts em `tools/` devem declarar suas dependências (PEP 723 `# /// script` ou `pyproject.toml`) e rodar via `uv run`.
4. **Cuidado com versionamento:** não commite `.godot/`, `.venv/`, `__pycache__/` nem caches locais.
