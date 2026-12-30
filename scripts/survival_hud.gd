extends Control
## HUD enxuta de sobrevivência do jogador local (Desktop e Mobile):
## - Exibe apenas Nome, Nível e barra de HP (SEM cronômetro de tempo vivo)
## - Barra de fôlego aparece somente quando submerso ou recuperando até 100%
## - Aviso curto central (~3s) ao morrer indicando a causa e respawn na Galego's Farm
## - Aviso discreto temporário no topo quando outro jogador morre na sala multiplayer.

@export var player_path: NodePath = NodePath("../../Player")
@export var network_manager_path: NodePath = NodePath("../../NetworkManager")

var _player: Node = null
var _survival: PlayerSurvival = null
var _net: NetworkManager = null

var _status_panel: PanelContainer
var _name_label: Label
var _level_label: Label
var _hp_bar: ProgressBar
var _hp_fill_style: StyleBoxFlat
var _hp_value_label: Label
var _heal_hint_label: Label
var _breath_box: VBoxContainer
var _breath_bar: ProgressBar
var _breath_fill_style: StyleBoxFlat

var _death_overlay: CenterContainer
var _death_title: Label
var _death_sub: Label

var _feed_panel: PanelContainer
var _feed_label: Label
var _feed_timer: float = 0.0


func _ready() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	visible = false

	_player = get_node_or_null(player_path)
	_net = get_node_or_null(network_manager_path) as NetworkManager
	_build_ui()

	if _net != null:
		_net.room_entered.connect(_on_room_entered)
		_net.returned_to_menu.connect(_on_returned_to_menu)
		_net.peer_died_notice.connect(_on_peer_died_notice)

	call_deferred("_bind_survival")


func _bind_survival() -> void:
	if _player != null and _player.has_method("get_survival"):
		_survival = _player.get_survival()
	elif _player != null:
		_survival = _player.get_node_or_null("Survival") as PlayerSurvival

	if _survival != null:
		if not _survival.level_changed.is_connected(_on_level_changed):
			_survival.level_changed.connect(_on_level_changed)
		if not _survival.hp_changed.is_connected(_on_hp_changed):
			_survival.hp_changed.connect(_on_hp_changed)
		if not _survival.breath_changed.is_connected(_on_breath_changed):
			_survival.breath_changed.connect(_on_breath_changed)
		if not _survival.player_died.is_connected(_on_player_died):
			_survival.player_died.connect(_on_player_died)
		if not _survival.player_respawned.is_connected(_on_player_respawned):
			_survival.player_respawned.connect(_on_player_respawned)
		_on_level_changed(_survival.level)
		_on_hp_changed(_survival.hp, PlayerSurvival.MAX_HP, false)
		_on_breath_changed(_survival.breath, PlayerSurvival.MAX_BREATH, false)


func _process(delta: float) -> void:
	if _feed_timer > 0.0:
		_feed_timer -= delta
		if _feed_timer <= 0.0 and _feed_panel != null:
			_feed_panel.visible = false


