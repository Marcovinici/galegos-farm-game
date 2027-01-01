extends Control
## Menu inicial responsivo (Desktop e Mobile) exibido sobre a câmera panorâmica do mapa:
## - Apelido (com fallback "Visitante")
## - Jogar Solo, Criar Sala e Entrar na Sala (com leitura automática de ?room= na URL).

const PREFS_PATH := "user://player_prefs.cfg"

@export var network_manager_path: NodePath = NodePath("../../NetworkManager")
@export var room_hud_path: NodePath = NodePath("../RoomHUD")

var _net: NetworkManager = null
var _room_hud: Node = null
var _nick_edit: LineEdit
var _code_edit: LineEdit
var _signal_edit: LineEdit
var _signal_box: VBoxContainer
var _status_label: Label
var _solo_btn: Button
var _create_btn: Button
var _join_btn: Button
var _quality_btn: Button
var _quit_btn: Button
var _quit_confirm_wrap: Control


func _ready() -> void:
	add_to_group("quality_responsive")
	# Evita fechar o app acidentalmente ao apertar Voltar no Android
	get_tree().set_quit_on_go_back(false)
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP

	_net = get_node_or_null(network_manager_path) as NetworkManager
	_room_hud = get_node_or_null(room_hud_path)
	_build_ui()
	_load_saved_nickname()
	SignalingConfig.prewarm_signaling_endpoint()

	# Preenche automaticamente ?room= da URL quando aberto via link de convite no navegador
	var url_room := SignalingConfig.get_web_query_param("room").to_upper()
	if not url_room.is_empty():
		_code_edit.text = url_room
		_set_status("Convite detectado para a sala %s. Escolha seu apelido e clique em Entrar." % url_room, Color(0.65, 0.88, 1.0))

	if _net != null:
		_net.status_changed.connect(_on_status_changed)
		_net.room_entered.connect(_on_room_entered)
		_net.connection_failed.connect(_on_connection_failed)
		_net.returned_to_menu.connect(_on_returned_to_menu)

	# Suporte a flags CLI para validação automatizada multi-instância (Host + Cliente)
	call_deferred("_check_cli_autostart")


