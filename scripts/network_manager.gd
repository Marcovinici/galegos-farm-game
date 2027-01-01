class_name NetworkManager
extends Node
## Gerencia sessões Solo e Multiplayer (Host-Client até 8 jogadores):
## - Navegador (WebGL2) / Desktop com webrtc-native: WebRTCMultiplayerPeer + WebSocketPeer signaling
##   (compatível com micro-worker WebSocket e Supabase Realtime Broadcast) + STUN público.
## - Desktop local sem extensão webrtc-native: fallback automático para ENetMultiplayerPeer
##   com o mesmo fluxo de código de sala (GALEGO-XXXX), RPCs e desconexão para testes locais.

signal status_changed(message: String)
signal room_entered(room_code: String, is_host: bool, transport_label: String)
signal player_count_changed(count: int, max_players: int)
signal roster_updated(entries: Array)
signal peer_died_notice(peer_id: int, nickname: String, cause: String)
signal connection_failed(reason: String)
signal returned_to_menu(notice: String)

enum SessionMode { MENU, SOLO, MULTIPLAYER }

const REMOTE_PLAYER_SCENE := preload("res://scenes/player/remote_player.tscn")
const CONNECT_TIMEOUT_SEC := 24.0
const WS_ATTEMPT_TIMEOUT_SEC := 7.0
const MAX_SIGNALING_ATTEMPTS := 3
const SIGNALING_RETRY_DELAY_SEC := 0.8
const HEARTBEAT_INTERVAL_SEC := 20.0
const ROOM_CHARS := "ABCDEFGHJKLMNPQRSTUVWXYZ23456789"

@export var local_player_path: NodePath = NodePath("../Player")
@export var remote_players_root_path: NodePath = NodePath("../RemotePlayers")
@export var menu_camera_path: NodePath = NodePath("../MenuCamera")

var session_mode: SessionMode = SessionMode.MENU
var room_code: String = ""
var local_nickname: String = "Visitante"
var is_host: bool = false
var active_transport: String = ""

var _local_player: Node = null
var _remote_root: Node3D = null
var _vehicles_root: Node3D = null
var _menu_camera: Camera3D = null

var _ws: WebSocketPeer = null
var _ws_opened: bool = false
var _signaling_joined: bool = false
var _signaling_attempt: int = 0
var _ws_attempt_timer: float = 0.0
var _retry_delay_timer: float = -1.0
var _pending_override_url: String = ""
var _custom_code_forced: bool = false
var _signaling_mode: String = "websocket"
var _signaling_topic: String = ""
var _phx_ref: int = 1
var _heartbeat_timer: float = 0.0
var _connect_timer: float = 0.0
var _is_connecting: bool = false

var _rtc_peer: WebRTCMultiplayerPeer = null
var _rtc_connections: Dictionary = {} # peer_id -> WebRTCPeerConnection
var _remote_desc_set: Dictionary = {} # peer_id -> bool
var _pending_ice: Dictionary = {}     # peer_id -> Array[Dictionary]

# Supabase Broadcast precisa de handshake simples para atribuir peer_id
var _sb_client_token: String = ""
var _sb_next_peer_id: int = 2
var _sb_token_to_peer: Dictionary = {}
var _local_peer_id: int = 1

# Estado dos jogadores na sala: peer_id -> { "nickname", "pos", "yaw", "pitch", "state", "level", "hp", "alive", "has_shotgun" }
var _players_info: Dictionary = {}
var _remote_nodes: Dictionary = {} # peer_id -> RemotePlayer
var _world_bbq_states: Dictionary = {} # bbq_id -> bool
var _world_seat_occupants: Dictionary = {} # bench_id -> peer_id
var _vehicles: Dictionary = {} # vehicle_id -> BicycleVehicle / KayakVehicle
var _vehicle_seq: int = 0
var _sync_accum: float = 0.0
var _sync_interval: float = 1.0 / SignalingConfig.SYNC_RATE_HZ


func _ready() -> void:
	_local_player = get_node_or_null(local_player_path)
	_remote_root = get_node_or_null(remote_players_root_path) as Node3D
	_vehicles_root = get_node_or_null("../Vehicles") as Node3D
	if _vehicles_root == null and get_parent() != null:
		_vehicles_root = Node3D.new()
		_vehicles_root.name = "Vehicles"
		get_parent().call_deferred("add_child", _vehicles_root)
	_menu_camera = get_node_or_null(menu_camera_path) as Camera3D

	multiplayer.peer_connected.connect(_on_mp_peer_connected)
	multiplayer.peer_disconnected.connect(_on_mp_peer_disconnected)
	multiplayer.connected_to_server.connect(_on_mp_connected_to_server)
	multiplayer.connection_failed.connect(_on_mp_connection_failed)
	multiplayer.server_disconnected.connect(_on_mp_server_disconnected)

	_enter_menu_state("")
	if AvatarHelper.should_use_static_pose_cache():
		AvatarHelper.ensure_static_pose_cache(get_tree())


func _process(delta: float) -> void:
	if _retry_delay_timer > 0.0:
		_retry_delay_timer -= delta
		if _retry_delay_timer <= 0.0:
			_retry_delay_timer = -1.0
			if _is_connecting:
				_start_webrtc_session(is_host, _pending_override_url)

	if _ws != null:
		_poll_signaling(delta)

	if _is_connecting:
		_connect_timer += delta
		if _ws != null and not _signaling_joined:
			_ws_attempt_timer += delta
			if _ws_attempt_timer >= WS_ATTEMPT_TIMEOUT_SEC:
				_schedule_or_abort_signaling_retry("Tempo esgotado no servidor de signaling.")
				return
		if _connect_timer >= CONNECT_TIMEOUT_SEC:
			_abort_connection("Tempo esgotado ao conectar na sala. Verifique o código ou o servidor de signaling.")
			return

	if session_mode == SessionMode.MULTIPLAYER and multiplayer.multiplayer_peer != null:
		_sync_accum += delta
		if _sync_accum >= _sync_interval:
			_sync_accum = 0.0
			_send_local_player_state()
			_send_local_vehicle_state()

	if session_mode == SessionMode.SOLO or (session_mode == SessionMode.MULTIPLAYER and is_host):
		_check_idle_vehicle_despawn()


func sanitize_nickname(raw: String) -> String:
	var clean := raw.strip_edges()
	if clean.is_empty():
		return "Visitante"
	return clean.substr(0, 16)


func generate_room_code() -> String:
	var rng := RandomNumberGenerator.new()
	rng.randomize()
	var suffix := ""
	for _i in range(4):
		suffix += ROOM_CHARS[rng.randi_range(0, ROOM_CHARS.length() - 1)]
	return SignalingConfig.ROOM_PREFIX + suffix


func start_solo(nickname: String) -> void:
	_cleanup_network()
	local_nickname = sanitize_nickname(nickname)
	session_mode = SessionMode.SOLO
	room_code = ""
	is_host = true
	active_transport = "Solo"
	_players_info.clear()
	_players_info[1] = _make_player_entry(local_nickname, _get_spawn_position(0))
	_activate_local_gameplay(_get_spawn_position(0))
	SignalingConfig.update_web_room_query("")
	room_entered.emit("", true, "Solo")
	player_count_changed.emit(1, 1)
	_emit_roster_updated()


func create_room(nickname: String, custom_signaling_url: String = "", custom_code: String = "") -> void:
	_cleanup_network()
	local_nickname = sanitize_nickname(nickname)
	_custom_code_forced = not custom_code.strip_edges().is_empty()
	room_code = custom_code.strip_edges().to_upper()
	if room_code.is_empty():
		room_code = generate_room_code()
	is_host = true
	_local_peer_id = 1
	_players_info.clear()
	_pending_override_url = custom_signaling_url
	_signaling_attempt = 0
	_connect_timer = 0.0

	if _can_use_webrtc():
		_start_webrtc_session(true, custom_signaling_url)
	else:
		_start_enet_host()


func join_room(code: String, nickname: String, custom_signaling_url: String = "") -> void:
	var normalized := code.strip_edges().to_upper()
	if normalized.is_empty():
		connection_failed.emit("Digite um código de sala válido (ex.: GALEGO-AB12).")
		return

	_cleanup_network()
	local_nickname = sanitize_nickname(nickname)
	_custom_code_forced = true
	room_code = normalized
	is_host = false
	_players_info.clear()
	_pending_override_url = custom_signaling_url
	_signaling_attempt = 0
	_connect_timer = 0.0

	if _can_use_webrtc():
		_start_webrtc_session(false, custom_signaling_url)
	else:
		_start_enet_client()


func leave_to_menu(notice: String = "") -> void:
	if session_mode == SessionMode.MULTIPLAYER and is_host:
		# Avisa clientes antes de fechar a sala
		if multiplayer.multiplayer_peer != null:
			_rpc_room_closed.rpc("O Host encerrou a sala.")
		if _ws != null and _ws.get_ready_state() == WebSocketPeer.STATE_OPEN:
			if _signaling_mode == "supabase":
				_send_supabase_broadcast("host_closed", {"message": "O Host encerrou a sala."})
			else:
				_send_ws_json({"type": "host_closed"})
			_ws.poll()
	_cleanup_network()
	SignalingConfig.update_web_room_query("")
	_enter_menu_state(notice)


func get_player_count() -> int:
	return maxi(_players_info.size(), 1 if session_mode != SessionMode.MENU else 0)


# ==============================================================================
# TRANSPORTE WEBRTC + SIGNALING (WEBGL2 / NAVEGADOR E DESKTOP COM WEBRTC-NATIVE)
# ==============================================================================

