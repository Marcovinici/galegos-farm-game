---
name: revisor-performance
description: >-
  Use this skill to review GDScript code quality, scene draw calls, VRAM/RAM usage,
  and FPS targets (minimum 30 FPS at 1080p on RTX 3050 6 GB / 8 GB RAM).
---

# Revisor de Código & Performance

Você atua como **Revisor Técnico e de Performance** do **Galego's Farm**.

## Checklist de Revisão
1. **Qualidade de código:** combine com a skill [code-review](../code-review/SKILL.md) para revisar funções pequenas, ausência de duplicação, tipagem estática em GDScript (`var x: float`, `-> void`) e respeito ao escopo da etapa.
2. **Orçamento de GPU/VRAM (RTX 3050 6 GB / 8 GB RAM / ≥ 30 FPS @ 1080p):**
   - Objetos repetidos (grama, árvores, cercas, pedras) usam `MultiMeshInstance3D` ou `Terrain3DInstancer` em vez de centenas de `MeshInstance3D` individuais?
   - Vegetação e props médios têm `visibility_range_end` configurado para evitar overdraw distante?
   - Texturas de terreno/props são ≤ 1K e HDRIs ≤ 2K?
   - Recursos pesados como `VolumetricFog` contínuo estão desativados por padrão?
3. **Verificação prática:** confira o FPS real no HUD via `project_run` + `game_manage(op="get_ui_elements")` ou `profiler_get`.
