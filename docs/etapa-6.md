# Etapa 6 — Exports Multiplataforma (Desktop + Android) e Cross-Play (Especificação)

## Objetivo
Empacotar o **Galego's Farm** como aplicativo nativo para **Desktop (Windows e Linux)** e **Mobile (Android `.apk`)** usando exatamente o mesmo projeto Godot, mantendo **cross-play total** com a versão **Web (GitHub Pages)** via **WebRTC**.

---

## 1. Multiplayer Cross-Play (`webrtc-native`)
- **Plugin necessário:** Instalar o plugin oficial **`webrtc-native`** (GDExtension da Godot compatível com Godot 4.8) em `addons/webrtc/` contendo os binários para **Windows, Linux e Android** (`arm64`/`arm32`).
- **Como funciona:**
  - **Web (GitHub Pages):** continua usando o WebRTC nativo do navegador.
  - **Desktop e Android nativos:** passam a usar o `webrtc-native` automaticamente por baixo de `WebRTCPeerConnection` e `WebRTCMultiplayerPeer`.
  - O `scripts/network_manager.gd` e o canal de *signaling* continuam **os mesmos**, permitindo que jogadores no PC (`.exe`/Linux), Android (`.apk`) e Navegador joguem **juntos na mesma sala**.

---

## 2. Ajustes de UX e Qualidade por Plataforma
- **Menu Inicial (`scripts/main_menu.gd`):**
  - Exibir botão **Sair do Jogo** (`get_tree().quit()`) apenas quando **não** estiver rodando no navegador (`not OS.has_feature("web")`).
  - No **Android**, tratar o botão físico/gesto *Voltar* (`NOTIFICATION_WM_GO_BACK_REQUEST`) para abrir/fechar o placar ou confirmar saída, evitando fechar o app acidentalmente.
- **Perfil de Qualidade Inicial (`scripts/environment_sky_loader.gd`):**
  - **Web Mobile:** mantém início em **`Baixa`** (por conta do limite de RAM da aba do navegador).
  - **Desktop Nativo e Android Nativo (`.apk`):** iniciam em **`Normal`** por padrão (mantendo o botão **Qualidade: Baixa / Normal** visível para quem precisar reduzir para `Baixa`).
- **Android Display & Permissões:**
  - Orientação travada em **Landscape (paisagem)** e modo tela cheia/imersivo.
  - Permissões habilitadas no preset Android: **`INTERNET`** e **`ACCESS_NETWORK_STATE`** (necessárias para *signaling* e WebRTC).

---

## 3. Export Presets (`export_presets.cfg`) e Pré-requisitos
- Manter o **`preset.0` (Web)** intacto e adicionar presets dedicados para:
  - **Linux (`x86_64`)**
  - **Windows Desktop (`x86_64` `.exe`)**
  - **Android (`.apk` direto, arquitetura `arm64-v8a` / `armeabi-v7a`)** — foco em instalação direta no celular/envio para amigos (sem necessidade de `.aab` / Google Play nesta etapa).
- **Pré-requisitos no Pop!_OS (configurados no Editor Godot):**
  - **Export Templates** da Godot 4.8 instalados.
  - Para **Android**: **OpenJDK 17** + **Android SDK** configurados em *Editor Settings → Export → Android* (com *debug keystore* para gerar `.apk` de teste).

---

## 4. Critério de Aceite da Etapa 6
1. Builds gerados sem erro para **Linux/Windows**, **Android (`.apk`)** e **Web (`build/web/`)**.
2. Em um teste real de **cross-play**, um jogador no **App Nativo (PC ou Android)** e outro no **Navegador (Web)** entram na mesma sala pelo código e interagem normalmente (movimento, nado, espingarda, bicicleta e caiaque).
3. No Android nativo (`.apk`), controles touch, orientação paisagem, áudio e qualidade (`Normal` / `Baixa`) funcionam sem travar.