func _build_ui() -> void:
	var mobile := EnvironmentSkyLoader.is_mobile_profile()

	# Painel enxuto no canto superior esquerdo (abaixo do FPS)
	_status_panel = PanelContainer.new()
	_status_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_status_panel.anchor_left = 0.0
	_status_panel.anchor_top = 0.0
	_status_panel.anchor_right = 0.0
	_status_panel.anchor_bottom = 0.0
	_status_panel.offset_left = 14.0
	_status_panel.offset_top = 38.0 if mobile else 64.0
	_status_panel.offset_right = 228.0 if mobile else 252.0
	_status_panel.offset_bottom = _status_panel.offset_top
	var pstyle := StyleBoxFlat.new()
	pstyle.bg_color = Color(0.07, 0.10, 0.14, 0.78)
	pstyle.border_color = Color(0.85, 0.85, 0.80, 0.24)
	pstyle.set_border_width_all(1)
	pstyle.set_corner_radius_all(9)
	pstyle.content_margin_left = 10
	pstyle.content_margin_right = 10
	pstyle.content_margin_top = 7
	pstyle.content_margin_bottom = 7
	_status_panel.add_theme_stylebox_override("panel", pstyle)
	add_child(_status_panel)

	var vbox := VBoxContainer.new()
	vbox.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vbox.add_theme_constant_override("separation", 5)
	_status_panel.add_child(vbox)

	# Linha 1: Nome + Nível
	var top_row := HBoxContainer.new()
	top_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	top_row.add_theme_constant_override("separation", 8)
	vbox.add_child(top_row)

	_name_label = Label.new()
	_name_label.text = "Visitante"
	_name_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_name_label.clip_text = true
	_name_label.add_theme_font_size_override("font_size", 13 if mobile else 14)
	_name_label.add_theme_color_override("font_color", Color(0.96, 0.96, 0.92))
	top_row.add_child(_name_label)

	_level_label = Label.new()
	_level_label.text = "Nv. 1"
	_level_label.add_theme_font_size_override("font_size", 13 if mobile else 14)
	_level_label.add_theme_color_override("font_color", Color(0.98, 0.84, 0.42))
	top_row.add_child(_level_label)

	# Linha 2: Barra de HP (0..100)
	var hp_row := HBoxContainer.new()
	hp_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hp_row.add_theme_constant_override("separation", 6)
	vbox.add_child(hp_row)

	var hp_tag := Label.new()
	hp_tag.text = "HP"
	hp_tag.add_theme_font_size_override("font_size", 11)
	hp_tag.add_theme_color_override("font_color", Color(0.76, 0.84, 0.90))
	hp_row.add_child(hp_tag)

	_hp_bar = ProgressBar.new()
	_hp_bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_hp_bar.min_value = 0.0
	_hp_bar.max_value = PlayerSurvival.MAX_HP
	_hp_bar.value = PlayerSurvival.MAX_HP
	_hp_bar.show_percentage = false
	_hp_bar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_hp_bar.custom_minimum_size = Vector2(0, 12)
	var hp_bg := StyleBoxFlat.new()
	hp_bg.bg_color = Color(0.14, 0.17, 0.22, 0.92)
	hp_bg.set_corner_radius_all(4)
	_hp_fill_style = StyleBoxFlat.new()
	_hp_fill_style.bg_color = Color(0.24, 0.78, 0.38, 1.0)
	_hp_fill_style.set_corner_radius_all(4)
	_hp_bar.add_theme_stylebox_override("background", hp_bg)
	_hp_bar.add_theme_stylebox_override("fill", _hp_fill_style)
	hp_row.add_child(_hp_bar)

	_hp_value_label = Label.new()
	_hp_value_label.text = "100"
	_hp_value_label.custom_minimum_size = Vector2(28, 0)
	_hp_value_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_hp_value_label.add_theme_font_size_override("font_size", 11)
	_hp_value_label.add_theme_color_override("font_color", Color(0.92, 0.96, 0.92))
	hp_row.add_child(_hp_value_label)

	_heal_hint_label = Label.new()
	_heal_hint_label.text = "+ Recuperando HP"
	_heal_hint_label.visible = false
	_heal_hint_label.add_theme_font_size_override("font_size", 11)
	_heal_hint_label.add_theme_color_override("font_color", Color(0.45, 0.95, 0.62))
	vbox.add_child(_heal_hint_label)

	# Linha 3 (dinâmica): Barra de Fôlego — visível APENAS submerso ou recuperando até 100%
	_breath_box = VBoxContainer.new()
	_breath_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_breath_box.visible = false
	_breath_box.add_theme_constant_override("separation", 2)
	vbox.add_child(_breath_box)

	var breath_row := HBoxContainer.new()
	breath_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	breath_row.add_theme_constant_override("separation", 6)
	_breath_box.add_child(breath_row)

	var breath_tag := Label.new()
	breath_tag.text = "Ar"
	breath_tag.add_theme_font_size_override("font_size", 11)
	breath_tag.add_theme_color_override("font_color", Color(0.60, 0.88, 1.0))
	breath_row.add_child(breath_tag)

	_breath_bar = ProgressBar.new()
	_breath_bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_breath_bar.min_value = 0.0
	_breath_bar.max_value = PlayerSurvival.MAX_BREATH
	_breath_bar.value = PlayerSurvival.MAX_BREATH
	_breath_bar.show_percentage = false
	_breath_bar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_breath_bar.custom_minimum_size = Vector2(0, 10)
	var b_bg := StyleBoxFlat.new()
	b_bg.bg_color = Color(0.10, 0.16, 0.24, 0.92)
	b_bg.set_corner_radius_all(4)
	_breath_fill_style = StyleBoxFlat.new()
	_breath_fill_style.bg_color = Color(0.24, 0.74, 0.98, 1.0)
	_breath_fill_style.set_corner_radius_all(4)
	_breath_bar.add_theme_stylebox_override("background", b_bg)
	_breath_bar.add_theme_stylebox_override("fill", _breath_fill_style)
	breath_row.add_child(_breath_bar)

	# Aviso central de morte (~3s)
	_death_overlay = CenterContainer.new()
	_death_overlay.set_anchors_preset(Control.PRESET_FULL_RECT)
	_death_overlay.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_death_overlay.visible = false
	add_child(_death_overlay)

	var death_card := PanelContainer.new()
	death_card.mouse_filter = Control.MOUSE_FILTER_IGNORE
	death_card.custom_minimum_size = Vector2(320, 0)
	var dstyle := StyleBoxFlat.new()
	dstyle.bg_color = Color(0.12, 0.04, 0.05, 0.88)
	dstyle.border_color = Color(0.92, 0.30, 0.26, 0.65)
	dstyle.set_border_width_all(2)
	dstyle.set_corner_radius_all(12)
	dstyle.content_margin_left = 22
	dstyle.content_margin_right = 22
	dstyle.content_margin_top = 16
	dstyle.content_margin_bottom = 16
	death_card.add_theme_stylebox_override("panel", dstyle)
	_death_overlay.add_child(death_card)

	var dvbox := VBoxContainer.new()
	dvbox.mouse_filter = Control.MOUSE_FILTER_IGNORE
	dvbox.add_theme_constant_override("separation", 6)
	death_card.add_child(dvbox)

	_death_title = Label.new()
	_death_title.text = "Você morreu"
	_death_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_death_title.add_theme_font_size_override("font_size", 22 if mobile else 26)
	_death_title.add_theme_color_override("font_color", Color(1.0, 0.56, 0.50))
	dvbox.add_child(_death_title)

	_death_sub = Label.new()
	_death_sub.text = "Nível resetado para 1 • Renascendo na Galego's Farm..."
	_death_sub.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_death_sub.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_death_sub.add_theme_font_size_override("font_size", 13)
	_death_sub.add_theme_color_override("font_color", Color(0.92, 0.90, 0.88))
	dvbox.add_child(_death_sub)

	# Aviso temporário discreto no topo central para mortes no multiplayer
	_feed_panel = PanelContainer.new()
	_feed_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_feed_panel.visible = false
	_feed_panel.anchor_left = 0.5
	_feed_panel.anchor_top = 0.0
	_feed_panel.anchor_right = 0.5
	_feed_panel.anchor_bottom = 0.0
	_feed_panel.offset_left = -150.0
	_feed_panel.offset_top = 12.0
	_feed_panel.offset_right = 150.0
	_feed_panel.offset_bottom = 42.0
	var fstyle := StyleBoxFlat.new()
	fstyle.bg_color = Color(0.08, 0.10, 0.14, 0.78)
	fstyle.set_corner_radius_all(8)
	fstyle.content_margin_left = 12
	fstyle.content_margin_right = 12
	fstyle.content_margin_top = 5
	fstyle.content_margin_bottom = 5
	_feed_panel.add_theme_stylebox_override("panel", fstyle)
	add_child(_feed_panel)

	_feed_label = Label.new()
	_feed_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_feed_label.add_theme_font_size_override("font_size", 12)
	_feed_label.add_theme_color_override("font_color", Color(1.0, 0.78, 0.62))
	_feed_panel.add_child(_feed_label)