func _build_ui() -> void:
	# Leve escurecimento para contraste legível sobre o céu diurno
	var backdrop := ColorRect.new()
	backdrop.set_anchors_preset(Control.PRESET_FULL_RECT)
	backdrop.color = Color(0.04, 0.07, 0.10, 0.32)
	backdrop.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(backdrop)

	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(center)

	var panel := PanelContainer.new()
	panel.custom_minimum_size = Vector2(360, 0)
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.08, 0.11, 0.15, 0.88)
	style.border_color = Color(0.88, 0.84, 0.72, 0.35)
	style.set_border_width_all(2)
	style.set_corner_radius_all(14)
	style.content_margin_left = 24
	style.content_margin_right = 24
	style.content_margin_top = 22
	style.content_margin_bottom = 22
	panel.add_theme_stylebox_override("panel", style)
	center.add_child(panel)

	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 12)
	panel.add_child(vbox)

	var title := Label.new()
	title.text = "Galego's Farm"
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title.add_theme_font_size_override("font_size", 30)
	title.add_theme_color_override("font_color", Color(0.98, 0.96, 0.88))
	vbox.add_child(title)

	var subtitle := Label.new()
	subtitle.text = "Interior Brasileiro • Multiplayer até %d jogadores" % SignalingConfig.MAX_PLAYERS
	subtitle.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	subtitle.add_theme_font_size_override("font_size", 13)
	subtitle.add_theme_color_override("font_color", Color(0.75, 0.84, 0.92))
	vbox.add_child(subtitle)

	_status_label = Label.new()
	_status_label.visible = false
	_status_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_status_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_status_label.add_theme_font_size_override("font_size", 13)
	vbox.add_child(_status_label)

	var nick_lbl := Label.new()
	nick_lbl.text = "Apelido"
	nick_lbl.add_theme_font_size_override("font_size", 14)
	vbox.add_child(nick_lbl)

	_nick_edit = LineEdit.new()
	_nick_edit.placeholder_text = "Visitante"
	_nick_edit.max_length = 16
	_nick_edit.custom_minimum_size = Vector2(0, 42)
	vbox.add_child(_nick_edit)

	var sep1 := HSeparator.new()
	vbox.add_child(sep1)

	_solo_btn = _make_button("Jogar Solo", Color(0.18, 0.54, 0.30))
	_solo_btn.pressed.connect(_on_solo_pressed)
	vbox.add_child(_solo_btn)

	_create_btn = _make_button("Criar Sala (Host)", Color(0.16, 0.44, 0.72))
	_create_btn.pressed.connect(_on_create_pressed)
	vbox.add_child(_create_btn)

	var sep2 := HSeparator.new()
	vbox.add_child(sep2)

	var join_lbl := Label.new()
	join_lbl.text = "Entrar em uma Sala"
	join_lbl.add_theme_font_size_override("font_size", 14)
	vbox.add_child(join_lbl)

	var join_row := HBoxContainer.new()
	join_row.add_theme_constant_override("separation", 8)
	vbox.add_child(join_row)

	_code_edit = LineEdit.new()
	_code_edit.placeholder_text = "Ex.: GALEGO-AB12"
	_code_edit.max_length = 16
	_code_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_code_edit.custom_minimum_size = Vector2(0, 44)
	_code_edit.text_submitted.connect(func(_t: String) -> void: _on_join_pressed())
	join_row.add_child(_code_edit)

	_join_btn = _make_button("Entrar", Color(0.76, 0.47, 0.14))
	_join_btn.custom_minimum_size = Vector2(104, 44)
	_join_btn.pressed.connect(_on_join_pressed)
	join_row.add_child(_join_btn)

	var sep3 := HSeparator.new()
	vbox.add_child(sep3)

	_quality_btn = _make_button("", Color(0.22, 0.34, 0.44))
	_quality_btn.custom_minimum_size = Vector2(0, 38)
	_quality_btn.add_theme_font_size_override("font_size", 14)
	_quality_btn.pressed.connect(_on_quality_pressed)
	vbox.add_child(_quality_btn)
	apply_quality_mode(EnvironmentSkyLoader.get_quality_mode())

	if not OS.has_feature("web"):
		_quit_btn = _make_button("Sair do Jogo", Color(0.58, 0.20, 0.20))
		_quit_btn.custom_minimum_size = Vector2(0, 38)
		_quit_btn.add_theme_font_size_override("font_size", 14)
		_quit_btn.pressed.connect(_on_quit_pressed)
		vbox.add_child(_quit_btn)

	# Opção discreta para informar servidor WebSocket customizado (útil para testes sem rebuild)
	var adv_btn := LinkButton.new()
	adv_btn.text = "Configurar servidor de signaling (opcional)"
	adv_btn.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	adv_btn.add_theme_font_size_override("font_size", 12)
	vbox.add_child(adv_btn)

	_signal_box = VBoxContainer.new()
	_signal_box.visible = false
	_signal_box.add_theme_constant_override("separation", 4)
	vbox.add_child(_signal_box)

	_signal_edit = LineEdit.new()
	_signal_edit.placeholder_text = "wss://seu-worker.workers.dev (ou vazio = padrão)"
	_signal_edit.custom_minimum_size = Vector2(0, 36)
	_signal_box.add_child(_signal_edit)

	adv_btn.pressed.connect(func() -> void: _signal_box.visible = not _signal_box.visible)

	# Diálogo de confirmação para o gesto/botão Voltar no Android (evita fechar acidentalmente)
	_build_quit_confirm_overlay()


