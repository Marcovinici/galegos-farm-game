extends Control
## HUD da sala (canto superior direito, compatível com mouse e toque) + Placar da Sala:
## - Exibe modo/código da sala e contagem de jogadores (ex.: GALEGO-AB12 • 2/8)
## - Botões de Placar, Copiar Código, Copiar Link (?room=...) e Sair para o Menu
## - Placar ordenado por maior Nível (Nome + Nv. X), abrindo com TAB no desktop ou botão discreto no mobile.

@export var network_manager_path: NodePath = NodePath("../../NetworkManager")

var _net: NetworkManager = null
var _panel: PanelContainer
var _info_label: Label
var _scoreboard_btn: Button
var _hud_quality_btn: Button
var _copy_code_btn: Button
var _copy_link_btn: Button
var _leave_btn: Button
var _feedback_timer: float = 0.0

var _scoreboard_wrap: CenterContainer
var _scoreboard_panel: PanelContainer
var _scoreboard_title: Label
var _scoreboard_rows: VBoxContainer
var _scoreboard_quality_btn: Button
var _scoreboard_open: bool = false

var _room_code: String = ""
var _is_host: bool = true
var _transport: String = "Solo"
var _player_count: int = 1
var _max_players: int = SignalingConfig.MAX_PLAYERS


func _ready() -> void:
	add_to_group("quality_responsive")
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	visible = false

	_net = get_node_or_null(network_manager_path) as NetworkManager
	_build_ui()
	apply_quality_mode(EnvironmentSkyLoader.get_quality_mode())

	if _net != null:
		_net.room_entered.connect(_on_room_entered)
		_net.player_count_changed.connect(_on_player_count_changed)
		_net.roster_updated.connect(_on_roster_updated)
		_net.returned_to_menu.connect(_on_returned_to_menu)


func _process(delta: float) -> void:
	if _feedback_timer > 0.0:
		_feedback_timer -= delta
		if _feedback_timer <= 0.0:
			_copy_code_btn.text = "Copiar Código"
			_copy_link_btn.text = "Copiar Link"


func _unhandled_input(event: InputEvent) -> void:
	if not visible:
		return
	if event is InputEventKey and event.pressed and not event.echo:
		if event.keycode == KEY_TAB:
			set_scoreboard_open(not _scoreboard_open)
			get_viewport().set_input_as_handled()
		elif event.keycode == KEY_ESCAPE and _scoreboard_open:
			set_scoreboard_open(false)
			get_viewport().set_input_as_handled()


func set_scoreboard_open(open: bool) -> void:
	_scoreboard_open = open
	if _scoreboard_wrap != null:
		_scoreboard_wrap.visible = open
	if open and _net != null:
		_rebuild_scoreboard(_net.get_scoreboard_entries())


func is_scoreboard_open() -> bool:
	return _scoreboard_open


func is_point_over_hud(pos: Vector2) -> bool:
	if not visible:
		return false
	if _panel != null and _panel.get_global_rect().has_point(pos):
		return true
	if _scoreboard_open and _scoreboard_panel != null and _scoreboard_panel.get_global_rect().has_point(pos):
		return true
	return false


