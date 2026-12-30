# Etapa 3 — Multiplayer Base (Especificação Detalhada)

## Objetivo
Permitir que até **8 jogadores** joguem juntos no mesmo mapa (`Galego's Farm`) diretamente no **navegador (GitHub Pages, desktop e mobile)** usando **WebRTC (Host-Client)** sem servidor dedicado de jogo, com visão em primeira pessoa e **modelo 3D visível para os demais jogadores**.

---

## Ordem de Execução Recomendada
1. **Passo A (`cacador-assets-3d`):** Buscar **1 modelo humanoide realista leve** (`.glb`/`.gltf`, texturas ≤ 1K) com animações básicas (`idle`, `walk`/`run`, `swim`).
2. **Passo B (Signaling gratuito):** Preparar o canal de *signaling* leve (ex.: **Supabase Realtime** free tier via `WebSocketPeer` ou micro-worker gratuito no Cloudflare/Render) para troca inicial de oferta/resposta/ICE do WebRTC.
3. **Passo C (`implementador-godot` — Gemini 4 Neon `High`):** Implementar menu inicial, gerenciador de rede WebRTC, spawn/despawn de jogadores e sincronização suave com avatar 3D.

---

## 1. Arquitetura de Rede (WebRTC Host-Client no Navegador)
- **Modelo:** Host-Client usando `WebRTCMultiplayerPeer` + `MultiplayerAPI` da Godot 4.8.
- **Capacidade:** Máximo de **8 jogadores** por sala.
- **Signaling leve externo:**
  - Usar serviço gratuito externo (ex.: Supabase Realtime Broadcast via `WebSocketPeer` + JSON, ou micro-worker WebSocket no Cloudflare/Render) apenas para descoberta da sala e troca de SDP/ICE candidates.
  - Configurar servidores STUN públicos (ex.: `stun:stun.l.google.com:19302`) no `WebRTCPeerConnection`.
  - **Segurança:** Não colocar chaves privadas/secretas no repositório público (GitHub Pages); usar apenas endpoint/chave pública de signaling.
- **Desconexão:**
  - Se um **cliente** sair, seu personagem é removido da cena dos demais.
  - Se o **Host** sair ou fechar a aba, a sala é encerrada com aviso claro na tela e os clientes retornam ao menu inicial.

---

## 2. Fluxo de Entrada e UI (Desktop e Mobile)
- **Menu inicial sobre a câmera do mapa:**
  - Campo de **Apelido** (com fallback padrão caso vazio, ex.: `Visitante`).
  - Botão **Jogar Solo** (entra direto no mapa sem rede).
  - Botão **Criar Sala** (inicia como Host, gera código curto ex.: `GALEGO-1234` e link compartilhável com `?room=...` quando no navegador).
  - Campo de código + botão **Entrar na Sala** (conecta como Cliente ao Host daquela sala).
- **HUD da Sala:**
  - Exibir código da sala e botão de **Copiar Código / Link** (adaptado para toque no mobile e clique no desktop) + opção de sair para o menu.

---

## 3. Personagem 3D e Sincronização
- **Avatar 3D (`assets/models/`):**
  - 1 modelo humanoide realista leve (`.glb`/`.gltf`, texturas ≤ 1K) com animações de `idle`, `walk` e `swim`.
  - **Jogador local:** câmera em primeira pessoa; malha do próprio corpo oculta para a câmera local (para não obstruir a visão FPS).
  - **Jogadores remotos:** malha 3D visível para os outros jogadores + **`Label3D`** discreto com o apelido acima da cabeça.
- **Sincronização leve (`WebGL2` / `nothreads`):**
  - Enviar posição, rotação do corpo/olhar e estado (`idle`, `walk`, `swim`) em taxa controlada (ex.: ~15–20 Hz) via canal não-confiável/rápido, com **interpolação suave** nos clientes remotos para evitar travamentos visuais.
  - Eventos de entrada/saída e definição de apelido enviados de forma confiável.

---

## 4. Fora de Escopo nesta Etapa
- Sistema de nível por tempo vivo, afogamento, morte e respawn (Etapa 4).
- Bicicleta, caiaque e espingarda (Etapa 5).

---

## 5. Critério de Aceite da Etapa 3
1. Jogador consegue jogar **Solo**, **Criar Sala** ou **Entrar na Sala** por código/link tanto no desktop quanto no mobile (GitHub Pages).
2. Até 8 jogadores conseguem se conectar na mesma sala via WebRTC sem servidor dedicado de jogo.
3. Cada jogador vê os demais se movimentando e nadando com modelo 3D realista animado e apelido acima da cabeça (enquanto o próprio corpo fica oculto na câmera FPS local).
4. Se o Host sair, os clientes recebem aviso e voltam ao menu inicial sem travar o jogo.
5. Build WebGL2 (`nothreads`) continua estável e com boa fluidez.
