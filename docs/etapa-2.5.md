# Etapa 2.5 — Refinamento Visual, Iluminação e Correções (Especificação Detalhada)

## Objetivo
Elevar o nível visual, corrigir os bugs de sombra/geometria e dar escala confortável às construções antes de avançar para o Multiplayer (Etapa 3), mantendo boa performance em **`GL Compatibility` (WebGL2)** para **desktop e mobile**.

---

## Ordem de Execução Recomendada
1. **Passo A (`cacador-assets-3d`):** Baixar os novos assets listados na Seção 5 (árvores realistas leves, móveis internos e textura PBR de asfalto 1K).
2. **Passo B (`implementador-godot` — Gemini 4 Neon High):** Aplicar as correções de iluminação/sombras, reconstruir os tamanhos reais das casas, adensar árvores e montar a malha/sinalização da rodovia.

---

## 1. Iluminação, Céu e Sombras Adaptativas (`main.tscn` + `environment_sky_loader.gd`)
- **Clima definido — Dia Claro Ensolarado:**
  - Alinhar `DirectionalLight3D` (cor solar branca/levemente morna, energia e direção coerentes com o sol do HDRI), `ambient_light` e `fog` (neblina de distância sutil azulada/clara) ao HDRI diurno `res://assets/sky/kloofendal_48d_partly_cloudy_puresky_2k.hdr`.
  - Eliminar os tons de pôr do sol alaranjado herdados no `main.tscn` que conflitam com o céu diurno.
  - Revisar `tonemap_mode` (`ACES` ou `Filmic`) e exposição no `WorldEnvironment`.
- **Sombras Calibradas e Qualidade Adaptativa (Desktop vs. Mobile):**
  - Calibrar `shadow_bias`, `shadow_normal_bias`, `directional_shadow_mode` e `directional_shadow_max_distance` especificamente para `GL Compatibility` (WebGL2), eliminando sombras desconectadas (*peter-panning*), piscando ou cortadas.
  - Criar ajuste automático em runtime (detectando mobile/web mobile via `OS.has_feature("mobile")`, `OS.has_feature("web_android")`, `OS.has_feature("web_ios")` ou `DisplayServer.is_touchscreen_available()`):
    - **Desktop:** maior distância de sombra, maior alcance de visibilidade da vegetação e densidade completa.
    - **Mobile:** distância de sombra reduzida, desativar sombras em props menores/folhagem e reduzir alcance de visibilidade para proteger FPS e RAM/VRAM.

---

## 2. Construções — Dobrar Tamanho Real, Corrigir Brecha e Mobiliar
- **Regra obrigatória — Tamanho real na geometria (NÃO usar `scale` no nó raiz):**
  - Reconstruir/ampliar as dimensões reais das paredes, pisos, telhados, vãos de portas/janelas e pé-direito, sem escalar o nó pai (preservando proporção de móveis e UV tiling das texturas).
- **`galegos_farm.tscn` (Sede Principal — dobrar tamanho para ~20×22 m):**
  - **Corrigir a brecha na parede** existente na construção principal.
  - Ampliar para **múltiplos cômodos grandes** (ex.: sala ampla, cozinha, quartos, banheiro/corredor) com pé-direito confortável (~3.5–3.8 m), alpendre espaçoso, piscina e área de churrasqueira proporcionais.
  - **Mobiliar os cômodos** usando os props existentes + novos móveis baixados (sofá, camas, fogão, mesa/cadeiras, armários/balcões, barris, vasos).
- **`capela.tscn` e `casa_interior.tscn` (2 casas próximas):**
  - Ampliar o tamanho real proporcionalmente (ex.: capela ~11×16 m com pé-direito alto; casas próximas ~12×13 m com divisória interna simples) e mobiliar com bancos, altar/cruz na capela e camas/mesas/cadeiras/sofá nas casas próximas.
  - Manter `casa_interior_distante.tscn` leve para as 4 casas distantes (ajustando apenas a proporção externa se necessário para não destoar).

---

