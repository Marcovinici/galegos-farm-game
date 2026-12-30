// Micro-worker WebSocket gratuito (Cloudflare Workers Free Plan + SQLite Durable Objects
// + WebSocket Hibernation API) para signaling WebRTC do Galego's Farm (até 8 jogadores/sala).
// Sem chaves secretas no código.
//
// Deploy:
//   cd tools/signaling_worker
//   npx wrangler login
//   npx wrangler deploy

import { DurableObject } from "cloudflare:workers";

const MAX_PLAYERS = 8;

export default {
  async fetch(request, env) {
    if (request.headers.get("Upgrade") !== "websocket") {
      return new Response("Galego's Farm WebRTC Signaling OK", {
        status: 200,
        headers: { "content-type": "text/plain; charset=utf-8" },
      });
    }
    const url = new URL(request.url);
    const roomKey = (url.searchParams.get("room") || "GLOBAL").trim().toUpperCase();
    const id = env.SIGNALING_ROOMS.idFromName(roomKey);
    const stub = env.SIGNALING_ROOMS.get(id);
    return stub.fetch(request);
  },
};

export class SignalingRoom extends DurableObject {
  constructor(ctx, env) {
    super(ctx, env);
  }

  async fetch(request) {
    const pair = new WebSocketPair();
    const [client, server] = Object.values(pair);

    // Aceita via WebSocket Hibernation API (compatível com plano gratuito sem cobrar tempo ocioso)
    this.ctx.acceptWebSocket(server);
    server.serializeAttachment({ roomCode: "", peerId: 0, isHost: false });

    return new Response(null, { status: 101, webSocket: client });
  }

  _send(ws, obj) {
    try {
      ws.send(JSON.stringify(obj));
    } catch (_) {}
  }

  _getPeerSockets(roomCode) {
    const out = [];
    for (const sock of this.ctx.getWebSockets()) {
      const att = sock.deserializeAttachment();
      if (att && att.peerId > 0 && (!roomCode || att.roomCode === roomCode)) {
        out.push({ ws: sock, att });
      }
    }
    return out;
  }

  async webSocketMessage(ws, rawMessage) {
    let msg;
    try {
      msg = JSON.parse(typeof rawMessage === "string" ? rawMessage : new TextDecoder().decode(rawMessage));
    } catch (_) {
      return;
    }

    const mtype = String(msg.type || "");
    const selfAtt = ws.deserializeAttachment() || { roomCode: "", peerId: 0, isHost: false };

    if (mtype === "create") {
      const code = String(msg.room || "").trim().toUpperCase();
      if (!code) {
        this._send(ws, { type: "error", message: "Código de sala inválido." });
        return;
      }
      const existing = this._getPeerSockets(code);
      if (existing.some((p) => p.att.isHost)) {
        this._send(ws, { type: "error", message: "Sala já existe." });
        return;
      }
      ws.serializeAttachment({ roomCode: code, peerId: 1, isHost: true });
      this._send(ws, { type: "joined", room: code, peer_id: 1, is_host: true });
      return;
    }

    if (mtype === "join") {
      const code = String(msg.room || "").trim().toUpperCase();
      const peers = this._getPeerSockets(code);
      const hostEntry = peers.find((p) => p.att.isHost);
      if (!hostEntry) {
        this._send(ws, { type: "error", message: "Sala não encontrada." });
        return;
      }
      if (peers.length >= MAX_PLAYERS) {
        this._send(ws, { type: "room_full", message: "Sala lotada (máx. 8 jogadores)." });
        return;
      }
      let nextId = 2;
      for (const p of peers) {
        if (p.att.peerId >= nextId) nextId = p.att.peerId + 1;
      }
      ws.serializeAttachment({ roomCode: code, peerId: nextId, isHost: false });
      this._send(ws, { type: "joined", room: code, peer_id: nextId, is_host: false });
      this._send(hostEntry.ws, { type: "peer_joined", peer_id: nextId });
      return;
    }

    if ((mtype === "offer" || mtype === "answer" || mtype === "ice") && selfAtt.peerId > 0) {
      const targetId = Number(msg.to || 1);
      const peers = this._getPeerSockets(selfAtt.roomCode);
      const target = peers.find((p) => p.att.peerId === targetId);
      if (target) {
        this._send(target.ws, {
          type: mtype,
          from: selfAtt.peerId,
          data: msg.data,
        });
      }
      return;
    }

    if (mtype === "host_closed" && selfAtt.isHost) {
      this._notifyDisconnect(ws, selfAtt);
      return;
    }

    if (mtype === "ping") {
      this._send(ws, { type: "pong" });
    }
  }

  async webSocketClose(ws, code, reason) {
    const att = ws.deserializeAttachment();
    this._notifyDisconnect(ws, att);
    try {
      ws.close(code || 1000, reason || "");
    } catch (_) {}
  }

  async webSocketError(ws) {
    const att = ws.deserializeAttachment();
    this._notifyDisconnect(ws, att);
  }

  _notifyDisconnect(ws, att) {
    if (!att || !att.roomCode || att.peerId <= 0) return;
    ws.serializeAttachment({ roomCode: "", peerId: 0, isHost: false });
    const peers = this._getPeerSockets(att.roomCode);
    if (att.isHost) {
      for (const p of peers) {
        if (p.ws !== ws) {
          this._send(p.ws, { type: "host_closed", message: "O Host encerrou a sala." });
          try {
            p.ws.close(1000, "Host closed room");
          } catch (_) {}
        }
      }
    } else {
      const hostEntry = peers.find((p) => p.att.isHost);
      if (hostEntry) {
        this._send(hostEntry.ws, { type: "peer_left", peer_id: att.peerId });
      }
    }
  }
}