func _on_room_entered(_code: String, _is_host: bool, _transport: String) -> void:
	visible = true
	if _death_overlay != null:
		_death_overlay.visible = false
	if _net != null and _name_label != null:
		_name_label.text = _net.local_nickname
	if _survival == null:
		_bind_survival()


func _on_returned_to_menu(_notice: String) -> void:
	visible = false
	if _death_overlay != null:
		_death_overlay.visible = false
	if _feed_panel != null:
		_feed_panel.visible = false
	_feed_timer = 0.0


func _on_level_changed(new_level: int) -> void:
	if _level_label != null:
		_level_label.text = "Nv. %d" % maxi(new_level, 1)


func _on_hp_changed(hp: float, max_hp: float, is_healing: bool) -> void:
	if _hp_bar != null:
		_hp_bar.max_value = max_hp
		_hp_bar.value = hp
	if _hp_value_label != null:
		_hp_value_label.text = "%d" % int(ceil(hp))
	if _hp_fill_style != null:
		var ratio := clampf(hp / maxf(max_hp, 1.0), 0.0, 1.0)
		if ratio > 0.55:
			_hp_fill_style.bg_color = Color(0.24, 0.78, 0.38, 1.0)
		elif ratio > 0.25:
			_hp_fill_style.bg_color = Color(0.92, 0.68, 0.20, 1.0)
		else:
			_hp_fill_style.bg_color = Color(0.88, 0.24, 0.22, 1.0)
	if _heal_hint_label != null:
		_heal_hint_label.visible = is_healing


func _on_breath_changed(breath: float, max_breath: float, show_bar: bool) -> void:
	if _breath_box != null:
		_breath_box.visible = show_bar
	if _breath_bar != null:
		_breath_bar.max_value = max_breath
		_breath_bar.value = breath
	if _breath_fill_style != null:
		var ratio := clampf(breath / maxf(max_breath, 0.01), 0.0, 1.0)
		if ratio > 0.33:
			_breath_fill_style.bg_color = Color(0.24, 0.74, 0.98, 1.0)
		else:
			_breath_fill_style.bg_color = Color(0.95, 0.34, 0.26, 1.0)


func _on_player_died(cause: String, _respawn_delay: float) -> void:
	if _death_title != null:
		_death_title.text = "Você morreu — %s" % cause
	if _death_overlay != null:
		_death_overlay.visible = true


func _on_player_respawned(_spawn_pos: Vector3) -> void:
	if _death_overlay != null:
		_death_overlay.visible = false


func _on_peer_died_notice(_peer_id: int, nickname: String, cause: String) -> void:
	if _feed_label != null and _feed_panel != null:
		_feed_label.text = "%s morreu — %s" % [nickname, cause]
		_feed_panel.visible = true
		_feed_timer = 3.5