func _can_use_webrtc() -> bool:
	if OS.has_feature("web"):
		return true
	if OS.get_cmdline_user_args().has("--force-enet"):
		return false
	# Em Desktop e Android nativo, WebRTC usa a GDExtension webrtc-native (WebRTCLibPeerConnection).
	return ClassDB.class_exists("WebRTCLibPeerConnection")


func _start_webrtc_session(as_host: bool, override_url: String) -> void:
	var cfg := SignalingConfig.resolve_signaling_settings(override_url)
	if not cfg.get("configured", false):
		connection_failed.emit(
			"Endpoint de signaling WebRTC não configurado. Informe a URL WebSocket ou configure scripts/signaling_config.gd."
		)
		return

	_signaling_mode = str(cfg["mode"])
	var url := str(cfg["url"])
	if _signaling_mode == "websocket":
		var scheme_end := url.find("://")
		var path_slash := url.find("/", scheme_end + 3) if scheme_end != -1 else -1
		if path_slash == -1 and not url.contains("?"):
			url += "/"
		elif path_slash == -1 and url.contains("?"):
			url = url.replace("?", "/?")
		var sep := "&" if url.contains("?") else "?"
		url = "%s%sroom=%s" % [url, sep, room_code.uri_encode()]

	_ws = WebSocketPeer.new()
	_ws_opened = false
	_signaling_joined = false
	_signaling_attempt += 1
	_ws_attempt_timer = 0.0
	_retry_delay_timer = -1.0
	_heartbeat_timer = 0.0
	_is_connecting = true
	active_transport = "WebRTC"

	if _signaling_attempt == 1:
		status_changed.emit("Conectando ao signaling (%s)..." % ("Supabase" if _signaling_mode == "supabase" else "WebSocket"))
	else:
		status_changed.emit("Reconectando ao servidor de sala (tentativa %d/%d)..." % [_signaling_attempt, MAX_SIGNALING_ATTEMPTS])
	var err := _ws.connect_to_url(url)
	if err != OK:
		_schedule_or_abort_signaling_retry("Não foi possível abrir WebSocket de signaling (%s)." % error_string(err))
		return

	if as_host:
		_sb_next_peer_id = 2
		_sb_token_to_peer.clear()
	else:
		_sb_client_token = str(Time.get_ticks_usec()) + "_" + str(randi())


func _poll_signaling(delta: float) -> void:
	_ws.poll()
	var st := _ws.get_ready_state()

	if st == WebSocketPeer.STATE_OPEN:
		if not _ws_opened:
			_ws_opened = true
			_on_signaling_open()

		_heartbeat_timer += delta
		if _heartbeat_timer >= HEARTBEAT_INTERVAL_SEC:
			_heartbeat_timer = 0.0
			if _signaling_mode == "supabase":
				_send_ws_json({"topic": "phoenix", "event": "heartbeat", "payload": {}, "ref": _next_phx_ref()})
			else:
				_send_ws_json({"type": "ping"})

		while _ws.get_available_packet_count() > 0:
			var raw := _ws.get_packet().get_string_from_utf8()
			var parsed = JSON.parse_string(raw)
			if parsed is Dictionary:
				_handle_signaling_packet(parsed as Dictionary)

	elif st == WebSocketPeer.STATE_CLOSED:
		var close_code := _ws.get_close_code()
		var close_reason := _ws.get_close_reason()
		var was_connecting := _is_connecting
		var was_joined := _signaling_joined
		print("[NetworkManager] WebSocket signaling fechado (code=%d, reason='%s', joined=%s, attempt=%d/%d)" % [
			close_code, close_reason, str(was_joined), _signaling_attempt, MAX_SIGNALING_ATTEMPTS
		])
		_ws = null
		_ws_opened = false
		if was_connecting and not was_joined:
			_schedule_or_abort_signaling_retry("Conexão com o servidor de signaling foi fechada. Verifique sua conexão.")
		elif was_connecting:
			_abort_connection("Conexão com o servidor de signaling foi fechada durante a negociação da sala.")


func _schedule_or_abort_signaling_retry(reason: String) -> void:
	if _ws != null:
		_ws.close()
		_ws = null
	_ws_opened = false
	_ws_attempt_timer = 0.0
	if _signaling_attempt < MAX_SIGNALING_ATTEMPTS:
		print("[NetworkManager] Falha no signaling (%s). Agendando tentativa %d/%d..." % [
			reason, _signaling_attempt + 1, MAX_SIGNALING_ATTEMPTS
		])
		status_changed.emit("Reconectando ao servidor de sala (tentativa %d/%d)..." % [
			_signaling_attempt + 1, MAX_SIGNALING_ATTEMPTS
		])
		_retry_delay_timer = SIGNALING_RETRY_DELAY_SEC
	else:
		_abort_connection(reason)


func _on_signaling_open() -> void:
	if _signaling_mode == "supabase":
		_signaling_topic = "realtime:galegos_" + room_code
		_send_ws_json({
			"topic": _signaling_topic,
			"event": "phx_join",
			"payload": {
				"config": {
					"broadcast": {"self": false, "ack": false},
					"presence": {"key": ""},
				}
			},
			"ref": _next_phx_ref(),
		})
	else:
		if is_host:
			status_changed.emit("Criando sala %s..." % room_code)
			_send_ws_json({"type": "create", "room": room_code})
		else:
			status_changed.emit("Entrando na sala %s..." % room_code)
			_send_ws_json({"type": "join", "room": room_code})


func _handle_signaling_packet(msg: Dictionary) -> void:
	if _signaling_mode == "supabase":
		_handle_supabase_packet(msg)
		return

	var mtype := str(msg.get("type", ""))
	match mtype:
		"joined":
			_signaling_joined = true
			_local_peer_id = int(msg.get("peer_id", 1))
			if is_host:
				_init_webrtc_host()
			else:
				_init_webrtc_client(_local_peer_id)
		"peer_joined":
			if is_host:
				var pid := int(msg.get("peer_id", 0))
				if pid > 1:
					_host_create_offer_for_peer(pid)
		"peer_left":
			if is_host:
				var pid := int(msg.get("peer_id", 0))
				_cleanup_rtc_peer(pid)
		"offer":
			if not is_host:
				var from_id := int(msg.get("from", 1))
				var data_dict: Dictionary = msg.get("data", {})
				_apply_remote_description(from_id, "offer", str(data_dict.get("sdp", "")))
		"answer":
			if is_host:
				var from_id := int(msg.get("from", 0))
				var data_dict: Dictionary = msg.get("data", {})
				_apply_remote_description(from_id, "answer", str(data_dict.get("sdp", "")))
		"ice":
			var from_id := int(msg.get("from", 1))
			var cand: Dictionary = msg.get("data", {})
			_apply_remote_ice(from_id, cand)
		"host_closed":
			if not is_host:
				leave_to_menu(str(msg.get("message", "O Host encerrou a sala.")))
		"room_full":
			_abort_connection(str(msg.get("message", "Sala lotada (máximo de 8 jogadores).")))
		"error":
			var err_msg := str(msg.get("message", "Erro no servidor de signaling."))
			if is_host and not _custom_code_forced and err_msg.contains("já existe") and _signaling_attempt < MAX_SIGNALING_ATTEMPTS:
				room_code = generate_room_code()
				_schedule_or_abort_signaling_retry(err_msg)
			else:
				_abort_connection(err_msg)


func _handle_supabase_packet(msg: Dictionary) -> void:
	var ev := str(msg.get("event", ""))
	if ev == "phx_reply":
		var payload: Dictionary = msg.get("payload", {})
		if str(payload.get("status", "")) == "ok" and str(msg.get("topic", "")) == _signaling_topic:
			_signaling_joined = true
			if is_host:
				_init_webrtc_host()
			else:
				status_changed.emit("Procurando Host da sala %s..." % room_code)
				_send_supabase_broadcast("hello", {"token": _sb_client_token})
		return

	if ev != "broadcast":
		return
	var outer: Dictionary = msg.get("payload", {})
	var b_event := str(outer.get("event", ""))
	var data: Dictionary = outer.get("payload", {})

	match b_event:
		"hello":
			if is_host:
				var token := str(data.get("token", ""))
				if token.is_empty():
					return
				if _players_info.size() + _rtc_connections.size() >= SignalingConfig.MAX_PLAYERS and not _sb_token_to_peer.has(token):
					_send_supabase_broadcast("room_full", {"token": token, "message": "Sala lotada (máx. 8 jogadores)."})
					return
				var pid: int = _sb_token_to_peer.get(token, 0)
				if pid == 0:
					pid = _sb_next_peer_id
					_sb_next_peer_id += 1
					_sb_token_to_peer[token] = pid
				_send_supabase_broadcast("peer_assign", {"token": token, "peer_id": pid})
				_host_create_offer_for_peer(pid)
		"peer_assign":
			if not is_host and str(data.get("token", "")) == _sb_client_token:
				_local_peer_id = int(data.get("peer_id", 2))
				_init_webrtc_client(_local_peer_id)
		"offer":
			if not is_host and int(data.get("to", 0)) == _local_peer_id:
				_apply_remote_description(1, "offer", str(data.get("sdp", "")))
		"answer":
			if is_host and int(data.get("to", 0)) == 1:
				var from_id := int(data.get("from", 0))
				_apply_remote_description(from_id, "answer", str(data.get("sdp", "")))
		"ice":
			var target_id := int(data.get("to", 0))
			if target_id == _local_peer_id:
				var from_id := int(data.get("from", 1))
				_apply_remote_ice(from_id, data)
		"host_closed":
			if not is_host:
				leave_to_menu(str(data.get("message", "O Host encerrou a sala.")))
		"room_full":
			if not is_host and str(data.get("token", "")) == _sb_client_token:
				_abort_connection(str(data.get("message", "Sala lotada (máx. 8 jogadores).")))


