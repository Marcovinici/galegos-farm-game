# Equipe de Especialistas — Galego's Farm

Este projeto utiliza skills locais em `.agents/skills/` (combinando especialistas do projeto com as skills do repositório `mattpocock/skills`).

## Roteamento por Atividade
- **Ideias gerais, funcionalidades, roadmap, estrutura e decisões de escopo:** ative `conselheiro-projeto` (com `grill-me` / `to-spec` / `ask-matt`).
- **Aprender Godot 4.8 e GDScript (como funciona, analogias com Python):** ative `professor-godot` (com `teach`).
- **Busca, validação de polycount/VRAM e download de modelos 3D, texturas PBR ou HDRIs:** ative `cacador-assets-3d` (pode ser delegado via `invoke_subagent` com `Role: "3D Asset Hunter"`).
- **Implementação de GDScript, cenas Godot, Terrain3D ou scripts Python (`uv`):** ative `implementador-godot` (junto com `to-spec` / `implement` / `diagnosing-bugs`).
- **Revisão de código, draw calls, VRAM e FPS (meta ≥ 30 FPS @ 1080p):** ative `revisor-performance` (junto com `code-review`).
- **Passagem de contexto entre sessões longas:** ative `handoff`.

Quando o usuário pedir explicitamente por um especialista (ex.: "chame o caçador de modelos", "modo professor", "use o implementador"), leia o `SKILL.md` correspondente antes de agir ou delegue para um subagente com esse papel.