func _build_ui() -> void:
	_panel = PanelContainer.new()
	_panel.anchor_left = 1.0
	_panel.anchor_top = 0.0
	_panel.anchor_right = 1.0
	_panel.anchor_bottom = 0.0
	_panel.offset_left = -390.0
	_panel.offset_top = 12.0
	_panel.offset_right = -14.0
	_panel.offset_bottom = 12.0
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.07, 0.10, 0.14, 0.78)
	style.border_color = Color(0.85, 0.85, 0.80, 0.25)
	style.set_border_width_all(1)
	style.set_corner_radius_all(10)
	style.content_margin_left = 12
	style.content_margin_right = 12
	style.content_margin_top = 8
	style.content_margin_bottom = 8
	_panel.add_theme_stylebox_override("panel", style)
	add_child(_panel)

	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 6)
	_panel.add_child(vbox)

	_info_label = Label.new()
	_info_label.text = "Modo Solo"
	_info_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_info_label.add_theme_font_size_override("font_size", 14)
	_info_label.add_theme_color_override("font_color", Color(0.96, 0.96, 0.92))
	vbox.add_child(_info_label)

	var btn_row := HBoxContainer.new()
	btn_row.alignment = BoxContainer.ALIGNMENT_END
	btn_row.add_theme_constant_override("separation", 6)
	vbox.add_child(btn_row)

	_scoreboard_btn = _make_small_btn("Placar", Color(0.28, 0.34, 0.44))
	_scoreboard_btn.pressed.connect(_on_scoreboard_pressed)
	btn_row.add_child(_scoreboard_btn)

	_hud_quality_btn = _make_small_btn("Qualidade: Baixa", Color(0.20, 0.44, 0.36))
	_hud_quality_btn.pressed.connect(_on_quality_pressed)
	btn_row.add_child(_hud_quality_btn)

	_copy_code_btn = _make_small_btn("Copiar Código", Color(0.20, 0.44, 0.68))
	_copy_code_btn.pressed.connect(_on_copy_code_pressed)
	btn_row.add_child(_copy_code_btn)

	_copy_link_btn = _make_small_btn("Copiar Link", Color(0.18, 0.52, 0.42))
	_copy_link_btn.pressed.connect(_on_copy_link_pressed)
	btn_row.add_child(_copy_link_btn)

	_leave_btn = _make_small_btn("Sair", Color(0.68, 0.24, 0.22))
	_leave_btn.pressed.connect(_on_leave_pressed)
	btn_row.add_child(_leave_btn)

	# Painel do Placar (centralizado, abre com TAB ou botão Placar)
	_scoreboard_wrap = CenterContainer.new()
	_scoreboard_wrap.set_anchors_preset(Control.PRESET_FULL_RECT)
	_scoreboard_wrap.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_scoreboard_wrap.visible = false
	add_child(_scoreboard_wrap)

	_scoreboard_panel = PanelContainer.new()
	_scoreboard_panel.custom_minimum_size = Vector2(310, 0)
	var sb_style := StyleBoxFlat.new()
	sb_style.bg_color = Color(0.06, 0.09, 0.13, 0.90)
	sb_style.border_color = Color(0.88, 0.84, 0.72, 0.35)
	sb_style.set_border_width_all(2)
	sb_style.set_corner_radius_all(12)
	sb_style.content_margin_left = 18
	sb_style.content_margin_right = 18
	sb_style.content_margin_top = 14
	sb_style.content_margin_bottom = 14
	_scoreboard_panel.add_theme_stylebox_override("panel", sb_style)
	_scoreboard_wrap.add_child(_scoreboard_panel)

	var sb_vbox := VBoxContainer.new()
	sb_vbox.add_theme_constant_override("separation", 8)
	_scoreboard_panel.add_child(sb_vbox)

	var sb_header := HBoxContainer.new()
	sb_header.add_theme_constant_override("separation", 8)
	sb_vbox.add_child(sb_header)

	_scoreboard_title = Label.new()
	_scoreboard_title.text = "Placar da Sala"
	_scoreboard_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_scoreboard_title.add_theme_font_size_override("font_size", 18)
	_scoreboard_title.add_theme_color_override("font_color", Color(0.98, 0.95, 0.86))
	sb_header.add_child(_scoreboard_title)

	var close_btn := _make_small_btn("Fechar", Color(0.32, 0.36, 0.44))
	close_btn.custom_minimum_size = Vector2(64, 30)
	close_btn.pressed.connect(func() -> void: set_scoreboard_open(false))
	sb_header.add_child(close_btn)

	var cols := HBoxContainer.new()
	sb_vbox.add_child(cols)
	var col_name := Label.new()
	col_name.text = "Jogador"
	col_name.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	col_name.add_theme_font_size_override("font_size", 12)
	col_name.add_theme_color_override("font_color", Color(0.68, 0.78, 0.86))
	cols.add_child(col_name)
	var col_lv := Label.new()
	col_lv.text = "Nível"
	col_lv.add_theme_font_size_override("font_size", 12)
	col_lv.add_theme_color_override("font_color", Color(0.68, 0.78, 0.86))
	cols.add_child(col_lv)

	sb_vbox.add_child(HSeparator.new())

	_scoreboard_rows = VBoxContainer.new()
	_scoreboard_rows.add_theme_constant_override("separation", 5)
	sb_vbox.add_child(_scoreboard_rows)

	sb_vbox.add_child(HSeparator.new())

	_scoreboard_quality_btn = _make_small_btn("Qualidade: Baixa", Color(0.20, 0.44, 0.36))
	_scoreboard_quality_btn.custom_minimum_size = Vector2(0, 36)
	_scoreboard_quality_btn.add_theme_font_size_override("font_size", 13)
	_scoreboard_quality_btn.pressed.connect(_on_quality_pressed)
	sb_vbox.add_child(_scoreboard_quality_btn)

	var hint := Label.new()
	hint.text = "Toque em Placar para fechar" if EnvironmentSkyLoader.is_mobile_profile() else "Pressione TAB para abrir/fechar"
	hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	hint.add_theme_font_size_override("font_size", 11)
	hint.add_theme_color_override("font_color", Color(0.65, 0.74, 0.82))
	sb_vbox.add_child(hint)