func _init_webrtc_host() -> void:
	_rtc_peer = WebRTCMultiplayerPeer.new()
	var err := _rtc_peer.create_server()
	if err != OK:
		_abort_connection("Falha ao criar servidor WebRTC (%s)." % error_string(err))
		return
	multiplayer.multiplayer_peer = _rtc_peer
	_is_connecting = false
	session_mode = SessionMode.MULTIPLAYER
	_players_info[1] = _make_player_entry(local_nickname, _get_spawn_position(0))
	_activate_local_gameplay(_get_spawn_position(0))
	SignalingConfig.update_web_room_query(room_code)
	room_entered.emit(room_code, true, "WebRTC")
	player_count_changed.emit(_players_info.size(), SignalingConfig.MAX_PLAYERS)
	_emit_roster_updated()
	print("[NetworkManager] Sala WebRTC criada como Host: %s" % room_code)


func _init_webrtc_client(peer_id: int) -> void:
	if _rtc_peer != null:
		return
	_rtc_peer = WebRTCMultiplayerPeer.new()
	var err := _rtc_peer.create_client(peer_id)
	if err != OK:
		_abort_connection("Falha ao iniciar cliente WebRTC (%s)." % error_string(err))
		return
	var conn := _create_rtc_connection(1)
	if conn == null:
		_abort_connection("Falha ao inicializar WebRTCPeerConnection.")
		return
	_rtc_peer.add_peer(conn, 1)
	multiplayer.multiplayer_peer = _rtc_peer
	status_changed.emit("Negociando conexão WebRTC com o Host...")


func _host_create_offer_for_peer(peer_id: int) -> void:
	if _rtc_peer == null:
		return
	if _players_info.size() >= SignalingConfig.MAX_PLAYERS:
		return
	var conn := _create_rtc_connection(peer_id)
	if conn == null:
		return
	_rtc_peer.add_peer(conn, peer_id)
	conn.create_offer()


func _create_rtc_connection(remote_peer_id: int) -> WebRTCPeerConnection:
	var conn := WebRTCPeerConnection.new()
	var err := conn.initialize(SignalingConfig.get_ice_servers_config())
	if err != OK:
		return null
	conn.session_description_created.connect(_on_rtc_session_description.bind(remote_peer_id, conn))
	conn.ice_candidate_created.connect(_on_rtc_ice_candidate.bind(remote_peer_id))
	_rtc_connections[remote_peer_id] = conn
	return conn


func _on_rtc_session_description(type: String, sdp: String, remote_peer_id: int, conn: WebRTCPeerConnection) -> void:
	conn.set_local_description(type, sdp)
	if _signaling_mode == "supabase":
		_send_supabase_broadcast(type, {"to": remote_peer_id, "from": _local_peer_id, "sdp": sdp})
	else:
		_send_ws_json({"type": type, "to": remote_peer_id, "data": {"type": type, "sdp": sdp}})


func _on_rtc_ice_candidate(media: String, index: int, cand_name: String, remote_peer_id: int) -> void:
	if cand_name.strip_edges().is_empty():
		return
	var cand_data := {"media": media, "index": index, "name": cand_name}
	if _signaling_mode == "supabase":
		cand_data["to"] = remote_peer_id
		cand_data["from"] = _local_peer_id
		_send_supabase_broadcast("ice", cand_data)
	else:
		_send_ws_json({"type": "ice", "to": remote_peer_id, "data": cand_data})


func _apply_remote_description(remote_peer_id: int, type: String, sdp: String) -> void:
	var conn: WebRTCPeerConnection = _rtc_connections.get(remote_peer_id)
	if conn == null or sdp.is_empty():
		return
	conn.set_remote_description(type, sdp)
	_remote_desc_set[remote_peer_id] = true
	if _pending_ice.has(remote_peer_id):
		var queued: Array = _pending_ice[remote_peer_id]
		for c in queued:
			var cname := str(c.get("name", ""))
			if not cname.strip_edges().is_empty():
				conn.add_ice_candidate(str(c.get("media", "")), int(c.get("index", 0)), cname)
		_pending_ice.erase(remote_peer_id)


func _apply_remote_ice(remote_peer_id: int, cand: Dictionary) -> void:
	var cname := str(cand.get("name", ""))
	if cname.strip_edges().is_empty():
		return
	var conn: WebRTCPeerConnection = _rtc_connections.get(remote_peer_id)
	if conn == null or not _remote_desc_set.get(remote_peer_id, false):
		var list: Array = _pending_ice.get(remote_peer_id, [])
		list.push_back(cand)
		_pending_ice[remote_peer_id] = list
		return
	conn.add_ice_candidate(str(cand.get("media", "")), int(cand.get("index", 0)), cname)


func _cleanup_rtc_peer(peer_id: int) -> void:
	if _rtc_connections.has(peer_id):
		var conn: WebRTCPeerConnection = _rtc_connections[peer_id]
		if conn != null:
			conn.close()
		_rtc_connections.erase(peer_id)
	_remote_desc_set.erase(peer_id)
	_pending_ice.erase(peer_id)
	if _rtc_peer != null and _rtc_peer.has_peer(peer_id):
		_rtc_peer.remove_peer(peer_id)


func _send_ws_json(payload: Dictionary) -> void:
	if _ws != null and _ws.get_ready_state() == WebSocketPeer.STATE_OPEN:
		_ws.send_text(JSON.stringify(payload))


func _send_supabase_broadcast(event_name: String, data: Dictionary) -> void:
	_send_ws_json({
		"topic": _signaling_topic,
		"event": "broadcast",
		"payload": {
			"type": "broadcast",
			"event": event_name,
			"payload": data,
		},
		"ref": _next_phx_ref(),
	})


func _next_phx_ref() -> String:
	_phx_ref += 1
	return str(_phx_ref)


# ==============================================================================
# FALLBACK ENET LOCAL (TESTES DESKTOP MULTI-INSTÂNCIA SEM EXTENSÃO WEBRTC-NATIVE)
# ==============================================================================

func _port_for_room(code: String) -> int:
	return SignalingConfig.LOCAL_ENET_BASE_PORT + (absi(code.hash()) % SignalingConfig.LOCAL_ENET_PORT_SPAN)


func _start_enet_host() -> void:
	var peer := ENetMultiplayerPeer.new()
	var port := _port_for_room(room_code)
	var err := peer.create_server(port, SignalingConfig.MAX_PLAYERS - 1)
	if err != OK:
		connection_failed.emit("Não foi possível criar sala local na porta %d (%s)." % [port, error_string(err)])
		return
	multiplayer.multiplayer_peer = peer
	active_transport = "LAN/Local"
	session_mode = SessionMode.MULTIPLAYER
	_players_info[1] = _make_player_entry(local_nickname, _get_spawn_position(0))
	_activate_local_gameplay(_get_spawn_position(0))
	room_entered.emit(room_code, true, active_transport)
	player_count_changed.emit(_players_info.size(), SignalingConfig.MAX_PLAYERS)
	_emit_roster_updated()
	print("[NetworkManager] Sala local ENet criada como Host: %s (porta %d)" % [room_code, port])


func _start_enet_client() -> void:
	var peer := ENetMultiplayerPeer.new()
	var port := _port_for_room(room_code)
	var err := peer.create_client("127.0.0.1", port)
	if err != OK:
		connection_failed.emit("Não foi possível iniciar conexão local (%s)." % error_string(err))
		return
	multiplayer.multiplayer_peer = peer
	active_transport = "LAN/Local"
	_is_connecting = true
	_connect_timer = 0.0
	status_changed.emit("Conectando à sala local %s (porta %d)..." % [room_code, port])


# ==============================================================================
# CALLBACKS DA MULTIPLAYERAPI E SINCRONIZAÇÃO DE JOGADORES
# ==============================================================================

func _on_mp_peer_connected(peer_id: int) -> void:
	if not is_host:
		return
	if _players_info.size() >= SignalingConfig.MAX_PLAYERS:
		_rpc_room_closed.rpc_id(peer_id, "Sala lotada (máximo de 8 jogadores).")
		return
	print("[NetworkManager] Peer conectado ao Host: %d" % peer_id)


func _on_mp_peer_disconnected(peer_id: int) -> void:
	print("[NetworkManager] Peer desconectado: %d" % peer_id)
	_cleanup_rtc_peer(peer_id)
	if is_host:
		_release_seats_of_peer(peer_id)
		_release_vehicle_seats_of_peer(peer_id)
		if _players_info.has(peer_id):
			_players_info.erase(peer_id)
			_despawn_remote_player(peer_id)
			_rpc_despawn_player.rpc(peer_id)
			player_count_changed.emit(_players_info.size(), SignalingConfig.MAX_PLAYERS)
			_emit_roster_updated()
	else:
		if peer_id == 1:
			call_deferred("leave_to_menu", "O Host encerrou a sala.")
		else:
			_players_info.erase(peer_id)
			_despawn_remote_player(peer_id)
			player_count_changed.emit(_players_info.size(), SignalingConfig.MAX_PLAYERS)
			_emit_roster_updated()


func _on_mp_connected_to_server() -> void:
	_is_connecting = false
	session_mode = SessionMode.MULTIPLAYER
	var my_id := multiplayer.get_unique_id()
	_local_peer_id = my_id
	print("[NetworkManager] Conectado ao Host! Meu peer_id = %d" % my_id)
	SignalingConfig.update_web_room_query(room_code)
	_rpc_register_player.rpc_id(1, local_nickname)


