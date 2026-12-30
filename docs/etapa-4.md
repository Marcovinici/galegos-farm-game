# Etapa 4 — Sobrevivência e Status (Especificação Detalhada)

## Objetivo
Implementar o ciclo de sobrevivência em **Solo e Multiplayer** (`Galego's Farm`), adicionando **nível gradual por tempo vivo**, **afogamento** (no rio e na piscina), **base de HP + dano por queda** (preparando para a Etapa 5), **morte/respawn** e **HUD/Placar** enxutos para desktop e mobile.

---

## 1. Progressão de Nível por Tempo Vivo
- **Regra:** O jogador começa no **Nível 1** com `00:00` de tempo vivo.
- **Progressão gradual:** Os primeiros níveis sobem rápido e os seguintes ficam progressivamente mais demorados, aumentando o valor e o risco de manter níveis altos:
  - Ex.: Nv. 1 → 2 em **30s**; Nv. 2 → 3 em **+45s**; Nv. 3 → 4 em **+60s**; Nv. 4 → 5 em **+75s** (incremento progressivo de `+15s` por nível, ou fórmula equivalente).
- **Função:** Status/placar (sem bônus de atributos). **Reseta para Nível 1** e `00:00` ao morrer.

---

## 2. Afogamento (Rio e Piscina)
- **Sensor já existente (`scripts/player_controller.gd`):** Aproveitar `_water_surface_y` e `eye_y := global_position.y + 1.55`.
- **Mecânica de Fôlego:**
  - Quando a cabeça estiver abaixo da água (`eye_y < _water_surface_y`), o fôlego diminui continuamente durante **15 segundos** (`100% → 0%`).
  - Se o fôlego chegar a **`0%`**, ocorre **morte instantânea** com causa `"Afogamento"` (tanto no rio quanto na piscina).
  - Ao voltar com a cabeça acima da superfície, o fôlego recupera rapidamente até `100%`.

---

## 3. Base de Vida (`HP`), Hitboxes por Região e Dano por Queda (Preparação para Etapa 5)
- **Vida (`HP`):** Barra de vida de `0` a `100` (inicia em `100`).
- **Hitboxes por Região Corporal (pronto para a espingarda da Etapa 5):**
  - Estruturar áreas/hitboxes de acerto no modelo do jogador (`remote_player` / cena de avatar) em **layer de colisão separado** (para não atrapalhar a física de movimento nem a câmera local), mapeando os percentuais de dano sobre os `100` de vida:
    - **Cabeça (`head`):** `100%` (tira toda a vida — morte instantânea)
    - **Peito (`chest`):** `50%`
    - **Tórax / Abdômen (`torso`):** `25%`
    - **Braços e Pernas (`limbs`):** `10%`
- **Recuperação de Vida (`HP`):** Não há regeneração passiva pelo mapa; existe um **ponto de recuperação dentro da Galego's Farm** (`Area3D` com indicador visual discreto, ex.: área de descanso/kit médico) onde o jogador recupera o HP gradualmente até `100` ao permanecer próximo.
- **Dano por Queda Alta:** Apenas quedas realmente altas (~`6 m+`, velocidade vertical de impacto acima de um limiar seguro) aplicam dano proporcional à força da queda (podendo matar se zerar o HP, com causa `"Queda"`).
- **Interface Unificada de Dano/Morte:** Criar método/RPC limpo (ex.: `apply_damage(amount, cause)` / `apply_hit_region(region, cause)` / `trigger_death(cause)`) sincronizado no multiplayer para que na **Etapa 5** a espingarda e acidentes de bicicleta apenas chamem essa mesma base.

---

## 4. Morte e Respawn
- **Ao morrer (`HP <= 0` ou `Fôlego <= 0`):**
  1. Bloquear movimentação/controles do jogador local.
  2. Exibir **aviso curto (~3 segundos)** na tela informando a causa (ex.: `"Você morreu — Afogamento"`).
  3. Resetar **Nível = 1**, **Tempo Vivo = 0**, **HP = 100** e **Fôlego = 100%**.
  4. Fazer **respawn automático** em pontos seguros **dentro da Galego's Farm** (sorteando entre 2–4 pontos internos para evitar sobrepor jogadores no multiplayer), mantendo o jogador conectado na mesma sala.
- **Multiplayer:** Notificar os demais jogadores quando alguém morre/renasce (atualizando nível e posição na sala).

---

## 5. HUD Enxuta, Placar e Sensibilidade da Câmera (Desktop e Mobile)
- **HUD Local (discreta, sem poluir o mobile):**
  - Exibir apenas **Nome**, **Nível** e barra de **HP** no topo/canto (o tempo vivo é contado apenas internamente para subir de nível — **não** precisa exibir cronômetro na HUD).
  - **Barra de Fôlego:** aparece **somente quando o jogador estiver submerso** (ou enquanto recupera até `100%` após sair da água).
- **Identificação nos Outros Jogadores (`scripts/remote_player.gd`):**
  - Atualizar o `Label3D` acima da cabeça para mostrar o nível junto ao apelido: `Nv. X • Nome`.
- **Placar da Sala (`scripts/room_hud.gd`):**
  - Lista de jogadores da sala mostrando **Nome** e **Nível**, ordenados por **maior Nível**.
  - Abre/fecha com a tecla **`TAB`** no desktop e com um **botão discreto** na HUD no mobile.
- **Sensibilidade da Câmera no Mobile (`scripts/player_controller.gd` / `touch_controls.gd`):**
  - Aumentar apenas `touch_look_sensitivity` (mobile), mantendo `mouse_sensitivity` do desktop como está.
  - Garantir estabilidade sem bugs: manter o *pitch* travado (`-85°` a `+85°`) e filtrar saltos bruscos de deslocamento ao iniciar/trocar o toque na tela.

---

## 6. Fora de Escopo nesta Etapa
- Bicicleta, caiaque e espingarda (Etapa 5).

---

## 7. Critério de Aceite da Etapa 4
1. Jogador sobe de nível gradualmente enquanto permanece vivo; apenas **Nome** e **Nível** aparecem na HUD, no `Label3D` dos outros jogadores e no placar da sala.
2. Mergulhar a cabeça no rio ou na piscina exibe a barra de fôlego (15s); zerar o fôlego causa morte instantânea por afogamento e subir recupera o fôlego.
3. Hitboxes por região corporal (`head` 100%, `chest` 50%, `torso` 25%, `limbs` 10%) configuradas em layer separado; queda de altura elevada reduz HP e pode causar morte; base de HP/dano pronta e sincronizada no multiplayer.
4. Ao morrer, aparece o aviso de ~3s com a causa, o nível reseta para 1 e o jogador renasce dentro da Galego's Farm sem sair da sala; o ponto de recuperação interno restaura o HP.
5. Câmera mais responsiva apenas no mobile sem saltos/inversões de ângulo.
6. Funciona tanto em **Solo** quanto em **Multiplayer** (desktop e mobile, WebGL2 `nothreads`).
