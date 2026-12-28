# Especificação do Projeto — Galego's Farm

## 1. Visão Geral
**Galego's Farm** é um jogo **multiplayer de exploração em primeira pessoa** com visual **realista**, ambientado no **interior brasileiro**, desenvolvido em **Godot 4.8** para rodar diretamente no **navegador (WebGL2)** via **GitHub Pages**, com suporte a **desktop e mobile**.

---

## 2. Ambientação e Mapa
- **Cenário:** Interior brasileiro, atmosfera realista.
- **Construção principal — Galego's Farm:** Casa de interior com **alpendre**, **piscina** e **área com churrasqueira**.
- **Entorno próximo:** Algumas casas próximas e uma **capela**.
- **Infraestrutura e Geografia:**
  - **Rodovia** cortando o mapa e passando em frente à Galego's Farm.
  - **Rio** cortando o mapa (navegável de caiaque e com risco de afogamento).
  - **4 casas mais distantes** espalhadas pelo mapa para exploração.

---

## 3. Requisitos Funcionais

### 3.1 Câmera e Personagem
- Visão em **primeira pessoa** para o jogador local.
- O personagem possui **modelo 3D visível para os outros jogadores** no multiplayer.
- Controles adaptados para **Desktop** (teclado/mouse) e **Mobile** (joystick virtual e botões na tela).

### 3.2 Interação, Veículos e Armas
- Interação com objetos do cenário.
- **Bicicleta:** veículo terrestre para locomoção pelo mapa e rodovia.
- **Caiaque:** embarcação para navegar pelo rio.
- **Espingarda:** manuseio e disparo.

### 3.3 Sobrevivência, Morte e Nível
- **Condições de morte:** tiros (espingarda), acidentes graves e afogamentos.
- **Progressão de nível:** o jogador sobe de nível conforme o **tempo em que permanece vivo**.
- O nível funciona exclusivamente como **status/placar** e **é resetado ao morrer**.

### 3.4 Multiplayer
- Modelo **Host-Client sem servidor dedicado**: um jogador cria uma sala no próprio navegador e convida outros jogadores (via código/link).
- Arquitetura alvo para navegador: **WebRTC** (com serviço leve/gratuito apenas para *signaling* inicial entre os navegadores).

---

## 4. Requisitos Não Funcionais
- **Plataforma:** Navegador Web (WebGL2 / WebAssembly).
- **Hospedagem:** Estática via **GitHub Pages** (exige exportação **single-thread / `nothreads`** por padrão).
- **Dispositivos:** Desktop e Mobile.
- **Renderer:** **Compatibility** (GL Compatibility) — necessário para WebGL2 (o `project.godot` atual está em `Forward Plus` e precisará ser ajustado).
- **Performance e Orçamento Gráfico:**
  - Visual realista com foco em leveza: texturas 1K (ou menores no mobile), baixo número de *draw calls*, sem recursos pesados como *Volumetric Fog* contínuo.
  - Meta de desenvolvimento: mínimo de **30 FPS em 1080p** no hardware-alvo (`AGENTS.md`), mantendo boa fluidez em navegadores mobile.

---

## 5. Roadmap em Etapas (Menor Passo Testável)

1. **Etapa 1 — Base Jogável no Navegador (Atual):**
   - Configurar renderer `Compatibility` e validar exportação Web (`nothreads`) com `Terrain3D` no GitHub Pages (desktop e mobile).
   - Criar esboço inicial do terreno: leito do rio, traçado da rodovia e platô da Galego's Farm.
   - Movimentação básica em primeira pessoa (desktop + controles touch simples).
2. **Etapa 2 — Ambientação e Construções:**
   - Modelagem/montagem (via assets) da Galego's Farm (casa com alpendre, piscina, churrasqueira), casas próximas, capela e as 4 casas distantes.
   - Iluminação realista leve (HDRI 2K) e vegetação otimizada.
3. **Etapa 3 — Multiplayer Base:**
   - Fluxo de criar sala / entrar na sala via WebRTC.
   - Sincronização de posição/rotação com modelo 3D visível para os outros jogadores.
4. **Etapa 4 — Sobrevivência e Status:**
   - Contador de tempo vivo e nível (HUD/placar).
   - Sistema de afogamento no rio, morte e respawn (resetando o nível).
5. **Etapa 5 — Veículos, Interações e Espingarda:**
   - Bicicleta (com risco de acidente grave), caiaque no rio, interação com objetos e espingarda (disparo e dano entre jogadores).

---

## 6. Riscos Técnicos Mapeados (Validar na Etapa 1)
- **Godot 4.8 + `Terrain3D` em WebGL2 (`nothreads`):** validar o quanto antes se o plugin `Terrain3D` exporta e renderiza corretamente no navegador desktop e mobile usando o binário `libterrain.web.release.wasm32.nothreads.wasm`.
- **Visual realista no Mobile WebGL2:** manter controle rigoroso de memória RAM/VRAM, resolução de texturas e sombras para não estourar o limite dos navegadores móveis.