func _on_mp_connection_failed() -> void:
	_abort_connection("Não foi possível conectar à sala %s. Verifique o código." % room_code)


func _on_mp_server_disconnected() -> void:
	if session_mode == SessionMode.MULTIPLAYER or _is_connecting:
		call_deferred("leave_to_menu", "O Host encerrou a sala. Você voltou ao menu inicial.")


@rpc("any_peer", "reliable")
func _rpc_register_player(nickname: String) -> void:
	if not is_host:
		return
	var sender_id := multiplayer.get_remote_sender_id()
	if _players_info.size() >= SignalingConfig.MAX_PLAYERS and not _players_info.has(sender_id):
		_rpc_room_closed.rpc_id(sender_id, "Sala lotada (máximo de 8 jogadores).")
		return

	var clean_name := sanitize_nickname(nickname)
	var spawn_idx := _players_info.size()
	var spawn_pos := _get_spawn_position(spawn_idx)
	_players_info[sender_id] = _make_player_entry(clean_name, spawn_pos)

	# Envia ao novo cliente o spawn dele + todos os jogadores já existentes na sala + estado do cenário + veículos ativos
	_rpc_welcome_client.rpc_id(sender_id, room_code, spawn_pos, _players_info)
	_rpc_sync_world_interactions.rpc_id(sender_id, _world_bbq_states, _world_seat_occupants)
	_rpc_sync_vehicles.rpc_id(sender_id, _build_vehicles_snapshot())

	# Spawna o novo jogador no Host e anuncia aos demais clientes
	_spawn_remote_player(sender_id, clean_name, spawn_pos, 1, true, false)
	for existing_id in _players_info.keys():
		if existing_id != 1 and existing_id != sender_id:
			_rpc_spawn_player.rpc_id(existing_id, sender_id, clean_name, spawn_pos, 1)

	player_count_changed.emit(_players_info.size(), SignalingConfig.MAX_PLAYERS)
	_emit_roster_updated()
	print("[NetworkManager] Jogador '%s' (peer %d) entrou na sala %s (%d/%d)" % [
		clean_name, sender_id, room_code, _players_info.size(), SignalingConfig.MAX_PLAYERS
	])


@rpc("authority", "reliable")
func _rpc_welcome_client(confirmed_code: String, my_spawn: Vector3, roster: Dictionary) -> void:
	room_code = confirmed_code
	_players_info = roster.duplicate(true)
	var my_id := multiplayer.get_unique_id()
	_activate_local_gameplay(my_spawn)

	for pid_variant in _players_info.keys():
		var pid := int(pid_variant)
		if pid == my_id:
			continue
		var info: Dictionary = _players_info[pid_variant]
		_spawn_remote_player(
			pid,
			str(info.get("nickname", "Jogador")),
			info.get("pos", _get_spawn_position(0)),
			int(info.get("level", 1)),
			bool(info.get("alive", true)),
			bool(info.get("has_shotgun", false))
		)

	room_entered.emit(room_code, false, active_transport)
	player_count_changed.emit(_players_info.size(), SignalingConfig.MAX_PLAYERS)
	_emit_roster_updated()


@rpc("authority", "reliable")
func _rpc_spawn_player(peer_id: int, nickname: String, spawn_pos: Vector3, level: int = 1) -> void:
	if peer_id == multiplayer.get_unique_id():
		return
	_players_info[peer_id] = _make_player_entry(nickname, spawn_pos, level)
	_spawn_remote_player(peer_id, nickname, spawn_pos, level, true)
	player_count_changed.emit(_players_info.size(), SignalingConfig.MAX_PLAYERS)
	_emit_roster_updated()


@rpc("authority", "reliable")
func _rpc_despawn_player(peer_id: int) -> void:
	_players_info.erase(peer_id)
	_despawn_remote_player(peer_id)
	player_count_changed.emit(_players_info.size(), SignalingConfig.MAX_PLAYERS)
	_emit_roster_updated()


@rpc("authority", "reliable")
func _rpc_room_closed(reason: String) -> void:
	leave_to_menu(reason)


func _send_local_player_state() -> void:
	if _local_player == null:
		return
	var pos: Vector3 = _local_player.global_position
	var yaw: float = _local_player.rotation.y
	var pitch: float = _local_player.get_head_pitch() if _local_player.has_method("get_head_pitch") else 0.0
	var anim_state: int = _local_player.get_anim_state() if _local_player.has_method("get_anim_state") else 0

	if is_host:
		if _players_info.has(1):
			_players_info[1]["pos"] = pos
			_players_info[1]["yaw"] = yaw
			_players_info[1]["pitch"] = pitch
			_players_info[1]["state"] = anim_state
		if _players_info.size() > 1:
			_rpc_receive_state.rpc(1, pos, yaw, pitch, anim_state)
	else:
		_rpc_client_state.rpc_id(1, pos, yaw, pitch, anim_state)


@rpc("any_peer", "unreliable_ordered")
func _rpc_client_state(pos: Vector3, yaw: float, pitch: float, anim_state: int) -> void:
	if not is_host:
		return
	var sender_id := multiplayer.get_remote_sender_id()
	if not _players_info.has(sender_id):
		return
	_players_info[sender_id]["pos"] = pos
	_players_info[sender_id]["yaw"] = yaw
	_players_info[sender_id]["pitch"] = pitch
	_players_info[sender_id]["state"] = anim_state

	_apply_remote_state(sender_id, pos, yaw, pitch, anim_state)

	# Relé estrela Host -> demais clientes
	for pid_variant in _players_info.keys():
		var pid := int(pid_variant)
		if pid != 1 and pid != sender_id:
			_rpc_receive_state.rpc_id(pid, sender_id, pos, yaw, pitch, anim_state)


@rpc("authority", "unreliable_ordered")
func _rpc_receive_state(peer_id: int, pos: Vector3, yaw: float, pitch: float, anim_state: int) -> void:
	if peer_id == multiplayer.get_unique_id():
		return
	if _players_info.has(peer_id):
		_players_info[peer_id]["pos"] = pos
	_apply_remote_state(peer_id, pos, yaw, pitch, anim_state)


# ==============================================================================
# SOBREVIVÊNCIA, DANO UNIFICADO, MORTE E RESPAWN (SOLO + MULTIPLAYER / ETAPA 5)
# ==============================================================================

func get_local_peer_id() -> int:
	if session_mode == SessionMode.MULTIPLAYER and multiplayer.multiplayer_peer != null:
		return multiplayer.get_unique_id()
	return 1


func get_scoreboard_entries() -> Array[Dictionary]:
	var my_id := get_local_peer_id()
	var list: Array[Dictionary] = []
	for pid_variant in _players_info.keys():
		var pid := int(pid_variant)
		var info: Dictionary = _players_info[pid_variant]
		list.append({
			"peer_id": pid,
			"nickname": str(info.get("nickname", "Jogador")),
			"level": maxi(int(info.get("level", 1)), 1),
			"alive": bool(info.get("alive", true)),
			"is_local": pid == my_id,
		})
	list.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		var la := int(a["level"])
		var lb := int(b["level"])
		if la != lb:
			return la > lb
		return str(a["nickname"]).to_lower() < str(b["nickname"]).to_lower()
	)
	return list


func pick_safe_farm_respawn_position() -> Vector3:
	# 4 pontos internos livres de móveis/paredes dentro da Galego's Farm (piso em y=16.85)
	var points: Array[Vector3] = [
		Vector3(-53.0, 16.95, -151.8), # Hall de entrada
		Vector3(-51.0, 16.95, -153.4), # Sala de estar
		Vector3(-53.0, 16.95, -158.0), # Corredor central
		Vector3(-56.6, 16.95, -150.0), # Cozinha (área aberta)
	]
	var occupied: Array[Vector3] = []
	for node in _remote_nodes.values():
		if is_instance_valid(node) and node is Node3D:
			occupied.append((node as Node3D).global_position)

	var clear_points: Array[Vector3] = []
	for p in points:
		var is_clear := true
		for occ in occupied:
			if Vector2(p.x - occ.x, p.z - occ.z).length() < 1.8:
				is_clear = false
				break
		if is_clear:
			clear_points.append(p)

	var rng := RandomNumberGenerator.new()
	rng.randomize()
	if not clear_points.is_empty():
		return clear_points[rng.randi_range(0, clear_points.size() - 1)]
	return points[rng.randi_range(0, points.size() - 1)]


func request_hit_peer(target_peer_id: int, region: String, cause: String = "Acerto") -> void:
	var dmg := PlayerSurvival.get_damage_for_region(region)
	request_damage_peer(target_peer_id, dmg, cause)


func request_damage_peer(target_peer_id: int, amount: float, cause: String = "Dano") -> void:
	if amount <= 0.0:
		return
	var my_id := get_local_peer_id()
	if target_peer_id == my_id:
		_apply_local_damage(amount, cause)
		return
	if session_mode != SessionMode.MULTIPLAYER or multiplayer.multiplayer_peer == null:
		return
	if is_host:
		if _players_info.has(target_peer_id):
			_rpc_apply_damage.rpc_id(target_peer_id, amount, cause)
	else:
		_rpc_request_damage.rpc_id(1, target_peer_id, amount, cause)


func notify_local_status(new_level: int, new_hp: float, alive: bool) -> void:
	var my_id := get_local_peer_id()
	if _players_info.has(my_id):
		_players_info[my_id]["level"] = maxi(new_level, 1)
		_players_info[my_id]["hp"] = clampf(new_hp, 0.0, PlayerSurvival.MAX_HP)
		_players_info[my_id]["alive"] = alive
	_emit_roster_updated()

	if session_mode != SessionMode.MULTIPLAYER or multiplayer.multiplayer_peer == null:
		return
	if is_host:
		if _players_info.size() > 1:
			_rpc_player_status_updated.rpc(1, maxi(new_level, 1), alive)
	else:
		_rpc_report_status.rpc_id(1, maxi(new_level, 1), new_hp, alive)


