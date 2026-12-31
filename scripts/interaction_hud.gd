extends Control
## HUD de interação contextual e mira da espingarda (Subetapa 5A):
## - Desktop: exibe prompt "[E] <Ação>" quando há alvo válido ou sentado
## - Mira central discreta + hitmarker rápido ao acertar hitbox regional (vermelho = cabeça)
## - Indicador discreto "Espingarda • ∞" no canto inferior direito (desktop) quando equipada.

@export var player_path: NodePath = NodePath("../../Player")
@export var touch_controls_path: NodePath = NodePath("../TouchControls")

var _player: Node = null
var _touch_controls: Control = null

var _prompt_panel: PanelContainer
var _prompt_label: Label
var _weapon_panel: PanelContainer
var _weapon_label: Label

var _prompt_text: String = ""
var _prompt_active: bool = false
var _carrying_type: String = ""
var _carry_valid: bool = false
var _carry_hint: String = ""
var _shotgun_equipped: bool = false
var _shotgun_can_fire: bool = false
var _hitmarker_timer: float = 0.0
var _hitmarker_color: Color = Color.WHITE


func _ready() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE

	_player = get_node_or_null(player_path)
	_touch_controls = get_node_or_null(touch_controls_path) as Control
	_build_ui()

	if _player != null:
		if _player.has_signal("interaction_prompt_changed"):
			_player.interaction_prompt_changed.connect(_on_prompt_changed)
		if _player.has_signal("shotgun_state_changed"):
			_player.shotgun_state_changed.connect(_on_shotgun_state_changed)
		if _player.has_signal("shotgun_hit_feedback"):
			_player.shotgun_hit_feedback.connect(_on_hit_feedback)
		if _player.has_signal("vehicle_carry_changed"):
			_player.vehicle_carry_changed.connect(_on_vehicle_carry_changed)


func _process(delta: float) -> void:
	var gameplay_on: bool = _player != null and _player.has_method("is_controls_enabled") and bool(_player.is_controls_enabled())
	var touch_on: bool = _touch_controls != null and _touch_controls.visible

	if _hitmarker_timer > 0.0:
		_hitmarker_timer = maxf(0.0, _hitmarker_timer - delta)

	if _prompt_panel != null:
		# No mobile os botões dinâmicos em TouchControls assumem o prompt
		var show_carry := not _carrying_type.is_empty()
		_prompt_panel.visible = gameplay_on and (_prompt_active or show_carry) and not touch_on
	if _weapon_panel != null:
		_weapon_panel.visible = gameplay_on and _shotgun_equipped and not touch_on

	queue_redraw()


func _draw() -> void:
	var gameplay_on: bool = _player != null and _player.has_method("is_controls_enabled") and bool(_player.is_controls_enabled())
	if not gameplay_on:
		return

	var center := get_viewport_rect().size * 0.5
	if _shotgun_equipped and _shotgun_can_fire:
		# Mira leve de espingarda (4 tracinhos + ponto central)
		var col := Color(1.0, 1.0, 1.0, 0.85)
		var gap := 6.0
		var seg := 7.0
		draw_line(center + Vector2(-gap - seg, 0), center + Vector2(-gap, 0), col, 2.0)
		draw_line(center + Vector2(gap, 0), center + Vector2(gap + seg, 0), col, 2.0)
		draw_line(center + Vector2(0, -gap - seg), center + Vector2(0, -gap), col, 2.0)
		draw_line(center + Vector2(0, gap), center + Vector2(0, gap + seg), col, 2.0)
		draw_circle(center, 1.8, col)
	else:
		# Ponto central discreto para facilitar mirar em objetos interativos
		draw_circle(center, 2.2, Color(1.0, 1.0, 1.0, 0.60))

	if _hitmarker_timer > 0.0:
		var alpha := clampf(_hitmarker_timer / 0.18, 0.0, 1.0)
		var hc := Color(_hitmarker_color.r, _hitmarker_color.g, _hitmarker_color.b, alpha)
		var d1 := 5.0
		var d2 := 13.0
		draw_line(center + Vector2(-d2, -d2), center + Vector2(-d1, -d1), hc, 2.5)
		draw_line(center + Vector2(d1, -d1), center + Vector2(d2, -d2), hc, 2.5)
		draw_line(center + Vector2(-d2, d2), center + Vector2(-d1, d1), hc, 2.5)
		draw_line(center + Vector2(d1, d1), center + Vector2(d2, d2), hc, 2.5)