## 3. Árvores e Mata Ciliar (`terrain_bootstrap.gd`)
- **Modelos 3D leves:** Substituir/complementar a árvore procedural atual por **2–3 modelos 3D realistas leves** (`.glb`/`.gltf` com poucos triângulos e texturas ≤ 1K) baixados via `cacador-assets-3d`.
- **Alta densidade nas margens do rio:**
  - Instanciar via **`MultiMeshInstance3D`** (ou instancer do `Terrain3D`) com **alta densidade ao longo das duas margens do rio** (`_river_center_z(wx)`), formando mata ciliar visível, além de bosques espalhados pelo mapa `512×512` (respeitando as zonas limpas da sede, estradinha, rodovia e casas).
  - Aplicar `visibility_range_end` adaptativo (maior no desktop, menor no mobile) e evitar colisão pesada em todas as folhas (colisão simples apenas no tronco ou nas árvores próximas, se necessário).

---

## 4. Rodovia — Malha 3D Dedicada e Sinalização
- **Malha 3D de asfalto seguindo a curva da rodovia:**
  - Gerar uma malha 3D dedicada (ex.: via `SurfaceTool` / strip segmentado acompanhando `_road_center_z(wx)` e a altura exata do terreno com pequeno offset vertical para evitar *z-fighting*).
  - Aplicar **textura PBR 1K de asfalto** + **faixas de rodovia brasileira** (faixa central amarela tracejada/contínua e faixas laterais brancas) mapeadas via UV ao longo da pista, além de colisão limpa se necessário.
- **Sinalização básica:**
  - Adicionar **placas 3D leves** ao longo da rodovia (ex.: placa de limite de velocidade, placa de curva/cruzamento na entrada da estradinha da Galego's Farm, marcos/postes simples nas bordas), reutilizando malhas/materiais para baixo custo de *draw calls*.

---

## 5. Física da Água e Nado (Piscina e Rio)
- **Corrigir fundo e colisão da piscina (`galegos_farm.tscn` / `terrain_bootstrap.gd`):**
  - Hoje o jogador anda por cima da piscina porque a colisão do `Terrain3D` passa na altura da água e o tanque é raso (`-0.55 m`).
  - Rebaixar o terreno exatamente sob o tanque da piscina (no heightmap/terreno, ~`1.5–1.8 m` de profundidade) — ou elevar proporcionalmente o deck com degraus de acesso — garantindo que o jogador realmente entre na piscina e chegue ao fundo real sem bater no terreno invisível.
- **Volumes de água (`Area3D`) na piscina e no rio:**
  - Criar `Area3D` (ex.: grupo `"water"`) cobrindo o volume da piscina e o volume do rio abaixo de `WATER_LEVEL` (`y = 3.2 m`).
- **Física de nado (`scripts/player_controller.gd` + `touch_controls.gd`):**
  - Ao entrar na água (piscina ou rio), o jogador passa ao modo **nado**: flutuação/gravidade reduzida, resistência da água e controle para nadar na superfície, mergulhar e subir (funcional tanto no desktop quanto no mobile). *(Nota: a lógica de afogamento/morte continua reservada para a Etapa 4).*

---

## 6. Lista de Novos Assets para o `cacador-assets-3d`
- **Árvores (2–3 modelos leves `.glb`/`.gltf`, texturas ≤ 1K):** árvores realistas variadas (copa cheia para mata ciliar e árvores de porte médio).
- **Móveis internos leves (`.glb`/`.gltf`, texturas ≤ 1K):**
  - Sofá
  - Cama (solteiro/casal)
  - Fogão / balcão de cozinha
  - Opcional leve: armário/estante ou pia simples
- **Textura PBR 1K de asfalto** (albedo, normal, roughness) para a malha da rodovia (ou criar textura/shader combinando asfalto + faixas).

---

## 7. Critério de Aceite da Etapa 2.5
1. Céu diurno, `DirectionalLight3D`, neblina e sombras alinhados, sem bugs de sombra no desktop e com qualidade adaptativa funcionando no mobile.
2. Parede da `galegos_farm.tscn` sem brechas; sede (~20×22 m), capela e casas próximas ampliadas em tamanho real (sem `scale` no nó raiz) e mobiliadas por dentro.
3. Margens do rio com mata ciliar densa de árvores 3D leves via `MultiMesh`.
4. Rodovia com malha 3D de asfalto, faixas (central amarela e laterais brancas) e placas de sinalização.
5. Piscina com fundo real (sem colisão do terreno na superfície) e física de nado funcionando na piscina e no rio (desktop e mobile).
6. Build WebGL2 (`nothreads`) mantém fluidez (meta ≥ 30 FPS no desktop e jogável no mobile).