func notify_local_death(cause: String) -> void:
	var my_id := get_local_peer_id()
	if _players_info.has(my_id):
		_players_info[my_id]["level"] = 1
		_players_info[my_id]["hp"] = 0.0
		_players_info[my_id]["alive"] = false
		_players_info[my_id]["has_shotgun"] = false
	_release_seats_of_peer(my_id)
	_release_vehicle_seats_of_peer(my_id)
	_emit_roster_updated()

	if session_mode != SessionMode.MULTIPLAYER or multiplayer.multiplayer_peer == null:
		return
	if is_host:
		if _players_info.size() > 1:
			_rpc_player_died.rpc(1, local_nickname, cause)
			_rpc_player_status_updated.rpc(1, 1, false)
			_rpc_player_equipment.rpc(1, false)
	else:
		_rpc_report_death.rpc_id(1, cause)


func notify_local_respawn(spawn_pos: Vector3) -> void:
	var my_id := get_local_peer_id()
	if _players_info.has(my_id):
		_players_info[my_id]["level"] = 1
		_players_info[my_id]["hp"] = PlayerSurvival.MAX_HP
		_players_info[my_id]["alive"] = true
		_players_info[my_id]["pos"] = spawn_pos
	_emit_roster_updated()

	if session_mode != SessionMode.MULTIPLAYER or multiplayer.multiplayer_peer == null:
		return
	if is_host:
		if _players_info.size() > 1:
			_rpc_player_respawned.rpc(1, spawn_pos)
			_rpc_player_status_updated.rpc(1, 1, true)
	else:
		_rpc_report_respawn.rpc_id(1, spawn_pos)


func _apply_local_damage(amount: float, cause: String) -> void:
	if _local_player != null and _local_player.has_method("get_survival"):
		var surv: PlayerSurvival = _local_player.get_survival()
		if surv != null:
			surv.apply_damage(amount, cause)


@rpc("any_peer", "reliable")
func _rpc_request_damage(target_peer_id: int, amount: float, cause: String) -> void:
	if not is_host:
		return
	var clamped_amount := clampf(amount, 0.0, PlayerSurvival.MAX_HP)
	if clamped_amount <= 0.0 or not _players_info.has(target_peer_id):
		return
	if target_peer_id == 1:
		_apply_local_damage(clamped_amount, cause)
	else:
		_rpc_apply_damage.rpc_id(target_peer_id, clamped_amount, cause)


@rpc("authority", "reliable")
func _rpc_apply_damage(amount: float, cause: String) -> void:
	_apply_local_damage(amount, cause)


@rpc("any_peer", "reliable")
func _rpc_report_status(new_level: int, new_hp: float, alive: bool) -> void:
	if not is_host:
		return
	var sender_id := multiplayer.get_remote_sender_id()
	if not _players_info.has(sender_id):
		return
	var clean_level := maxi(new_level, 1)
	_players_info[sender_id]["level"] = clean_level
	_players_info[sender_id]["hp"] = clampf(new_hp, 0.0, PlayerSurvival.MAX_HP)
	_players_info[sender_id]["alive"] = alive
	_apply_remote_status(sender_id, clean_level, alive)
	_emit_roster_updated()
	for pid_variant in _players_info.keys():
		var pid := int(pid_variant)
		if pid != 1 and pid != sender_id:
			_rpc_player_status_updated.rpc_id(pid, sender_id, clean_level, alive)


@rpc("authority", "reliable")
func _rpc_player_status_updated(peer_id: int, new_level: int, alive: bool) -> void:
	var clean_level := maxi(new_level, 1)
	if _players_info.has(peer_id):
		_players_info[peer_id]["level"] = clean_level
		_players_info[peer_id]["alive"] = alive
	if peer_id != get_local_peer_id():
		_apply_remote_status(peer_id, clean_level, alive)
	_emit_roster_updated()


@rpc("any_peer", "reliable")
func _rpc_report_death(cause: String) -> void:
	if not is_host:
		return
	var sender_id := multiplayer.get_remote_sender_id()
	if not _players_info.has(sender_id):
		return
	var nick := str(_players_info[sender_id].get("nickname", "Jogador"))
	_players_info[sender_id]["level"] = 1
	_players_info[sender_id]["hp"] = 0.0
	_players_info[sender_id]["alive"] = false
	_players_info[sender_id]["has_shotgun"] = false
	_release_seats_of_peer(sender_id)
	_release_vehicle_seats_of_peer(sender_id)
	_apply_remote_status(sender_id, 1, false)
	_apply_remote_equipment(sender_id, false)
	_emit_roster_updated()
	peer_died_notice.emit(sender_id, nick, cause)
	for pid_variant in _players_info.keys():
		var pid := int(pid_variant)
		if pid != 1 and pid != sender_id:
			_rpc_player_died.rpc_id(pid, sender_id, nick, cause)
			_rpc_player_status_updated.rpc_id(pid, sender_id, 1, false)
			_rpc_player_equipment.rpc_id(pid, sender_id, false)


@rpc("authority", "reliable")
func _rpc_player_died(peer_id: int, nickname: String, cause: String) -> void:
	if _players_info.has(peer_id):
		_players_info[peer_id]["level"] = 1
		_players_info[peer_id]["alive"] = false
		_players_info[peer_id]["has_shotgun"] = false
	if peer_id != get_local_peer_id():
		_apply_remote_status(peer_id, 1, false)
		_apply_remote_equipment(peer_id, false)
		peer_died_notice.emit(peer_id, nickname, cause)
	_emit_roster_updated()


@rpc("any_peer", "reliable")
func _rpc_report_respawn(spawn_pos: Vector3) -> void:
	if not is_host:
		return
	var sender_id := multiplayer.get_remote_sender_id()
	if not _players_info.has(sender_id):
		return
	_players_info[sender_id]["level"] = 1
	_players_info[sender_id]["hp"] = PlayerSurvival.MAX_HP
	_players_info[sender_id]["alive"] = true
	_players_info[sender_id]["pos"] = spawn_pos
	_apply_remote_respawn(sender_id, spawn_pos)
	_emit_roster_updated()
	for pid_variant in _players_info.keys():
		var pid := int(pid_variant)
		if pid != 1 and pid != sender_id:
			_rpc_player_respawned.rpc_id(pid, sender_id, spawn_pos)


@rpc("authority", "reliable")
func _rpc_player_respawned(peer_id: int, spawn_pos: Vector3) -> void:
	if _players_info.has(peer_id):
		_players_info[peer_id]["level"] = 1
		_players_info[peer_id]["alive"] = true
		_players_info[peer_id]["pos"] = spawn_pos
	if peer_id != get_local_peer_id():
		_apply_remote_respawn(peer_id, spawn_pos)
	_emit_roster_updated()


func _make_player_entry(nickname: String, spawn_pos: Vector3, level: int = 1) -> Dictionary:
	return {
		"nickname": nickname,
		"pos": spawn_pos,
		"yaw": 0.0,
		"pitch": 0.0,
		"state": 0,
		"level": maxi(level, 1),
		"hp": PlayerSurvival.MAX_HP,
		"alive": true,
		"has_shotgun": false,
	}


# ==============================================================================
# SUBETAPA 5A: INTERAÇÕES DO CENÁRIO (BANCOS, CHURRASQUEIRA E ESPINGARDA)
# ==============================================================================

func request_sit_bench(bench_id: String) -> void:
	var bench := WorldInteractions.get_bench(bench_id)
	if bench == null:
		return
	var my_id := get_local_peer_id()
	if session_mode != SessionMode.MULTIPLAYER or multiplayer.multiplayer_peer == null:
		_release_seats_of_peer(my_id)
		_set_bench_occupant_local(bench_id, my_id)
		if _local_player != null and _local_player.has_method("enter_bench_seat"):
			_local_player.enter_bench_seat(bench)
		return
	if is_host:
		_host_try_sit_bench(1, bench_id)
	else:
		_rpc_request_sit_bench.rpc_id(1, bench_id)


func request_stand_bench(bench_id: String) -> void:
	var my_id := get_local_peer_id()
	if session_mode != SessionMode.MULTIPLAYER or multiplayer.multiplayer_peer == null:
		if int(_world_seat_occupants.get(bench_id, 0)) == my_id:
			_set_bench_occupant_local(bench_id, 0)
		return
	if is_host:
		if int(_world_seat_occupants.get(bench_id, 0)) == 1:
			_set_bench_occupant_local(bench_id, 0)
			if _players_info.size() > 1:
				_rpc_seat_state.rpc(bench_id, 0)
	else:
		_rpc_request_stand_bench.rpc_id(1, bench_id)


func request_toggle_bbq(bbq_id: String) -> void:
	var bbq := WorldInteractions.get_bbq(bbq_id)
	if bbq == null:
		return
	if session_mode != SessionMode.MULTIPLAYER or multiplayer.multiplayer_peer == null:
		var next_lit := not bbq.is_lit
		_world_bbq_states[bbq_id] = next_lit
		bbq.set_lit(next_lit)
		return
	if is_host:
		var next_lit := not bool(_world_bbq_states.get(bbq_id, bbq.is_lit))
		_world_bbq_states[bbq_id] = next_lit
		bbq.set_lit(next_lit)
		if _players_info.size() > 1:
			_rpc_bbq_state.rpc(bbq_id, next_lit)
	else:
		_rpc_request_toggle_bbq.rpc_id(1, bbq_id)