func _build_ui() -> void:
	# Prompt "[E] <Ação>" no centro inferior (Desktop)
	_prompt_panel = PanelContainer.new()
	_prompt_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_prompt_panel.visible = false
	_prompt_panel.anchor_left = 0.5
	_prompt_panel.anchor_top = 1.0
	_prompt_panel.anchor_right = 0.5
	_prompt_panel.anchor_bottom = 1.0
	_prompt_panel.offset_left = -150.0
	_prompt_panel.offset_top = -94.0
	_prompt_panel.offset_right = 150.0
	_prompt_panel.offset_bottom = -56.0
	var pstyle := StyleBoxFlat.new()
	pstyle.bg_color = Color(0.06, 0.09, 0.13, 0.84)
	pstyle.border_color = Color(0.95, 0.84, 0.46, 0.55)
	pstyle.set_border_width_all(1)
	pstyle.set_corner_radius_all(9)
	pstyle.content_margin_left = 14
	pstyle.content_margin_right = 14
	pstyle.content_margin_top = 7
	pstyle.content_margin_bottom = 7
	_prompt_panel.add_theme_stylebox_override("panel", pstyle)
	add_child(_prompt_panel)

	_prompt_label = Label.new()
	_prompt_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_prompt_label.add_theme_font_size_override("font_size", 15)
	_prompt_label.add_theme_color_override("font_color", Color(0.98, 0.96, 0.88))
	_prompt_panel.add_child(_prompt_label)

	# Indicador discreto da espingarda equipada (Desktop)
	_weapon_panel = PanelContainer.new()
	_weapon_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_weapon_panel.visible = false
	_weapon_panel.anchor_left = 1.0
	_weapon_panel.anchor_top = 1.0
	_weapon_panel.anchor_right = 1.0
	_weapon_panel.anchor_bottom = 1.0
	_weapon_panel.offset_left = -256.0
	_weapon_panel.offset_top = -54.0
	_weapon_panel.offset_right = -16.0
	_weapon_panel.offset_bottom = -16.0
	var wstyle := StyleBoxFlat.new()
	wstyle.bg_color = Color(0.07, 0.10, 0.14, 0.76)
	wstyle.border_color = Color(0.85, 0.85, 0.80, 0.25)
	wstyle.set_border_width_all(1)
	wstyle.set_corner_radius_all(8)
	wstyle.content_margin_left = 10
	wstyle.content_margin_right = 10
	wstyle.content_margin_top = 6
	wstyle.content_margin_bottom = 6
	_weapon_panel.add_theme_stylebox_override("panel", wstyle)
	add_child(_weapon_panel)

	_weapon_label = Label.new()
	_weapon_label.text = "Espingarda • ∞  |  [G] Soltar"
	_weapon_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_weapon_label.add_theme_font_size_override("font_size", 14)
	_weapon_label.add_theme_color_override("font_color", Color(0.98, 0.90, 0.68))
	_weapon_panel.add_child(_weapon_label)


func _on_prompt_changed(action_text: String, active: bool) -> void:
	_prompt_text = action_text
	_prompt_active = active and not action_text.is_empty()
	_refresh_prompt_label()


func _on_vehicle_carry_changed(vtype: String, can_place: bool, hint_text: String) -> void:
	_carrying_type = vtype
	_carry_valid = can_place
	_carry_hint = hint_text
	_refresh_prompt_label()


func _refresh_prompt_label() -> void:
	if _prompt_label == null:
		return
	if not _carrying_type.is_empty():
		if _carry_valid:
			_prompt_label.text = "[E / Clique] %s  |  [G] Cancelar" % _carry_hint
			_prompt_label.add_theme_color_override("font_color", Color(0.66, 0.98, 0.74))
		else:
			_prompt_label.text = "%s  |  [G] Cancelar" % _carry_hint
			_prompt_label.add_theme_color_override("font_color", Color(1.0, 0.62, 0.56))
	elif _prompt_active:
		_prompt_label.text = "[E] %s" % _prompt_text
		_prompt_label.add_theme_color_override("font_color", Color(0.98, 0.96, 0.88))
	else:
		_prompt_label.text = ""


func _on_shotgun_state_changed(equipped: bool, can_fire: bool) -> void:
	_shotgun_equipped = equipped
	_shotgun_can_fire = can_fire
	if _weapon_label != null:
		_weapon_label.text = "Espingarda • ∞  |  [G] Soltar" if can_fire else "Espingarda (guardada)  |  [G] Soltar"


func _on_hit_feedback(hit_region: String) -> void:
	_hitmarker_timer = 0.20
	_hitmarker_color = Color(1.0, 0.24, 0.22) if hit_region == "head" else Color(1.0, 0.96, 0.86)
