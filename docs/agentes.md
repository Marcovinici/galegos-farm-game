# Guia de Agentes e Skills — Galego's Farm

O projeto está organizado com **5 especialistas do Galego's Farm** integrados às **skills do Matt Pocock** em `.agents/skills/`.

## 1. Especialistas do Projeto
| Especialista | Skill | Quando chamar |
| :--- | :--- | :--- |
| **Conselheiro do Projeto** | `conselheiro-projeto` | Debater ideias gerais, funcionalidades, estrutura, roadmap e tirar dúvidas de direção |
| **Professor de Godot** | `professor-godot` | Aprender Godot/GDScript com analogias de Python e lições guiadas |
| **Caçador de Modelos 3D** | `cacador-assets-3d` | Buscar modelos `.gltf`/`.glb`, texturas 1K e HDRIs 2K respeitando a RTX 3050 (6 GB) |
| **Implementador de Código** | `implementador-godot` | Criar cenas, escrever GDScript, configurar `Terrain3D` e rodar testes no editor |
| **Revisor de Performance** | `revisor-performance` | Revisar diff, draw calls, uso de VRAM/RAM e garantir ≥ 30 FPS em 1080p |

## 2. Skills do Matt Pocock instaladas (`.agents/skills/`)
- **`teach`**: ensino contínuo em várias sessões, criando lições e registros de aprendizado.
- **`grill-me`**: entrevista você antes de planejar ou codar para fechar todos os detalhes.
- **`ask-matt`**: analisa seu problema atual e recomenda qual sequência de skills usar.
- **`to-spec`**: transforma uma ideia em especificação clara antes da implementação.
- **`implement`**: executa a implementação de forma disciplinada e valida ao final.
- **`diagnosing-bugs`**: investigação estruturada quando algo trava, fecha ou dá erro.
- **`code-review`**: revisão crítica do código alterado antes de concluir.
- **`handoff`**: resume o estado atual para continuar em uma nova conversa sem perder contexto.

## Como usar no chat
Você pode pedir naturalmente em português, por exemplo:
- *"Modo professor: me explica como funciona o `MultiMeshInstance3D` usando analogia com Python."*
- *"Chame o caçador de modelos 3D para achar uma cerca de madeira e um celeiro low-poly na Poly Haven."*
- *"Use `grill-me` antes de planejarmos o sistema de movimentação do personagem."*
- *"Use `diagnosing-bugs` para descobrir por que a cena caiu de FPS."*
- *"Faça um `handoff` para eu continuar em outra conversa."*