func notify_local_equipment(has_shotgun: bool) -> void:
	var my_id := get_local_peer_id()
	if _players_info.has(my_id):
		_players_info[my_id]["has_shotgun"] = has_shotgun
	if session_mode != SessionMode.MULTIPLAYER or multiplayer.multiplayer_peer == null:
		return
	if is_host:
		if _players_info.size() > 1:
			_rpc_player_equipment.rpc(1, has_shotgun)
	else:
		_rpc_report_equipment.rpc_id(1, has_shotgun)


func notify_local_shot(muzzle_pos: Vector3, hit_pos: Vector3) -> void:
	if session_mode != SessionMode.MULTIPLAYER or multiplayer.multiplayer_peer == null:
		return
	if is_host:
		if _players_info.size() > 1:
			_rpc_player_shot.rpc(1, muzzle_pos, hit_pos)
	else:
		_rpc_report_shot.rpc_id(1, muzzle_pos, hit_pos)


func _host_try_sit_bench(peer_id: int, bench_id: String) -> void:
	var bench := WorldInteractions.get_bench(bench_id)
	if bench == null:
		return
	var cur := int(_world_seat_occupants.get(bench_id, 0))
	if cur > 0 and cur != peer_id:
		return
	_release_seats_of_peer(peer_id)
	_set_bench_occupant_local(bench_id, peer_id)
	if peer_id == 1 and _local_player != null and _local_player.has_method("enter_bench_seat"):
		_local_player.enter_bench_seat(bench)
	if _players_info.size() > 1:
		_rpc_seat_state.rpc(bench_id, peer_id)


func _release_seats_of_peer(peer_id: int) -> void:
	if peer_id <= 0:
		return
	for bench_id_variant in _world_seat_occupants.keys():
		var bench_id := str(bench_id_variant)
		if int(_world_seat_occupants[bench_id]) == peer_id:
			_set_bench_occupant_local(bench_id, 0)
			if is_host and session_mode == SessionMode.MULTIPLAYER and multiplayer.multiplayer_peer != null and _players_info.size() > 1:
				_rpc_seat_state.rpc(bench_id, 0)


func _set_bench_occupant_local(bench_id: String, peer_id: int) -> void:
	if peer_id <= 0:
		_world_seat_occupants.erase(bench_id)
	else:
		_world_seat_occupants[bench_id] = peer_id
	var bench := WorldInteractions.get_bench(bench_id)
	if bench != null:
		bench.set_occupant(peer_id)


func _reset_world_interactions_visuals() -> void:
	_world_bbq_states.clear()
	_world_seat_occupants.clear()
	for bbq in WorldInteractions.get_all_bbqs().values():
		if is_instance_valid(bbq) and bbq is InteractiveBBQ:
			(bbq as InteractiveBBQ).set_lit(false)
	for bench in WorldInteractions.get_all_benches().values():
		if is_instance_valid(bench) and bench is InteractiveBench:
			(bench as InteractiveBench).set_occupant(0)


@rpc("authority", "reliable")
func _rpc_sync_world_interactions(bbq_states: Dictionary, seat_occupants: Dictionary) -> void:
	_reset_world_interactions_visuals()
	for bbq_id_v in bbq_states.keys():
		var bbq_id := str(bbq_id_v)
		var lit := bool(bbq_states[bbq_id_v])
		_world_bbq_states[bbq_id] = lit
		var bbq := WorldInteractions.get_bbq(bbq_id)
		if bbq != null:
			bbq.set_lit(lit)
	for bench_id_v in seat_occupants.keys():
		var bench_id := str(bench_id_v)
		var pid := int(seat_occupants[bench_id_v])
		_set_bench_occupant_local(bench_id, pid)


@rpc("any_peer", "reliable")
func _rpc_request_sit_bench(bench_id: String) -> void:
	if not is_host:
		return
	var sender_id := multiplayer.get_remote_sender_id()
	if not _players_info.has(sender_id):
		return
	_host_try_sit_bench(sender_id, bench_id)


@rpc("any_peer", "reliable")
func _rpc_request_stand_bench(bench_id: String) -> void:
	if not is_host:
		return
	var sender_id := multiplayer.get_remote_sender_id()
	if int(_world_seat_occupants.get(bench_id, 0)) == sender_id:
		_set_bench_occupant_local(bench_id, 0)
		if _players_info.size() > 1:
			_rpc_seat_state.rpc(bench_id, 0)


@rpc("authority", "reliable")
func _rpc_seat_state(bench_id: String, occupant_peer_id: int) -> void:
	_set_bench_occupant_local(bench_id, occupant_peer_id)
	if occupant_peer_id == get_local_peer_id() and occupant_peer_id > 0:
		var bench := WorldInteractions.get_bench(bench_id)
		if bench != null and _local_player != null and _local_player.has_method("enter_bench_seat"):
			_local_player.enter_bench_seat(bench)


@rpc("any_peer", "reliable")
func _rpc_request_toggle_bbq(bbq_id: String) -> void:
	if not is_host:
		return
	var bbq := WorldInteractions.get_bbq(bbq_id)
	if bbq == null:
		return
	var next_lit := not bool(_world_bbq_states.get(bbq_id, bbq.is_lit))
	_world_bbq_states[bbq_id] = next_lit
	bbq.set_lit(next_lit)
	if _players_info.size() > 1:
		_rpc_bbq_state.rpc(bbq_id, next_lit)


@rpc("authority", "reliable")
func _rpc_bbq_state(bbq_id: String, lit: bool) -> void:
	_world_bbq_states[bbq_id] = lit
	var bbq := WorldInteractions.get_bbq(bbq_id)
	if bbq != null:
		bbq.set_lit(lit)


@rpc("any_peer", "reliable")
func _rpc_report_equipment(has_shotgun: bool) -> void:
	if not is_host:
		return
	var sender_id := multiplayer.get_remote_sender_id()
	if not _players_info.has(sender_id):
		return
	_players_info[sender_id]["has_shotgun"] = has_shotgun
	_apply_remote_equipment(sender_id, has_shotgun)
	for pid_variant in _players_info.keys():
		var pid := int(pid_variant)
		if pid != 1 and pid != sender_id:
			_rpc_player_equipment.rpc_id(pid, sender_id, has_shotgun)


@rpc("authority", "reliable")
func _rpc_player_equipment(peer_id: int, has_shotgun: bool) -> void:
	if _players_info.has(peer_id):
		_players_info[peer_id]["has_shotgun"] = has_shotgun
	if peer_id != get_local_peer_id():
		_apply_remote_equipment(peer_id, has_shotgun)


@rpc("any_peer", "unreliable")
func _rpc_report_shot(muzzle_pos: Vector3, hit_pos: Vector3) -> void:
	if not is_host:
		return
	var sender_id := multiplayer.get_remote_sender_id()
	if not _players_info.has(sender_id):
		return
	_apply_remote_shot(sender_id, muzzle_pos, hit_pos)
	for pid_variant in _players_info.keys():
		var pid := int(pid_variant)
		if pid != 1 and pid != sender_id:
			_rpc_player_shot.rpc_id(pid, sender_id, muzzle_pos, hit_pos)


@rpc("authority", "unreliable")
func _rpc_player_shot(peer_id: int, muzzle_pos: Vector3, hit_pos: Vector3) -> void:
	if peer_id != get_local_peer_id():
		_apply_remote_shot(peer_id, muzzle_pos, hit_pos)


func _apply_remote_equipment(peer_id: int, has_shotgun: bool) -> void:
	var node = _remote_nodes.get(peer_id)
	if node != null and is_instance_valid(node) and node.has_method("set_has_shotgun"):
		node.set_has_shotgun(has_shotgun)


func _apply_remote_shot(peer_id: int, muzzle_pos: Vector3, hit_pos: Vector3) -> void:
	var node = _remote_nodes.get(peer_id)
	if node != null and is_instance_valid(node) and node.has_method("play_remote_shot"):
		node.play_remote_shot(muzzle_pos, hit_pos)


# ==============================================================================
# SUBETAPA 5B: VEÍCULOS (BICICLETA COM GARUPA E CAIAQUE — SOLO + MULTIPLAYER)
# ==============================================================================

func get_active_vehicles() -> Dictionary:
	return _vehicles


func request_spawn_vehicle(vehicle_type: String, pos: Vector3, yaw: float) -> void:
	if vehicle_type != "bike" and vehicle_type != "kayak":
		return
	var my_id := get_local_peer_id()
	if session_mode != SessionMode.MULTIPLAYER or multiplayer.multiplayer_peer == null:
		_host_spawn_vehicle(my_id, vehicle_type, pos, yaw)
		return
	if is_host:
		_host_spawn_vehicle(1, vehicle_type, pos, yaw)
	else:
		_rpc_request_spawn_vehicle.rpc_id(1, vehicle_type, pos, yaw)


func request_enter_vehicle(vehicle_id: String, role: String) -> void:
	var my_id := get_local_peer_id()
	if session_mode != SessionMode.MULTIPLAYER or multiplayer.multiplayer_peer == null:
		_host_enter_vehicle(my_id, vehicle_id, role)
		return
	if is_host:
		_host_enter_vehicle(1, vehicle_id, role)
	else:
		_rpc_request_enter_vehicle.rpc_id(1, vehicle_id, role)


func request_exit_vehicle(vehicle_id: String) -> void:
	var my_id := get_local_peer_id()
	if session_mode != SessionMode.MULTIPLAYER or multiplayer.multiplayer_peer == null:
		_host_exit_vehicle(my_id, vehicle_id)
		return
	if is_host:
		_host_exit_vehicle(1, vehicle_id)
	else:
		_rpc_request_exit_vehicle.rpc_id(1, vehicle_id)


