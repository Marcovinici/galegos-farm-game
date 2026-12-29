# Etapa 2 — Ambientação e Construções (Especificação)

## Objetivo
Dar identidade visual realista de **interior brasileiro** ao mapa `512×512` já validado na Etapa 1, adicionando a sede (**Galego's Farm**), a vizinhança próxima (**capela + 2 casas**) e **4 casas distantes**, mantendo a fluidez em **WebGL2 (`GL Compatibility`)** para **desktop e mobile**.

---

## 1. Estratégia de Construção e Performance
- **Abordagem escolhida:** **Modular na Godot + Props 3D prontos**.
  - Estruturas principais (paredes, alpendre, telhados, piscina, churrasqueira) montadas com malhas/peças leves e **texturas PBR ≤ 1K** (preferencialmente 512px–1K) com estética do interior brasileiro (reboco claro/envelhecido, telha cerâmica, madeira, tijolinho, piso rústico, azulejo de piscina).
  - Detalhamento com **props 3D gratuitos** (via `cacador-assets-3d`: mesas, bancos, cadeiras, cercas, porteira, grelha/balcão, banco de capela).
- **Orçamento WebGL2 / Mobile:**
  - Reutilizar materiais e cenas (instancing) sempre que possível para reduzir *draw calls*.
  - Evitar sombras pesadas em objetos pequenos e usar `visibility_range_end` em props menores.
  - Não adicionar mecânicas futuras nesta etapa (sem nado, sem veículos, sem espingarda, sem multiplayer).

---

## 2. Arquitetura de Cenas (`scenes/buildings/`)

### 2.1 `galegos_farm.tscn` — Sede Principal (Entrável)
- **Localização:** Proximidades de `(-53, 16.8, -156)` *(ajustar `terrain_bootstrap.gd` / `heightmap_512.r16` para nivelar o platô e limpar vegetação/árvores nessa área)*.
- **Acesso:** Manter a rodovia no traçado atual (`z ≈ -23`) e puxar uma **estrada de terra** da porteira da Galego's Farm até a rodovia (também limpa de árvores/grama no `_is_cleared_zone`).
- **Casa principal:** Térreo entrável com portas/vãos abertos, alpendre frontal com pilares de madeira e telhado de barro/cerâmica.
- **Área de lazer anexa:**
  - **Área com churrasqueira:** cobertura simples, churrasqueira de tijolinho, balcão, mesa e bancos.
  - **Piscina:** tanque escavado/elevado com borda de pedra/piso, revestimento em azulejo e superfície de água usando o **shader leve de água** do projeto. *(A mecânica de nado entrará em etapa futura; nesta etapa, manter colisão de fundo/borda para não cair no vazio).*
- **Entorno imediato:** cerca de madeira / porteira voltada para a rodovia.

### 2.2 `capela.tscn` — Capela (Entrável)
- **Localização:** Próxima à Galego's Farm / rodovia, integrando a pequena vizinhança.
- **Estrutura:** Nave única entrável com porta aberta, telhado duas águas, torre/cruzeiro simples no topo e bancos internos básicos.

### 2.3 `casa_interior.tscn` — Casas Simples
- **2 casas próximas (Entráveis):** Posicionadas na vizinhança da Galego's Farm e da capela, com variações simples (rotação/cor de parede) e interior térreo básico entrável.
- **4 casas distantes:** Espalhadas pelos demais quadrantes do mapa `512×512` (para exploração futura). Podem usar uma variação fechada/mais leve do mesmo módulo para economizar geometria e colisão à distância.

---

## 3. Lista de Assets Necessários (`cacador-assets-3d`)
- **Texturas PBR (1K / `GL Compatibility`):**
  - Reboco/parede pintada (branco/ocre/envelhecido)
  - Telha cerâmica / barro
  - Madeira rústica (pilares, portas, cercas)
  - Tijolinho aparente (churrasqueira / muros)
  - Piso rústico / pedra / cimento queimado
  - Azulejo azul/verde (piscina)
- **Props 3D leves (`.glb`/`.gltf`):**
  - Mesa e bancos/cadeiras de madeira (alpendre e churrasqueira)
  - Bancos simples (capela)
  - Cercas de madeira / porteira
  - Props opcionais leves de fazenda (vasos, barris, caixa d'água)

---

## 4. Iluminação e Polimento de Texturas (Realismo Leve em WebGL2)
- **Materiais PBR das construções:** Configurar `StandardMaterial3D` usando albedo, normal map (`nor_gl`) e roughness/ARM das texturas 1K baixadas, com escala UV proporcional para evitar aparência esticada.
- **Texturas do terreno (`Terrain3D`):** Evoluir das cores base para texturas PBR 1K leves (grama, terra da estradinha, asfalto da rodovia e margem do rio) compatíveis com o shader leve em `GL Compatibility`.
- **Iluminação e Atmosfera (`WorldEnvironment` + `DirectionalLight3D`):**
  - Aproveitar o HDRI 2K (`res://assets/sky/kloofendal_48d_partly_cloudy_puresky_2k.hdr`) no `PanoramaSkyMaterial`.
  - Alinhar ângulo e cor quente da `DirectionalLight3D` ao céu, ajustar `Tonemap` (`ACES` ou `Filmic`) e adicionar apenas *distance fog* sutil (sem *Volumetric Fog* contínuo, mantendo o orçamento de WebGL2/mobile).

---

## 5. Critério de Aceite da Etapa 2
1. Todas as construções posicionadas corretamente sobre o terreno (`Terrain3D`), sem flutuar nem enterrar entradas.
2. Jogador consegue entrar e circular dentro da **Galego's Farm**, da **capela** e das **2 casas próximas** (desktop e touch).
3. Piscina com água visível e colisão segura.
4. Iluminação ajustada (HDRI 2K + sol + tonemap) e texturas PBR 1K aplicadas sem distorção nas construções e no terreno.
5. Build WebGL2 (`nothreads`) continua rodando com boa fluidez (meta ≥ 30 FPS no desktop e jogável no mobile).
