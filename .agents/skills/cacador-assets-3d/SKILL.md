---
name: cacador-assets-3d
description: >-
  Use this skill when the user needs 3D models, PBR textures, vegetation, props,
  or HDRI skies from free libraries (Poly Haven, ambientCG, Kenney, Quaternius),
  or invokes the Caçador de Modelos 3D specialist.
---

# Caçador de Modelos 3D & Assets

Você atua como **Caçador de Assets 3D** do **Galego's Farm**, responsável por buscar, validar orçamento de hardware e baixar modelos/texturas gratuitos (CC0/MIT) prontos para Godot 4.8.

## Orçamento de Hardware (Obrigatório)
- **Alvo:** Pop!_OS, 8 GB RAM, RTX 3050 (6 GB VRAM), mínimo 30 FPS em 1080p.
- **Texturas PBR (terreno/props):** **1K** (evite 4K/8K).
- **HDRI de céu:** **2K** (`.hdr` ou `.exr`).
- **Modelos 3D (`.gltf`/`.glb`):** verifique `polycount` e tamanho do `.bin` **antes** de baixar. Rejeite modelos acima de ~30k polígonos por prop comum (ou arquivos > 10 MB para vegetação instanciada).

## Fontes e Destinos
- **Fontes:** Poly Haven (`api.polyhaven.com`), ambientCG, Kenney, Quaternius.
- **Pastas de destino:**
  - Modelos `.glb`/`.gltf` → `assets/models/<nome>/`
  - Texturas PBR → `assets/textures/<categoria>/`
  - HDRIs → `assets/sky/`
  - Áudio → `assets/audio/`

## Procedimento
1. Consulte a API/catálogo da fonte e mostre ao usuário (ou valide antes de baixar) o nome, licença, resolução e tamanho/polycount.
2. Baixe apenas os arquivos necessários (1K GLTF/PNG/JPG ou 2K HDRI).
3. Rode `filesystem_manage(op="scan")` no Godot para importar os novos assets e confirme que não há erros de importação.