func request_dismount_all_from_vehicle(vehicle_id: String) -> void:
	if session_mode != SessionMode.MULTIPLAYER or multiplayer.multiplayer_peer == null:
		_dismount_all_local(vehicle_id)
		return
	if is_host:
		_dismount_all_local(vehicle_id)
		if _players_info.size() > 1:
			_rpc_vehicle_dismount_all.rpc(vehicle_id)
	else:
		_dismount_all_local(vehicle_id)
		_rpc_request_dismount_all.rpc_id(1, vehicle_id)


func _host_spawn_vehicle(owner_pid: int, vtype: String, pos: Vector3, yaw: float) -> void:
	# Regra: máximo 1 bicicleta e 1 caiaque ativos por jogador (ao pegar outro, o anterior some)
	_despawn_owner_vehicle_of_type(owner_pid, vtype)
	_vehicle_seq += 1
	var vid := "%s_%d_%d" % [vtype, owner_pid, _vehicle_seq]
	_spawn_vehicle_local(vid, vtype, owner_pid, pos, yaw)
	if session_mode == SessionMode.MULTIPLAYER and is_host and multiplayer.multiplayer_peer != null and _players_info.size() > 1:
		_rpc_spawn_vehicle.rpc(vid, vtype, owner_pid, pos, yaw)


func _despawn_owner_vehicle_of_type(owner_pid: int, vtype: String) -> void:
	var to_remove: Array[String] = []
	for vid_v in _vehicles.keys():
		var vid := str(vid_v)
		var v = _vehicles[vid]
		if is_instance_valid(v) and int(v.owner_peer_id) == owner_pid and str(v.vehicle_type) == vtype:
			to_remove.append(vid)
	for vid in to_remove:
		_despawn_vehicle_local(vid)
		if session_mode == SessionMode.MULTIPLAYER and is_host and multiplayer.multiplayer_peer != null and _players_info.size() > 1:
			_rpc_despawn_vehicle.rpc(vid)


func _spawn_vehicle_local(vid: String, vtype: String, owner_pid: int, pos: Vector3, yaw: float) -> Node:
	if _vehicles_root == null:
		return null
	if _vehicles.has(vid):
		_despawn_vehicle_local(vid)
	var v: Node = BicycleVehicle.new() if vtype == "bike" else KayakVehicle.new()
	v.name = "Vehicle_" + vid
	_vehicles_root.add_child(v)
	v.setup(vid, owner_pid, pos, yaw)
	_vehicles[vid] = v
	return v


func _despawn_vehicle_local(vid: String) -> void:
	if not _vehicles.has(vid):
		return
	var v = _vehicles[vid]
	_vehicles.erase(vid)
	if is_instance_valid(v):
		_detach_remote_from_vehicle(int(v.driver_peer_id))
		_detach_remote_from_vehicle(int(v.passenger_peer_id))
		if _local_player != null and _local_player.has_method("get_active_vehicle") and _local_player.get_active_vehicle() == v:
			_local_player.exit_vehicle(false)
		v.queue_free()


func _host_enter_vehicle(peer_id: int, vid: String, role: String) -> void:
	var v = _vehicles.get(vid)
	if v == null or not is_instance_valid(v):
		return
	var clean_role := "driver"
	if v is BicycleVehicle and role == "passenger":
		clean_role = "passenger"

	if clean_role == "driver":
		if int(v.driver_peer_id) > 0 and int(v.driver_peer_id) != peer_id:
			return
	else:
		if int(v.passenger_peer_id) > 0 and int(v.passenger_peer_id) != peer_id:
			return

	_release_seats_of_peer(peer_id)
	_release_vehicle_seats_of_peer(peer_id)
	_apply_vehicle_seat_local(vid, clean_role, peer_id)
	if session_mode == SessionMode.MULTIPLAYER and is_host and multiplayer.multiplayer_peer != null and _players_info.size() > 1:
		_rpc_vehicle_seat.rpc(vid, clean_role, peer_id)


func _host_exit_vehicle(peer_id: int, vid: String) -> void:
	var v = _vehicles.get(vid)
	if v == null or not is_instance_valid(v):
		return
	if int(v.driver_peer_id) == peer_id:
		_apply_vehicle_seat_local(vid, "driver", 0)
		if session_mode == SessionMode.MULTIPLAYER and is_host and multiplayer.multiplayer_peer != null and _players_info.size() > 1:
			_rpc_vehicle_seat.rpc(vid, "driver", 0)
	if int(v.passenger_peer_id) == peer_id:
		_apply_vehicle_seat_local(vid, "passenger", 0)
		if session_mode == SessionMode.MULTIPLAYER and is_host and multiplayer.multiplayer_peer != null and _players_info.size() > 1:
			_rpc_vehicle_seat.rpc(vid, "passenger", 0)


func _apply_vehicle_seat_local(vid: String, role: String, peer_id: int) -> void:
	var v = _vehicles.get(vid)
	if v == null or not is_instance_valid(v):
		return
	var prev_pid := int(v.passenger_peer_id) if role == "passenger" else int(v.driver_peer_id)
	if prev_pid > 0 and prev_pid != peer_id:
		_detach_remote_from_vehicle(prev_pid)

	if role == "passenger":
		v.passenger_peer_id = peer_id
	else:
		v.driver_peer_id = peer_id
	v.idle_timer = 0.0

	var my_id := get_local_peer_id()
	if peer_id == my_id and peer_id > 0:
		if _local_player != null and _local_player.has_method("enter_vehicle"):
			_local_player.enter_vehicle(v, role)
	elif peer_id > 0:
		_attach_remote_to_vehicle(peer_id, v, role)


func _attach_remote_to_vehicle(peer_id: int, vehicle: Node, role: String) -> void:
	var node = _remote_nodes.get(peer_id)
	if node != null and is_instance_valid(node) and node.has_method("attach_to_vehicle"):
		node.attach_to_vehicle(vehicle, role)


func _detach_remote_from_vehicle(peer_id: int) -> void:
	if peer_id <= 0:
		return
	var node = _remote_nodes.get(peer_id)
	if node != null and is_instance_valid(node) and node.has_method("detach_from_vehicle"):
		node.detach_from_vehicle()


func _sync_remote_attachment_for_peer(peer_id: int) -> void:
	for v in _vehicles.values():
		if not is_instance_valid(v):
			continue
		if int(v.driver_peer_id) == peer_id:
			_attach_remote_to_vehicle(peer_id, v, "driver")
			return
		if int(v.passenger_peer_id) == peer_id:
			_attach_remote_to_vehicle(peer_id, v, "passenger")
			return


func _dismount_all_local(vid: String) -> void:
	var v = _vehicles.get(vid)
	if v == null or not is_instance_valid(v):
		return
	var my_id := get_local_peer_id()
	var old_driver := int(v.driver_peer_id)
	var old_pass := int(v.passenger_peer_id)
	var was_me := (old_driver == my_id or old_pass == my_id)
	v.driver_peer_id = 0
	v.passenger_peer_id = 0
	_detach_remote_from_vehicle(old_driver)
	_detach_remote_from_vehicle(old_pass)
	if was_me and _local_player != null and _local_player.has_method("exit_vehicle"):
		_local_player.exit_vehicle(false)


func _release_vehicle_seats_of_peer(peer_id: int) -> void:
	if peer_id <= 0:
		return
	for vid_v in _vehicles.keys():
		var vid := str(vid_v)
		_host_exit_vehicle(peer_id, vid)


func _check_idle_vehicle_despawn() -> void:
	var expired: Array[String] = []
	for vid_v in _vehicles.keys():
		var vid := str(vid_v)
		var v = _vehicles[vid]
		if not is_instance_valid(v):
			expired.append(vid)
			continue
		var limit := BicycleVehicle.IDLE_DESPAWN_SEC if v is BicycleVehicle else KayakVehicle.IDLE_DESPAWN_SEC
		if v.is_empty() and float(v.idle_timer) >= limit:
			expired.append(vid)
	for vid in expired:
		_despawn_vehicle_local(vid)
		if session_mode == SessionMode.MULTIPLAYER and is_host and multiplayer.multiplayer_peer != null and _players_info.size() > 1:
			_rpc_despawn_vehicle.rpc(vid)


func _send_local_vehicle_state() -> void:
	if _local_player == null or not _local_player.has_method("get_active_vehicle"):
		return
	var v = _local_player.get_active_vehicle()
	if v == null or not is_instance_valid(v):
		return
	if _local_player.get_active_vehicle_role() != "driver":
		return
	var vid: String = str(v.vehicle_id)
	var pos: Vector3 = (v as Node3D).global_position
	var yaw: float = (v as Node3D).rotation.y
	var spd: float = v.get_current_speed()
	var steer: float = v.get_current_steer()
	if is_host:
		if _players_info.size() > 1:
			_rpc_vehicle_state.rpc(vid, pos, yaw, spd, steer)
	else:
		_rpc_client_vehicle_state.rpc_id(1, vid, pos, yaw, spd, steer)


func _build_vehicles_snapshot() -> Array:
	var out: Array = []
	for vid_v in _vehicles.keys():
		var vid := str(vid_v)
		var v = _vehicles[vid]
		if not is_instance_valid(v):
			continue
		out.append({
			"id": vid,
			"type": str(v.vehicle_type),
			"owner": int(v.owner_peer_id),
			"driver": int(v.driver_peer_id),
			"passenger": int(v.passenger_peer_id),
			"pos": (v as Node3D).global_position,
			"yaw": (v as Node3D).rotation.y,
		})
	return out