func _build_quit_confirm_overlay() -> void:
	_quit_confirm_wrap = Control.new()
	_quit_confirm_wrap.set_anchors_preset(Control.PRESET_FULL_RECT)
	_quit_confirm_wrap.mouse_filter = Control.MOUSE_FILTER_STOP
	_quit_confirm_wrap.visible = false
	add_child(_quit_confirm_wrap)

	var dim := ColorRect.new()
	dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	dim.color = Color(0.0, 0.0, 0.0, 0.55)
	dim.mouse_filter = Control.MOUSE_FILTER_STOP
	_quit_confirm_wrap.add_child(dim)

	var c_center := CenterContainer.new()
	c_center.set_anchors_preset(Control.PRESET_FULL_RECT)
	_quit_confirm_wrap.add_child(c_center)

	var confirm_panel := PanelContainer.new()
	confirm_panel.custom_minimum_size = Vector2(310, 0)
	var cstyle := StyleBoxFlat.new()
	cstyle.bg_color = Color(0.08, 0.11, 0.15, 0.96)
	cstyle.border_color = Color(0.88, 0.84, 0.72, 0.45)
	cstyle.set_border_width_all(2)
	cstyle.set_corner_radius_all(12)
	cstyle.content_margin_left = 20
	cstyle.content_margin_right = 20
	cstyle.content_margin_top = 18
	cstyle.content_margin_bottom = 18
	confirm_panel.add_theme_stylebox_override("panel", cstyle)
	c_center.add_child(confirm_panel)

	var cvbox := VBoxContainer.new()
	cvbox.add_theme_constant_override("separation", 12)
	confirm_panel.add_child(cvbox)

	var msg := Label.new()
	msg.text = "Deseja sair do Galego's Farm?"
	msg.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	msg.add_theme_font_size_override("font_size", 17)
	msg.add_theme_color_override("font_color", Color(0.98, 0.96, 0.90))
	cvbox.add_child(msg)

	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)
	cvbox.add_child(row)

	var cancel_btn := _make_button("Cancelar", Color(0.28, 0.34, 0.42))
	cancel_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	cancel_btn.custom_minimum_size = Vector2(0, 40)
	cancel_btn.add_theme_font_size_override("font_size", 14)
	cancel_btn.pressed.connect(func() -> void: _quit_confirm_wrap.visible = false)
	row.add_child(cancel_btn)

	var ok_btn := _make_button("Sair", Color(0.66, 0.22, 0.20))
	ok_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	ok_btn.custom_minimum_size = Vector2(0, 40)
	ok_btn.add_theme_font_size_override("font_size", 14)
	ok_btn.pressed.connect(_on_quit_pressed)
	row.add_child(ok_btn)


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_GO_BACK_REQUEST:
		_handle_android_back_request()


func _handle_android_back_request() -> void:
	if not visible:
		# Durante a partida, botão Voltar abre/fecha o Placar (com acesso a Qualidade e Sair para o Menu)
		if _room_hud != null and _room_hud.has_method("is_scoreboard_open") and _room_hud.has_method("set_scoreboard_open"):
			var is_open: bool = _room_hud.is_scoreboard_open()
			_room_hud.set_scoreboard_open(not is_open)
		return
	# No menu inicial, pede confirmação antes de fechar o app
	if _quit_confirm_wrap != null:
		_quit_confirm_wrap.visible = not _quit_confirm_wrap.visible


func _on_quit_pressed() -> void:
	if _net != null:
		_net.leave_to_menu("")
	get_tree().quit()


func _make_button(label_text: String, bg: Color) -> Button:
	var btn := Button.new()
	btn.text = label_text
	btn.custom_minimum_size = Vector2(0, 46)
	btn.add_theme_font_size_override("font_size", 16)
	var normal := StyleBoxFlat.new()
	normal.bg_color = bg
	normal.set_corner_radius_all(8)
	var hover := normal.duplicate() as StyleBoxFlat
	hover.bg_color = bg.lightened(0.12)
	var pressed := normal.duplicate() as StyleBoxFlat
	pressed.bg_color = bg.darkened(0.15)
	btn.add_theme_stylebox_override("normal", normal)
	btn.add_theme_stylebox_override("hover", hover)
	btn.add_theme_stylebox_override("pressed", pressed)
	return btn


func _set_buttons_disabled(disabled: bool) -> void:
	_solo_btn.disabled = disabled
	_create_btn.disabled = disabled
	_join_btn.disabled = disabled


func _set_status(msg: String, col: Color) -> void:
	if msg.is_empty():
		_status_label.visible = false
		_status_label.text = ""
	else:
		_status_label.visible = true
		_status_label.text = msg
		_status_label.add_theme_color_override("font_color", col)


func _on_solo_pressed() -> void:
	if _net == null:
		return
	_save_nickname(_nick_edit.text)
	_set_status("", Color.WHITE)
	_net.start_solo(_nick_edit.text)


