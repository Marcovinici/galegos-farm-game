class_name SignalingConfig
extends RefCounted
## Configuração pública de signaling WebRTC (sem chaves secretas).
##
## Suporta dois modos gratuitos para GitHub Pages (WebGL2):
## 1. "websocket": micro-worker WebSocket leve (ex.: tools/signaling_worker/worker.js
##    no Cloudflare Workers gratuito, Render ou tools/signaling_server.py local).
## 2. "supabase": Supabase Realtime Broadcast via WebSocketPeer (usa apenas a
##    chave pública anon_key — nunca use service_role no repositório!).
##
## Também pode ser sobrescrito em runtime por parâmetros de URL no navegador:
##   ?signal=wss://seu-worker.workers.dev
##   ?supabase_url=https://xxx.supabase.co&supabase_key=eyJ...

const MAX_PLAYERS := 8
const ROOM_PREFIX := "GALEGO-"
const SYNC_RATE_HZ := 20.0
const LOCAL_ENET_BASE_PORT := 17400
const LOCAL_ENET_PORT_SPAN := 500

## Modo padrão: "websocket" ou "supabase"
const DEFAULT_MODE := "websocket"

## Endpoint WebSocket público para produção (Cloudflare Workers Free Plan + Durable Objects).
## Pode ser sobrescrito via window.GALEGOS_SIGNALING_URL ou query param ?signal=wss://...
const WEBSOCKET_URL := "wss://galegos-farm-signaling.marcosvinicius-dev-tb.workers.dev"

## URL pública da versão Web (usada ao clicar em "Copiar Link" nos apps nativos Desktop/Android)
const PUBLIC_WEB_URL := "https://marcovinici.github.io/galegos-farm-game/"

## Alternativa Supabase Realtime Broadcast (apenas chave pública ANON, nunca service_role):
const SUPABASE_URL := ""
const SUPABASE_ANON_KEY := ""

## Servidores STUN públicos para descoberta ICE/NAT em WebRTC
const STUN_SERVERS: PackedStringArray = [
	"stun:stun.cloudflare.com:3478",
	"stun:stun.l.google.com:19302",
	"stun:stun1.l.google.com:19302",
	"stun:stun2.l.google.com:19302",
]


static func get_ice_servers_config() -> Dictionary:
	return {
		"iceServers": [
			{"urls": Array(STUN_SERVERS)},
		]
	}


static func resolve_signaling_settings(override_url: String = "") -> Dictionary:
	var mode := DEFAULT_MODE
	var ws_url := override_url.strip_edges()
	var sb_url := SUPABASE_URL.strip_edges()
	var sb_key := SUPABASE_ANON_KEY.strip_edges()

	# Sobrescrita via query params da URL ou variável global no navegador
	if OS.has_feature("web"):
		var q_signal := get_web_query_param("signal")
		if not q_signal.is_empty():
			ws_url = q_signal
			mode = "websocket"
		var q_sb_url := get_web_query_param("supabase_url")
		var q_sb_key := get_web_query_param("supabase_key")
		if not q_sb_url.is_empty() and not q_sb_key.is_empty():
			sb_url = q_sb_url
			sb_key = q_sb_key
			mode = "supabase"
		if ws_url.is_empty() and mode == "websocket":
			var global_ws := _eval_web_string("window.GALEGOS_SIGNALING_URL || ''")
			if not global_ws.is_empty():
				ws_url = global_ws

	if ws_url.is_empty():
		ws_url = WEBSOCKET_URL.strip_edges()

	# Se o usuário configurou Supabase sem WS explícito, usa Supabase
	if mode == "supabase" or (ws_url.is_empty() and not sb_url.is_empty() and not sb_key.is_empty()):
		if not sb_url.is_empty() and not sb_key.is_empty():
			var clean_sb := sb_url.trim_suffix("/")
			clean_sb = clean_sb.replace("https://", "wss://").replace("http://", "ws://")
			return {
				"mode": "supabase",
				"url": "%s/realtime/v1/websocket?apikey=%s&vsn=1.0.0" % [clean_sb, sb_key],
				"configured": true,
			}

	# Fallback automático em localhost para facilitar testes locais (tools/signaling_server.py)
	if ws_url.is_empty():
		if OS.has_feature("web"):
			var host := _eval_web_string("window.location.hostname || ''")
			if host == "localhost" or host == "127.0.0.1":
				ws_url = "ws://127.0.0.1:8765"
		else:
			ws_url = "ws://127.0.0.1:8765"

	return {
		"mode": "websocket",
		"url": ws_url,
		"configured": not ws_url.is_empty(),
	}


static func get_web_query_param(param_name: String) -> String:
	if not OS.has_feature("web"):
		return ""
	var js := "new URLSearchParams(window.location.search).get('%s') || ''" % param_name
	return _eval_web_string(js).strip_edges()


static func build_share_link(room_code: String) -> String:
	if OS.has_feature("web"):
		var base := _eval_web_string("window.location.origin + window.location.pathname")
		if not base.is_empty():
			return "%s?room=%s" % [base, room_code.uri_encode()]
	if not PUBLIC_WEB_URL.is_empty():
		return "%s?room=%s" % [PUBLIC_WEB_URL, room_code.uri_encode()]
	return room_code


static func update_web_room_query(room_code: String) -> void:
	if not OS.has_feature("web"):
		return
	if room_code.is_empty():
		JavaScriptBridge.eval(
			"try{const u=new URL(window.location.href);u.searchParams.delete('room');window.history.replaceState({},'',u.toString());}catch(e){}",
			true
		)
	else:
		JavaScriptBridge.eval(
			"try{const u=new URL(window.location.href);u.searchParams.set('room','%s');window.history.replaceState({},'',u.toString());}catch(e){}" % room_code.uri_encode(),
			true
		)


static func copy_to_clipboard(text: String) -> void:
	DisplayServer.clipboard_set(text)
	if OS.has_feature("web"):
		var escaped := text.replace("\\", "\\\\").replace("'", "\\'")
		var js := "try{if(navigator.clipboard&&navigator.clipboard.writeText){navigator.clipboard.writeText('%s').catch(()=>{});}else{const t=document.createElement('textarea');t.value='%s';t.style.position='fixed';t.style.opacity='0';document.body.appendChild(t);t.focus();t.select();document.execCommand('copy');document.body.removeChild(t);}}catch(e){}" % [escaped, escaped]
		JavaScriptBridge.eval(js, true)


static func prewarm_signaling_endpoint() -> void:
	if not OS.has_feature("web"):
		return
	var cfg := resolve_signaling_settings("")
	if not cfg.get("configured", false) or str(cfg.get("mode", "")) != "websocket":
		return
	var ws_url := str(cfg.get("url", "")).strip_edges()
	if ws_url.is_empty():
		return
	var http_url := ws_url.replace("wss://", "https://").replace("ws://", "http://")
	var escaped := http_url.replace("\\", "\\\\").replace("'", "\\'")
	JavaScriptBridge.eval("try{fetch('%s',{mode:'no-cors',cache:'no-store'}).catch(()=>{});}catch(e){}" % escaped, true)


static func _eval_web_string(expr: String) -> String:
	if not OS.has_feature("web"):
		return ""
	var res = JavaScriptBridge.eval(expr, true)
	return str(res) if res != null else ""