func _rebuild_scoreboard(entries: Array) -> void:
	if _scoreboard_rows == null:
		return
	for child in _scoreboard_rows.get_children():
		child.queue_free()

	if _scoreboard_title != null:
		_scoreboard_title.text = "Placar — Modo Solo" if _room_code.is_empty() else "Placar — %s" % _room_code

	var rank := 1
	for item_variant in entries:
		if not (item_variant is Dictionary):
			continue
		var entry: Dictionary = item_variant
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 8)
		_scoreboard_rows.add_child(row)

		var is_local := bool(entry.get("is_local", false))
		var nick := str(entry.get("nickname", "Jogador"))
		if is_local:
			nick += " (você)"

		var name_lbl := Label.new()
		name_lbl.text = "%d. %s" % [rank, nick]
		name_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		name_lbl.add_theme_font_size_override("font_size", 14)
		name_lbl.add_theme_color_override(
			"font_color",
			Color(0.98, 0.96, 0.74) if is_local else Color(0.92, 0.95, 0.98)
		)
		row.add_child(name_lbl)

		var lv_lbl := Label.new()
		lv_lbl.text = "Nv. %d" % maxi(int(entry.get("level", 1)), 1)
		lv_lbl.add_theme_font_size_override("font_size", 14)
		lv_lbl.add_theme_color_override("font_color", Color(0.98, 0.84, 0.42))
		row.add_child(lv_lbl)

		rank += 1


func _make_small_btn(text_str: String, bg: Color) -> Button:
	var btn := Button.new()
	btn.text = text_str
	btn.focus_mode = Control.FOCUS_NONE
	btn.custom_minimum_size = Vector2(62, 36)
	btn.add_theme_font_size_override("font_size", 12)
	var normal := StyleBoxFlat.new()
	normal.bg_color = bg
	normal.set_corner_radius_all(6)
	normal.content_margin_left = 8
	normal.content_margin_right = 8
	var hover := normal.duplicate() as StyleBoxFlat
	hover.bg_color = bg.lightened(0.12)
	btn.add_theme_stylebox_override("normal", normal)
	btn.add_theme_stylebox_override("hover", hover)
	return btn


func _refresh_label() -> void:
	if _room_code.is_empty():
		_info_label.text = "Modo Solo"
		_hud_quality_btn.visible = true
		_copy_code_btn.visible = false
		_copy_link_btn.visible = false
		_panel.offset_left = -316.0
	else:
		var role := "Host" if _is_host else "Cliente"
		_info_label.text = "Sala: %s (%d/%d) • %s [%s]" % [
			_room_code, _player_count, _max_players, role, _transport
		]
		# No multiplayer, o seletor fica dentro do Placar para não apertar a barra superior no mobile
		_hud_quality_btn.visible = false
		_copy_code_btn.visible = true
		_copy_link_btn.visible = true
		_panel.offset_left = -396.0


func _on_quality_pressed() -> void:
	EnvironmentSkyLoader.toggle_quality_mode()


func apply_quality_mode(mode: String) -> void:
	var label_txt := "Qualidade: %s" % EnvironmentSkyLoader.get_quality_label(mode)
	var is_low := (mode == EnvironmentSkyLoader.QUALITY_LOW)
	var bg := Color(0.20, 0.44, 0.36) if is_low else Color(0.24, 0.34, 0.48)
	var normal := StyleBoxFlat.new()
	normal.bg_color = bg
	normal.set_corner_radius_all(6)
	normal.content_margin_left = 8
	normal.content_margin_right = 8
	var hover := normal.duplicate() as StyleBoxFlat
	hover.bg_color = bg.lightened(0.12)
	for btn in [_hud_quality_btn, _scoreboard_quality_btn]:
		if btn != null:
			btn.text = label_txt
			btn.add_theme_stylebox_override("normal", normal)
			btn.add_theme_stylebox_override("hover", hover)


func _on_room_entered(code: String, p_is_host: bool, transport: String) -> void:
	_room_code = code
	_is_host = p_is_host
	_transport = transport
	visible = true
	set_scoreboard_open(false)
	_refresh_label()
	if _net != null:
		_rebuild_scoreboard(_net.get_scoreboard_entries())


func _on_player_count_changed(count: int, max_p: int) -> void:
	_player_count = count
	_max_players = max_p
	_refresh_label()


func _on_roster_updated(entries: Array) -> void:
	if _scoreboard_open:
		_rebuild_scoreboard(entries)


func _on_returned_to_menu(_notice: String) -> void:
	visible = false
	set_scoreboard_open(false)
	_room_code = ""


func _on_scoreboard_pressed() -> void:
	set_scoreboard_open(not _scoreboard_open)


func _on_copy_code_pressed() -> void:
	if _room_code.is_empty():
		return
	SignalingConfig.copy_to_clipboard(_room_code)
	_copy_code_btn.text = "Copiado!"
	_feedback_timer = 1.8


func _on_copy_link_pressed() -> void:
	if _room_code.is_empty():
		return
	var link := SignalingConfig.build_share_link(_room_code)
	SignalingConfig.copy_to_clipboard(link)
	_copy_link_btn.text = "Link copiado!"
	_feedback_timer = 1.8


func _on_leave_pressed() -> void:
	if _net != null:
		_net.leave_to_menu("")
