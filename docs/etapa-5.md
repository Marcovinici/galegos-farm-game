# Etapa 5 — Veículos, Interações e Espingarda (Especificação Detalhada)

## Objetivo
Adicionar a camada completa de gameplay de **Galego's Farm** em **Solo e Multiplayer (WebRTC)** para **desktop e mobile**: sistema de interação contextual, objetos interativos (bancos e churrasqueira), **espingarda** integrada às hitboxes da Etapa 4, **bicicleta com garupa** e **caiaque**.

---

## Ordem de Execução Recomendada
1. **Passo A (`cacador-assets-3d`):** Buscar os 3 modelos 3D leves (`.glb`/`.gltf`, texturas ≤ 1K) descritos na Seção 1.
2. **Passo B (`implementador-godot` — Subetapa 5A):** Sistema de Interação + Bancos + Churrasqueira + Espingarda.
3. **Passo C (`implementador-godot` — Subetapa 5B):** Bicicleta (com garupa e acidente grave) + Caiaque (estilo barco do Minecraft).

---

## 1. Modelos 3D Necessários (`cacador-assets-3d`)
Todos em `.glb`/`.gltf` leves, texturas ≤ 1K para WebGL2 (`GL Compatibility`):
1. **Bicicleta com garupa:** Modelo realista leve que possua **garupa / bagageiro traseiro** visível (para comportar motorista + passageiro).
2. **Caiaque (+ remo):** Caiaque realista leve de 1 lugar (com remo acoplado ou separado para animação/visual).
3. **Espingarda:** Espingarda realista leve (ex.: cano duplo / espingarda de caça rural) adequada para primeira pessoa e visualização em 3ª pessoa nos avatares remotos.

---

## 2. Subetapa 5A — Interação, Objetos e Espingarda

### 2.1 Sistema de Interação Contextual (Desktop e Mobile)
- **Detecção:** Por proximidade / olhar (*raycast* curto à frente da câmera).
- **UI:** Quando houver um alvo interativo válido, exibir prompt contextual na tela:
  - **Desktop:** `[E] <Ação>` (ex.: `[E] Sentar`, `[E] Ligar churrasqueira`, `[E] Pegar espingarda`, `[E] Pegar bicicleta`, `[E] Subir na garupa`).
  - **Mobile:** Botão dinâmico **`Interagir`** com o rótulo da ação (aparece quando há alvo próximo).

### 2.2 Objetos Interativos do Cenário
- **Sentar em bancos:** Permitir sentar e levantar dos bancos da Galego's Farm (alpendre, churrasqueira) e da capela, posicionando o jogador corretamente e sincronizando a pose/posição no multiplayer.
- **Ligar/desligar churrasqueira:** Interagir com a churrasqueira da Galego's Farm para alternar entre ligada/desligada (brasa/luz pontual leve + partículas simples compatíveis com WebGL2, sincronizado entre todos os jogadores da sala).

### 2.3 Espingarda
- **Onde pegar:** **Ponto de pegar espingarda dentro da casa próxima à capela** (incentivando a exploração fora da sede).
- **Munição e Disparo:**
  - **Munição infinita**, com cadência simples / recarga curta entre disparos.
  - Visível na mão em **primeira pessoa** para o jogador local e nas mãos dos **avatares remotos** no multiplayer.
  - Disparo com **botão esquerdo do mouse** (desktop) e botão **`Atirar`** (visível no mobile quando equipado).
  - **Dano nas hitboxes da Etapa 4:** Raycast/dispersão que respeita o layer das hitboxes regionais:
    - Cabeça (`head`): **100%**
    - Peito (`chest`): **50%**
    - Tórax (`torso`): **25%**
    - Braços e pernas (`limbs`): **10%**
  - **Restrição de uso:** Pode atirar **a pé**, **sentado em bancos** e na **garupa da bicicleta (passageiro)**; enquanto **pilota a bicicleta** ou **rema o caiaque**, a arma fica guardada.
  - **Ao morrer:** O jogador perde a espingarda equipada (precisando buscá-la novamente se quiser).

---

## 3. Subetapa 5B — Bicicleta e Caiaque

### 3.1 Bicicleta (Motorista + Passageiro na Garupa)
- **Ponto de pegar e Spawn:**
  - Existe um **ponto de pegar bicicleta do lado de fora da Galego's Farm**.
  - Ao interagir, o jogador **segura/carrega a bicicleta** (com *preview* de posicionamento no chão à frente) e escolhe o local para **spawnar** (desktop: clique / `[E]`; mobile: botão `Colocar`).
- **Lugares (2 ocupantes):**
  - **Motorista:** pilota em primeira pessoa (acelerar, frear/ré, virar esquerda/direita; saída rápida com `[E]` / botão).
  - **Passageiro (garupa):** outro jogador pode interagir com a bicicleta ocupada para sentar na **garupa** em primeira pessoa (sincronizado no multiplayer).
- **Acidente Grave:** Colidir em alta velocidade contra paredes, árvores ou terreno íngreme (ou cair de grande altura com a bicicleta) aplica dano severo ou morte imediata com causa **`"Acidente grave"`**.
- **Limite e Despawn:** Cada jogador pode ter no máximo **1 bicicleta ativa por vez** (se pegar outra, a anterior some automaticamente), além de **despawn automático por inatividade** (`~60–90 segundos` sem motorista e sem passageiro).
- **Regra de Água/Terreno:** Só pode ser spawnada em **terra firme**; se entrar em água funda (rio/piscina), desmonta automaticamente os ocupantes.

### 3.2 Caiaque (Estilo Barco do Minecraft)
- **Ponto de pegar e Spawn:**
  - Existe um **ponto de pegar caiaque atrás da Galego's Farm** (voltado para o lado do rio).
  - Ao interagir, o jogador **pega o caiaque** e escolhe o ponto para **spawnar** (na água/margem).
- **Lugares e Controles:**
  - **1 lugar apenas** (somente piloto).
  - **Controles estilo barco do Minecraft:** simples e responsivos — remar para frente/ré e girar esquerda/direita com leve inércia na água (sem física complexa de tombamento), funcionando no teclado (WASD) e no joystick touch do mobile.
- **Limite e Despawn:** Cada jogador pode ter no máximo **1 caiaque ativo por vez** (se pegar outro, o anterior some automaticamente), além de **despawn automático por inatividade** (`~60–90 segundos` sem uso).
- **Regra de Água/Terreno:** Só pode ser spawnado na **água ou margem próxima**; se subir em terra firme, desliza bem devagar (estilo barco do Minecraft).

---

## 4. Critério de Aceite da Etapa 5
1. Prompt contextual (`[E]` / botão mobile) funciona para todos os objetos, arma e veículos.
2. Jogadores conseguem sentar nos bancos e ligar/desligar a churrasqueira com sincronização multiplayer.
3. Espingarda obtida na casa próxima à capela, com munição infinita, animação/visual local e remoto, aplicando dano por região corporal (`100% / 50% / 25% / 10%`) e perdendo a arma ao morrer.
4. Bicicleta obtida fora da Galego's Farm permite escolher onde spawnar, comporta **motorista + passageiro na garupa**, causa dano/morte por `"Acidente grave"` em batidas fortes e some após tempo sem uso.
5. Caiaque obtido atrás da Galego's Farm permite escolher onde spawnar, comporta 1 jogador com controles estilo barco do Minecraft no rio e some após tempo sem uso.
6. Build WebGL2 (`nothreads`) continua estável e fluido em desktop e mobile.
