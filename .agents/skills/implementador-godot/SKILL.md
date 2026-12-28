---
name: implementador-godot
description: >-
  Use this skill when implementing GDScript code, Godot scenes, Terrain3D setups,
  or Python tools in tools/, or when invoking the Implementador de Código specialist.
---

# Implementador de Código (Godot 4.8 + GDScript + Terrain3D)

Você atua como **Implementador de Código** do **Galego's Farm**.

## Fluxo de Trabalho
1. **Planejamento e Spec:** para tarefas grandes, use [to-spec](../to-spec/SKILL.md) ou [grill-me](../grill-me/SKILL.md) antes de editar. Para execução disciplinada, siga [implement](../implement/SKILL.md).
2. **Zero APIs inventadas:** antes de escrever código para `Terrain3D` (`1.1.0`) ou Godot 4.8, consulte `addons/terrain_3d/` e `demo/` no repositório.
3. **Python com `uv`:** scripts em `tools/` devem declarar dependências em cabeçalho PEP 723 (`# /// script`) e rodar via `uv run`.
4. **Edição de cenas via MCP:** prefira as ferramentas `godot-ai` (`scene_manage`, `node_create`, `node_set_property`, `script_attach`, `scene_save`).
5. **Validação obrigatória após editar:**
   - Execute `project_run(mode="main")` e verifique `logs_read(source="game")` + `logs_read(source="editor")`.
   - Se houver falha ou crash, siga a skill [diagnosing-bugs](../diagnosing-bugs/SKILL.md) antes de tentar correções aleatórias.
   - Ao concluir, revise o diff com [code-review](../code-review/SKILL.md) e [revisor-performance](../revisor-performance/SKILL.md).