func _clear_all_vehicles() -> void:
	for vid_v in _vehicles.keys():
		var v = _vehicles[vid_v]
		if is_instance_valid(v):
			v.queue_free()
	_vehicles.clear()


@rpc("any_peer", "reliable")
func _rpc_request_spawn_vehicle(vtype: String, pos: Vector3, yaw: float) -> void:
	if not is_host:
		return
	var sender_id := multiplayer.get_remote_sender_id()
	if not _players_info.has(sender_id):
		return
	_host_spawn_vehicle(sender_id, vtype, pos, yaw)


@rpc("authority", "reliable")
func _rpc_spawn_vehicle(vid: String, vtype: String, owner_pid: int, pos: Vector3, yaw: float) -> void:
	_spawn_vehicle_local(vid, vtype, owner_pid, pos, yaw)


@rpc("authority", "reliable")
func _rpc_despawn_vehicle(vid: String) -> void:
	_despawn_vehicle_local(vid)


@rpc("authority", "reliable")
func _rpc_sync_vehicles(snapshot: Array) -> void:
	_clear_all_vehicles()
	for entry_v in snapshot:
		if not (entry_v is Dictionary):
			continue
		var e: Dictionary = entry_v
		var v := _spawn_vehicle_local(
			str(e.get("id", "")),
			str(e.get("type", "bike")),
			int(e.get("owner", 1)),
			e.get("pos", Vector3.ZERO),
			float(e.get("yaw", 0.0))
		)
		if v != null:
			v.driver_peer_id = int(e.get("driver", 0))
			v.passenger_peer_id = int(e.get("passenger", 0))
			if v.driver_peer_id > 0 and v.driver_peer_id != get_local_peer_id():
				_attach_remote_to_vehicle(v.driver_peer_id, v, "driver")
			if v.passenger_peer_id > 0 and v.passenger_peer_id != get_local_peer_id():
				_attach_remote_to_vehicle(v.passenger_peer_id, v, "passenger")


@rpc("any_peer", "reliable")
func _rpc_request_enter_vehicle(vid: String, role: String) -> void:
	if not is_host:
		return
	var sender_id := multiplayer.get_remote_sender_id()
	if not _players_info.has(sender_id):
		return
	_host_enter_vehicle(sender_id, vid, role)


@rpc("any_peer", "reliable")
func _rpc_request_exit_vehicle(vid: String) -> void:
	if not is_host:
		return
	var sender_id := multiplayer.get_remote_sender_id()
	_host_exit_vehicle(sender_id, vid)


@rpc("authority", "reliable")
func _rpc_vehicle_seat(vid: String, role: String, peer_id: int) -> void:
	_apply_vehicle_seat_local(vid, role, peer_id)


@rpc("any_peer", "reliable")
func _rpc_request_dismount_all(vid: String) -> void:
	if not is_host:
		return
	_dismount_all_local(vid)
	if _players_info.size() > 1:
		_rpc_vehicle_dismount_all.rpc(vid)


@rpc("authority", "reliable")
func _rpc_vehicle_dismount_all(vid: String) -> void:
	_dismount_all_local(vid)


@rpc("any_peer", "unreliable_ordered")
func _rpc_client_vehicle_state(vid: String, pos: Vector3, yaw: float, speed: float, steer: float) -> void:
	if not is_host:
		return
	var sender_id := multiplayer.get_remote_sender_id()
	var v = _vehicles.get(vid)
	if v == null or not is_instance_valid(v) or int(v.driver_peer_id) != sender_id:
		return
	v.apply_network_transform(pos, yaw, speed, steer)
	for pid_variant in _players_info.keys():
		var pid := int(pid_variant)
		if pid != 1 and pid != sender_id:
			_rpc_vehicle_state.rpc_id(pid, vid, pos, yaw, speed, steer)


@rpc("authority", "unreliable_ordered")
func _rpc_vehicle_state(vid: String, pos: Vector3, yaw: float, speed: float, steer: float) -> void:
	var v = _vehicles.get(vid)
	if v == null or not is_instance_valid(v):
		return
	if int(v.driver_peer_id) == get_local_peer_id():
		return
	v.apply_network_transform(pos, yaw, speed, steer)


func _emit_roster_updated() -> void:
	roster_updated.emit(get_scoreboard_entries())


func _apply_remote_status(peer_id: int, new_level: int, alive: bool) -> void:
	var node = _remote_nodes.get(peer_id)
	if node != null and is_instance_valid(node):
		if node.has_method("set_level"):
			node.set_level(new_level)
		if node.has_method("set_alive"):
			node.set_alive(alive)


func _apply_remote_respawn(peer_id: int, spawn_pos: Vector3) -> void:
	var node = _remote_nodes.get(peer_id)
	if node != null and is_instance_valid(node):
		if node.has_method("set_level"):
			node.set_level(1)
		if node.has_method("set_alive"):
			node.set_alive(true)
		if node is Node3D:
			(node as Node3D).global_position = spawn_pos
		if node.has_method("apply_network_state"):
			node.apply_network_state(spawn_pos, 0.0, 0.0, AvatarHelper.AnimState.IDLE)


# ==============================================================================
# SPAWN / DESPAWN / MENU / CLEANUP
# ==============================================================================

func _spawn_remote_player(peer_id: int, nickname: String, spawn_pos: Vector3, level: int = 1, alive: bool = true, has_shotgun: bool = false) -> void:
	if _remote_root == null:
		return
	if _remote_nodes.has(peer_id):
		var existing = _remote_nodes[peer_id]
		if is_instance_valid(existing):
			existing.setup(peer_id, nickname, spawn_pos, level, alive, has_shotgun)
			return
	var inst := REMOTE_PLAYER_SCENE.instantiate()
	inst.name = "RemotePlayer_%d" % peer_id
	_remote_root.add_child(inst)
	inst.setup(peer_id, nickname, spawn_pos, level, alive, has_shotgun)
	_remote_nodes[peer_id] = inst
	_sync_remote_attachment_for_peer(peer_id)


func _despawn_remote_player(peer_id: int) -> void:
	if _remote_nodes.has(peer_id):
		var node: Node = _remote_nodes[peer_id]
		_remote_nodes.erase(peer_id)
		if is_instance_valid(node):
			node.queue_free()


func _apply_remote_state(peer_id: int, pos: Vector3, yaw: float, pitch: float, anim_state: int) -> void:
	var node = _remote_nodes.get(peer_id)
	if node != null and is_instance_valid(node) and node.has_method("apply_network_state"):
		node.apply_network_state(pos, yaw, pitch, anim_state)


func _get_spawn_position(slot_index: int) -> Vector3:
	# Spawna jogadores em arco limpo na entrada da Galego's Farm sem sobreposição
	var offsets := [
		Vector3(0.0, 0.0, 0.0),
		Vector3(-2.2, 0.0, 1.2),
		Vector3(2.2, 0.0, 1.2),
		Vector3(-4.2, 0.0, 2.4),
		Vector3(4.2, 0.0, 2.4),
		Vector3(-1.5, 0.0, 3.4),
		Vector3(1.5, 0.0, 3.4),
		Vector3(0.0, 0.0, 4.5),
	]
	var base := Vector3(-53.0, 17.0, -128.0)
	return base + offsets[slot_index % offsets.size()]


func _activate_local_gameplay(spawn_pos: Vector3) -> void:
	if _local_player != null:
		if _local_player.has_method("teleport_and_reset_physics"):
			_local_player.teleport_and_reset_physics(spawn_pos)
		else:
			_local_player.global_position = spawn_pos
			_local_player.velocity = Vector3.ZERO
		if _local_player.has_method("set_controls_enabled"):
			_local_player.set_controls_enabled(true)
		var cam := _local_player.get_node_or_null("Head/Camera3D") as Camera3D
		if cam != null:
			cam.current = true
	if _menu_camera != null:
		_menu_camera.current = false


func _enter_menu_state(notice: String) -> void:
	session_mode = SessionMode.MENU
	room_code = ""
	is_host = false
	active_transport = ""
	_players_info.clear()
	_clear_all_remote_players()
	_clear_all_vehicles()
	_reset_world_interactions_visuals()

	if _local_player != null and _local_player.has_method("set_controls_enabled"):
		_local_player.set_controls_enabled(false)
	if _menu_camera != null:
		_menu_camera.current = true
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	_emit_roster_updated()
	returned_to_menu.emit(notice)


func _abort_connection(reason: String) -> void:
	_cleanup_network()
	session_mode = SessionMode.MENU
	connection_failed.emit(reason)


func _cleanup_network() -> void:
	_is_connecting = false
	_connect_timer = 0.0
	_ws_opened = false
	_signaling_joined = false
	_ws_attempt_timer = 0.0
	_retry_delay_timer = -1.0

	for pid in _rtc_connections.keys():
		var conn: WebRTCPeerConnection = _rtc_connections[pid]
		if conn != null:
			conn.close()
	_rtc_connections.clear()
	_remote_desc_set.clear()
	_pending_ice.clear()

	if _rtc_peer != null:
		_rtc_peer.close()
		_rtc_peer = null

	if multiplayer.multiplayer_peer != null:
		multiplayer.multiplayer_peer.close()
		multiplayer.multiplayer_peer = null

	if _ws != null:
		_ws.close()
		_ws = null

	_clear_all_remote_players()
	_clear_all_vehicles()
	_reset_world_interactions_visuals()


func _clear_all_remote_players() -> void:
	for pid in _remote_nodes.keys():
		var node: Node = _remote_nodes[pid]
		if is_instance_valid(node):
			node.queue_free()
	_remote_nodes.clear()
