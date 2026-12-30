# /// script
# requires-python = ">=3.11"
# dependencies = [
#   "websockets>=13.0",
# ]
# ///
"""Servidor WebSocket leve de signaling WebRTC para o Galego's Farm.

Uso local (testes no navegador ou múltiplas instâncias):
    uv run tools/signaling_server.py
    uv run tools/signaling_server.py --host 0.0.0.0 --port 8765

Protocolo JSON (idêntico ao Cloudflare Worker em tools/signaling_worker/worker.js):
- Cliente/Host envia: {"type": "create" | "join", "room": "GALEGO-XXXX"}
- Servidor responde:  {"type": "joined", "room": "...", "peer_id": 1|N, "is_host": bool}
- Relé SDP/ICE:       {"type": "offer"|"answer"|"ice", "to": peer_id, "data": ...}
- Eventos de sala:    {"type": "peer_joined"|"peer_left"|"host_closed"|"room_full"|"error", ...}
"""

from __future__ import annotations

import argparse
import asyncio
import json
import os
from dataclasses import dataclass, field
import websockets
from websockets.asyncio.server import ServerConnection

MAX_PLAYERS = 8


@dataclass
class Room:
    code: str
    host_ws: ServerConnection
    peers: dict[int, ServerConnection] = field(default_factory=dict)
    next_id: int = 2


ROOMS: dict[str, Room] = {}


async def send_json(ws: ServerConnection, payload: dict) -> None:
    try:
        await ws.send(json.dumps(payload))
    except Exception:
        pass


async def handle_client(ws: ServerConnection) -> None:
    room_code: str | None = None
    peer_id: int | None = None
    is_host = False

    try:
        async for raw in ws:
            try:
                msg = json.loads(raw)
            except json.JSONDecodeError:
                continue

            mtype = str(msg.get("type", ""))

            if mtype == "create":
                code = str(msg.get("room", "")).strip().upper()
                if not code:
                    await send_json(ws, {"type": "error", "message": "Código de sala inválido."})
                    continue
                if code in ROOMS:
                    await send_json(ws, {"type": "error", "message": "Sala já existe."})
                    continue
                room = Room(code=code, host_ws=ws, peers={1: ws}, next_id=2)
                ROOMS[code] = room
                room_code = code
                peer_id = 1
                is_host = True
                print(f"[Signaling] Sala criada: {code} (Host peer=1)")
                await send_json(ws, {"type": "joined", "room": code, "peer_id": 1, "is_host": True})

            elif mtype == "join":
                code = str(msg.get("room", "")).strip().upper()
                room = ROOMS.get(code)
                if room is None:
                    await send_json(ws, {"type": "error", "message": "Sala não encontrada."})
                    continue
                if len(room.peers) >= MAX_PLAYERS:
                    await send_json(ws, {"type": "room_full", "message": "Sala lotada (máx. 8 jogadores)."})
                    continue
                pid = room.next_id
                room.next_id += 1
                room.peers[pid] = ws
                room_code = code
                peer_id = pid
                is_host = False
                print(f"[Signaling] Peer {pid} entrou na sala {code} ({len(room.peers)}/{MAX_PLAYERS})")
                await send_json(ws, {"type": "joined", "room": code, "peer_id": pid, "is_host": False})
                await send_json(room.host_ws, {"type": "peer_joined", "peer_id": pid})

            elif mtype in ("offer", "answer", "ice") and room_code and peer_id is not None:
                room = ROOMS.get(room_code)
                if room is None:
                    continue
                target_id = int(msg.get("to", 1))
                target_ws = room.peers.get(target_id)
                if target_ws is not None:
                    await send_json(target_ws, {
                        "type": mtype,
                        "from": peer_id,
                        "data": msg.get("data"),
                    })

            elif mtype == "ping":
                await send_json(ws, {"type": "pong"})

    finally:
        if room_code and room_code in ROOMS and peer_id is not None:
            room = ROOMS[room_code]
            if is_host:
                print(f"[Signaling] Host saiu — encerrando sala {room_code}")
                del ROOMS[room_code]
                for pid, pws in list(room.peers.items()):
                    if pid != 1:
                        await send_json(pws, {"type": "host_closed", "message": "O Host encerrou a sala."})
            else:
                room.peers.pop(peer_id, None)
                print(f"[Signaling] Peer {peer_id} saiu da sala {room_code} ({len(room.peers)}/{MAX_PLAYERS})")
                await send_json(room.host_ws, {"type": "peer_left", "peer_id": peer_id})


async def run_server(host: str, port: int) -> None:
    print(f"[Signaling] WebSocket ativo em ws://{host}:{port} (max {MAX_PLAYERS} jogadores/sala)")
    async with websockets.serve(handle_client, host, port):
        await asyncio.Future()


def main() -> None:
    parser = argparse.ArgumentParser(description="Servidor WebSocket de signaling WebRTC para Galego's Farm.")
    parser.add_argument("--host", default=os.environ.get("HOST", "0.0.0.0"))
    parser.add_argument("--port", type=int, default=int(os.environ.get("PORT", "8765")))
    args = parser.parse_args()
    asyncio.run(run_server(args.host, args.port))


if __name__ == "__main__":
    main()