func _on_create_pressed() -> void:
	if _net == null:
		return
	_save_nickname(_nick_edit.text)
	_set_buttons_disabled(true)
	_set_status("Criando sala...", Color(0.65, 0.88, 1.0))
	_net.create_room(_nick_edit.text, _signal_edit.text)


func _on_join_pressed() -> void:
	if _net == null:
		return
	_save_nickname(_nick_edit.text)
	var code := _code_edit.text.strip_edges().to_upper()
	if code.is_empty():
		_set_status("Informe o código da sala para entrar.", Color(1.0, 0.72, 0.35))
		return
	_set_buttons_disabled(true)
	_set_status("Conectando à sala %s..." % code, Color(0.65, 0.88, 1.0))
	_net.join_room(code, _nick_edit.text, _signal_edit.text)


func _on_quality_pressed() -> void:
	EnvironmentSkyLoader.toggle_quality_mode()


func apply_quality_mode(mode: String) -> void:
	if _quality_btn == null:
		return
	var is_low := (mode == EnvironmentSkyLoader.QUALITY_LOW)
	_quality_btn.text = "Qualidade: %s" % EnvironmentSkyLoader.get_quality_label(mode)
	var bg := Color(0.20, 0.44, 0.36) if is_low else Color(0.24, 0.34, 0.48)
	var normal := StyleBoxFlat.new()
	normal.bg_color = bg
	normal.set_corner_radius_all(8)
	var hover := normal.duplicate() as StyleBoxFlat
	hover.bg_color = bg.lightened(0.12)
	var pressed := normal.duplicate() as StyleBoxFlat
	pressed.bg_color = bg.darkened(0.15)
	_quality_btn.add_theme_stylebox_override("normal", normal)
	_quality_btn.add_theme_stylebox_override("hover", hover)
	_quality_btn.add_theme_stylebox_override("pressed", pressed)


func _on_status_changed(message: String) -> void:
	_set_status(message, Color(0.65, 0.88, 1.0))


func _on_room_entered(_room_code: String, _is_host: bool, _transport: String) -> void:
	_set_buttons_disabled(false)
	_set_status("", Color.WHITE)
	visible = false


func _on_connection_failed(reason: String) -> void:
	_set_buttons_disabled(false)
	visible = true
	_set_status(reason, Color(1.0, 0.55, 0.45))


func _on_returned_to_menu(notice: String) -> void:
	_set_buttons_disabled(false)
	visible = true
	if not notice.is_empty():
		_set_status(notice, Color(1.0, 0.78, 0.35))


func _save_nickname(raw: String) -> void:
	var clean := raw.strip_edges()
	if clean.is_empty():
		return
	var cfg := ConfigFile.new()
	cfg.set_value("player", "nickname", clean.substr(0, 16))
	cfg.save(PREFS_PATH)


func _load_saved_nickname() -> void:
	var cfg := ConfigFile.new()
	if cfg.load(PREFS_PATH) == OK:
		var saved := str(cfg.get_value("player", "nickname", ""))
		if not saved.is_empty():
			_nick_edit.text = saved


func _check_cli_autostart() -> void:
	if _net == null:
		return
	var args := OS.get_cmdline_user_args()
	var auto_host := ""
	var auto_join := ""
	var auto_solo := false
	var cli_nick := ""
	var cli_signal := ""
	for a in args:
		if a.begins_with("--auto-host="):
			auto_host = a.get_slice("=", 1)
		elif a == "--auto-host":
			auto_host = "GALEGO-TEST"
		elif a.begins_with("--auto-join="):
			auto_join = a.get_slice("=", 1)
		elif a == "--auto-solo":
			auto_solo = true
		elif a.begins_with("--nick="):
			cli_nick = a.get_slice("=", 1)
		elif a.begins_with("--signal="):
			cli_signal = a.get_slice("=", 1)

	if not cli_nick.is_empty():
		_nick_edit.text = cli_nick
	if not cli_signal.is_empty():
		_signal_edit.text = cli_signal

	if auto_solo:
		_net.start_solo(_nick_edit.text)
	elif not auto_host.is_empty():
		_net.create_room(_nick_edit.text, _signal_edit.text, auto_host)
	elif not auto_join.is_empty():
		_code_edit.text = auto_join
		_net.join_room(auto_join, _nick_edit.text, _signal_edit.text)
