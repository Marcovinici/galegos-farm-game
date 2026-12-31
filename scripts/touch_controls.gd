extends Control
## Controles touch simples para dispositivos móveis (joystick virtual + giro de câmera + Pular/Subir, Mergulhar e Correr).
## Oculto automaticamente enquanto o menu inicial está aberto; pressione T no desktop durante o jogo para testes.

@export var player_path: NodePath
@export var room_hud_path: NodePath = NodePath("../RoomHUD")
@export var joystick_radius: float = 76.0
@export var knob_radius: float = 28.0
@export var deadzone: float = 0.14

var _player: Node = null
var _room_hud: Node = null
var _move_finger: int = -1
var _look_finger: int = -1
var _last_look_pos: Vector2 = Vector2.ZERO
var _look_skip_first_drag: bool = false
var _joy_center: Vector2 = Vector2.ZERO
var _joy_knob: Vector2 = Vector2.ZERO
var _touch_active: bool = false
var _was_swimming: bool = false

var _jump_btn: Button
var _sprint_btn: Button
var _dive_btn: Button
var _interact_btn: Button
var _fire_btn: Button
var _drop_btn: Button
var _place_btn: Button
var _cancel_carry_btn: Button
var _in_vehicle: bool = false
var _carrying_vehicle: bool = false


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	if not player_path.is_empty():
		_player = get_node_or_null(player_path)
	if not room_hud_path.is_empty():
		_room_hud = get_node_or_null(room_hud_path)

	_create_action_buttons()
	_update_joystick_home()

	if _player != null:
		if _player.has_signal("interaction_prompt_changed"):
			_player.interaction_prompt_changed.connect(_on_interaction_prompt_changed)
		if _player.has_signal("shotgun_state_changed"):
			_player.shotgun_state_changed.connect(_on_shotgun_state_changed)
		if _player.has_signal("vehicle_carry_changed"):
			_player.vehicle_carry_changed.connect(_on_vehicle_carry_changed)
		if _player.has_signal("vehicle_ride_changed"):
			_player.vehicle_ride_changed.connect(_on_vehicle_ride_changed)

	_touch_active = EnvironmentSkyLoader.is_mobile_profile()
	_refresh_visibility()


func _process(_delta: float) -> void:
	_refresh_visibility()
	if not visible or _player == null or not _player.has_method("is_swimming"):
		return
	var swimming: bool = _player.is_swimming()
	if swimming != _was_swimming:
		_was_swimming = swimming
		_jump_btn.text = "Subir" if swimming else "Pular"
		_sprint_btn.text = "Nadar+" if swimming else "Correr"
		_dive_btn.visible = swimming
		if not swimming:
			if _player.has_method("set_touch_ascend"):
				_player.set_touch_ascend(false)
			if _player.has_method("set_touch_dive"):
				_player.set_touch_dive(false)


func _refresh_visibility() -> void:
	var gameplay_on := false
	if _player != null and _player.has_method("is_controls_enabled"):
		gameplay_on = _player.is_controls_enabled()
	var should_show := _touch_active and gameplay_on
	if visible and not should_show:
		_move_finger = -1
		_look_finger = -1
		_look_skip_first_drag = false
		_update_joystick_home()
	visible = should_show


func _notification(what: int) -> void:
	if what == NOTIFICATION_RESIZED:
		_update_joystick_home()


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_T:
		if _player != null and _player.has_method("is_controls_enabled") and _player.is_controls_enabled():
			_touch_active = not _touch_active
			_refresh_visibility()
			if not visible and _player != null:
				if _player.has_method("set_touch_move"):
					_player.set_touch_move(Vector2.ZERO)
				if _player.has_method("set_touch_ascend"):
					_player.set_touch_ascend(false)
				if _player.has_method("set_touch_dive"):
					_player.set_touch_dive(false)
		return

	if not visible:
		return

	if event is InputEventScreenTouch:
		_handle_screen_touch(event)
	elif event is InputEventScreenDrag:
		_handle_screen_drag(event)


func _handle_screen_touch(event: InputEventScreenTouch) -> void:
	var split_x := get_viewport_rect().size.x * 0.38
	if event.pressed:
		if _is_over_action_buttons(event.position):
			return
		if event.position.x < split_x and _move_finger == -1:
			_move_finger = event.index
			_joy_center = event.position
			_joy_knob = event.position
			queue_redraw()
			get_viewport().set_input_as_handled()
		elif event.position.x >= split_x and _look_finger == -1:
			_look_finger = event.index
			_last_look_pos = event.position
			_look_skip_first_drag = true
			get_viewport().set_input_as_handled()
	else:
		if event.index == _move_finger:
			_move_finger = -1
			_update_joystick_home()
			if _player != null and _player.has_method("set_touch_move"):
				_player.set_touch_move(Vector2.ZERO)
			queue_redraw()
			get_viewport().set_input_as_handled()
		elif event.index == _look_finger:
			_look_finger = -1
			_look_skip_first_drag = false
			get_viewport().set_input_as_handled()


func _handle_screen_drag(event: InputEventScreenDrag) -> void:
	if event.index == _move_finger:
		var offset := event.position - _joy_center
		if offset.length() > joystick_radius:
			offset = offset.normalized() * joystick_radius
		_joy_knob = _joy_center + offset
		if _player != null and _player.has_method("set_touch_move"):
			var raw := offset / joystick_radius
			var mag := raw.length()
			if mag < deadzone:
				_player.set_touch_move(Vector2.ZERO)
			else:
				var scaled_mag := pow((mag - deadzone) / (1.0 - deadzone), 1.4)
				_player.set_touch_move(raw.normalized() * clampf(scaled_mag, 0.0, 1.0))
		queue_redraw()
		get_viewport().set_input_as_handled()
	elif event.index == _look_finger:
		var raw_delta := event.position - _last_look_pos
		_last_look_pos = event.position
		var vp_h := maxf(get_viewport_rect().size.y, 300.0)
		var norm_delta := raw_delta / vp_h
		if _look_skip_first_drag:
			_look_skip_first_drag = false
			# Descarta salto inicial de toque ao encostar/trocar o dedo na tela
			if norm_delta.length() > 0.055:
				get_viewport().set_input_as_handled()
				return
		# Filtro contra saltos bruscos de múltiplos toques no navegador mobile
		if norm_delta.length() <= 0.22 and _player != null and _player.has_method("add_touch_look"):
			_player.add_touch_look(norm_delta)
		get_viewport().set_input_as_handled()


func _draw() -> void:
	if not visible:
		return
	draw_circle(_joy_center, joystick_radius, Color(1.0, 1.0, 1.0, 0.16))
	draw_arc(_joy_center, joystick_radius, 0.0, TAU, 32, Color(1.0, 1.0, 1.0, 0.35), 2.0)
	draw_circle(_joy_knob, knob_radius, Color(1.0, 1.0, 1.0, 0.45))


func _update_joystick_home() -> void:
	var vp := get_viewport_rect().size
	_joy_center = Vector2(110.0, maxf(vp.y - 110.0, 110.0))
	_joy_knob = _joy_center


func _create_action_buttons() -> void:
	_jump_btn = Button.new()
	_jump_btn.text = "Pular"
	_jump_btn.custom_minimum_size = Vector2(88, 56)
	_jump_btn.anchor_left = 1.0
	_jump_btn.anchor_top = 1.0
	_jump_btn.anchor_right = 1.0
	_jump_btn.anchor_bottom = 1.0
	_jump_btn.offset_left = -124.0
	_jump_btn.offset_top = -96.0
	_jump_btn.offset_right = -36.0
	_jump_btn.offset_bottom = -40.0
	_jump_btn.focus_mode = Control.FOCUS_NONE
	_jump_btn.button_down.connect(func() -> void:
		if _player != null:
			if _player.has_method("trigger_touch_jump"):
				_player.trigger_touch_jump()
			if _player.has_method("set_touch_ascend"):
				_player.set_touch_ascend(true)
	)
	_jump_btn.button_up.connect(func() -> void:
		if _player != null and _player.has_method("set_touch_ascend"):
			_player.set_touch_ascend(false)
	)
	add_child(_jump_btn)

	_sprint_btn = Button.new()
	_sprint_btn.text = "Correr"
	_sprint_btn.toggle_mode = true
	_sprint_btn.custom_minimum_size = Vector2(88, 46)
	_sprint_btn.anchor_left = 1.0
	_sprint_btn.anchor_top = 1.0
	_sprint_btn.anchor_right = 1.0
	_sprint_btn.anchor_bottom = 1.0
	_sprint_btn.offset_left = -124.0
	_sprint_btn.offset_top = -154.0
	_sprint_btn.offset_right = -36.0
	_sprint_btn.offset_bottom = -108.0
	_sprint_btn.focus_mode = Control.FOCUS_NONE
	_sprint_btn.toggled.connect(func(pressed: bool) -> void:
		if _player != null and _player.has_method("set_touch_sprint"):
			_player.set_touch_sprint(pressed)
	)
	add_child(_sprint_btn)

	_dive_btn = Button.new()
	_dive_btn.text = "Mergulhar"
	_dive_btn.visible = false
	_dive_btn.custom_minimum_size = Vector2(96, 52)
	_dive_btn.anchor_left = 1.0
	_dive_btn.anchor_top = 1.0
	_dive_btn.anchor_right = 1.0
	_dive_btn.anchor_bottom = 1.0
	_dive_btn.offset_left = -232.0
	_dive_btn.offset_top = -94.0
	_dive_btn.offset_right = -136.0
	_dive_btn.offset_bottom = -42.0
	_dive_btn.focus_mode = Control.FOCUS_NONE
	_dive_btn.button_down.connect(func() -> void:
		if _player != null and _player.has_method("set_touch_dive"):
			_player.set_touch_dive(true)
	)
	_dive_btn.button_up.connect(func() -> void:
		if _player != null and _player.has_method("set_touch_dive"):
			_player.set_touch_dive(false)
	)
	add_child(_dive_btn)

	# Botão dinâmico "Interagir" (aparece somente quando há alvo válido ou sentado)
	_interact_btn = Button.new()
	_interact_btn.text = "Interagir"
	_interact_btn.visible = false
	_interact_btn.custom_minimum_size = Vector2(140, 48)
	_interact_btn.anchor_left = 0.5
	_interact_btn.anchor_top = 1.0
	_interact_btn.anchor_right = 0.5
	_interact_btn.anchor_bottom = 1.0
	_interact_btn.offset_left = -88.0
	_interact_btn.offset_top = -94.0
	_interact_btn.offset_right = 88.0
	_interact_btn.offset_bottom = -44.0
	_interact_btn.focus_mode = Control.FOCUS_NONE
	_interact_btn.add_theme_font_size_override("font_size", 14)
	var istyle := StyleBoxFlat.new()
	istyle.bg_color = Color(0.14, 0.52, 0.36, 0.90)
	istyle.border_color = Color(0.84, 0.98, 0.86, 0.65)
	istyle.set_border_width_all(1)
	istyle.set_corner_radius_all(10)
	_interact_btn.add_theme_stylebox_override("normal", istyle)
	_interact_btn.pressed.connect(func() -> void:
		if _player != null and _player.has_method("trigger_interact"):
			_player.trigger_interact()
	)
	add_child(_interact_btn)

	# Botão dinâmico "Atirar" (aparece no mobile quando a espingarda está equipada e pronta)
	_fire_btn = Button.new()
	_fire_btn.text = "Atirar"
	_fire_btn.visible = false
	_fire_btn.custom_minimum_size = Vector2(96, 54)
	_fire_btn.anchor_left = 1.0
	_fire_btn.anchor_top = 1.0
	_fire_btn.anchor_right = 1.0
	_fire_btn.anchor_bottom = 1.0
	_fire_btn.offset_left = -232.0
	_fire_btn.offset_top = -156.0
	_fire_btn.offset_right = -136.0
	_fire_btn.offset_bottom = -102.0
	_fire_btn.focus_mode = Control.FOCUS_NONE
	_fire_btn.add_theme_font_size_override("font_size", 15)
	var fstyle := StyleBoxFlat.new()
	fstyle.bg_color = Color(0.76, 0.24, 0.18, 0.90)
	fstyle.border_color = Color(1.0, 0.82, 0.65, 0.65)
	fstyle.set_border_width_all(1)
	fstyle.set_corner_radius_all(10)
	_fire_btn.add_theme_stylebox_override("normal", fstyle)
	_fire_btn.pressed.connect(func() -> void:
		if _player != null and _player.has_method("trigger_fire_shotgun"):
			_player.trigger_fire_shotgun()
	)
	add_child(_fire_btn)

	# Botão discreto "Soltar" (aparece no mobile quando a espingarda está equipada)
	_drop_btn = Button.new()
	_drop_btn.text = "Soltar"
	_drop_btn.visible = false
	_drop_btn.custom_minimum_size = Vector2(96, 38)
	_drop_btn.anchor_left = 1.0
	_drop_btn.anchor_top = 1.0
	_drop_btn.anchor_right = 1.0
	_drop_btn.anchor_bottom = 1.0
	_drop_btn.offset_left = -232.0
	_drop_btn.offset_top = -202.0
	_drop_btn.offset_right = -136.0
	_drop_btn.offset_bottom = -164.0
	_drop_btn.focus_mode = Control.FOCUS_NONE
	_drop_btn.add_theme_font_size_override("font_size", 13)
	var dstyle := StyleBoxFlat.new()
	dstyle.bg_color = Color(0.24, 0.28, 0.34, 0.86)
	dstyle.border_color = Color(0.84, 0.86, 0.90, 0.50)
	dstyle.set_border_width_all(1)
	dstyle.set_corner_radius_all(8)
	_drop_btn.add_theme_stylebox_override("normal", dstyle)
	_drop_btn.pressed.connect(func() -> void:
		if _player != null and _player.has_method("drop_shotgun"):
			_player.drop_shotgun()
	)
	add_child(_drop_btn)

	# Botões dinâmicos de posicionar / cancelar veículo no mobile
	_place_btn = Button.new()
	_place_btn.text = "Colocar"
	_place_btn.visible = false
	_place_btn.custom_minimum_size = Vector2(126, 48)
	_place_btn.anchor_left = 0.5
	_place_btn.anchor_top = 1.0
	_place_btn.anchor_right = 0.5
	_place_btn.anchor_bottom = 1.0
	_place_btn.offset_left = -126.0
	_place_btn.offset_top = -94.0
	_place_btn.offset_right = 4.0
	_place_btn.offset_bottom = -44.0
	_place_btn.focus_mode = Control.FOCUS_NONE
	_place_btn.add_theme_font_size_override("font_size", 14)
	var pstyle := StyleBoxFlat.new()
	pstyle.bg_color = Color(0.16, 0.58, 0.34, 0.92)
	pstyle.set_corner_radius_all(10)
	_place_btn.add_theme_stylebox_override("normal", pstyle)
	_place_btn.pressed.connect(func() -> void:
		if _player != null and _player.has_method("try_place_carried_vehicle"):
			_player.try_place_carried_vehicle()
	)
	add_child(_place_btn)

	_cancel_carry_btn = Button.new()
	_cancel_carry_btn.text = "Cancelar"
	_cancel_carry_btn.visible = false
	_cancel_carry_btn.custom_minimum_size = Vector2(104, 48)
	_cancel_carry_btn.anchor_left = 0.5
	_cancel_carry_btn.anchor_top = 1.0
	_cancel_carry_btn.anchor_right = 0.5
	_cancel_carry_btn.anchor_bottom = 1.0
	_cancel_carry_btn.offset_left = 14.0
	_cancel_carry_btn.offset_top = -94.0
	_cancel_carry_btn.offset_right = 118.0
	_cancel_carry_btn.offset_bottom = -44.0
	_cancel_carry_btn.focus_mode = Control.FOCUS_NONE
	_cancel_carry_btn.add_theme_font_size_override("font_size", 14)
	var cstyle := StyleBoxFlat.new()
	cstyle.bg_color = Color(0.58, 0.22, 0.20, 0.90)
	cstyle.set_corner_radius_all(10)
	_cancel_carry_btn.add_theme_stylebox_override("normal", cstyle)
	_cancel_carry_btn.pressed.connect(func() -> void:
		if _player != null and _player.has_method("cancel_carrying_vehicle"):
			_player.cancel_carrying_vehicle()
	)
	add_child(_cancel_carry_btn)


func _on_interaction_prompt_changed(action_text: String, active: bool) -> void:
	if _interact_btn == null:
		return
	_interact_btn.visible = active and not action_text.is_empty() and not _carrying_vehicle
	_interact_btn.text = action_text if _interact_btn.visible else "Interagir"


func _on_shotgun_state_changed(equipped: bool, can_fire: bool) -> void:
	if _fire_btn != null:
		_fire_btn.visible = equipped and can_fire
	if _drop_btn != null:
		_drop_btn.visible = equipped and not _carrying_vehicle


func _on_vehicle_carry_changed(vtype: String, can_place: bool, hint_text: String) -> void:
	_carrying_vehicle = not vtype.is_empty()
	if _place_btn != null:
		_place_btn.visible = _carrying_vehicle
		_place_btn.disabled = not can_place
		_place_btn.text = "Colocar" if can_place else hint_text.substr(0, 18)
	if _cancel_carry_btn != null:
		_cancel_carry_btn.visible = _carrying_vehicle
	if _interact_btn != null and _carrying_vehicle:
		_interact_btn.visible = false


func _on_vehicle_ride_changed(in_vehicle: bool, _vtype: String, _role: String) -> void:
	_in_vehicle = in_vehicle
	if _jump_btn != null:
		_jump_btn.visible = not in_vehicle
	if _sprint_btn != null:
		_sprint_btn.visible = not in_vehicle
	if _dive_btn != null and in_vehicle:
		_dive_btn.visible = false


func _is_over_action_buttons(pos: Vector2) -> bool:
	if _jump_btn.visible and _jump_btn.get_global_rect().has_point(pos):
		return true
	if _sprint_btn.visible and _sprint_btn.get_global_rect().has_point(pos):
		return true
	if _dive_btn.visible and _dive_btn.get_global_rect().has_point(pos):
		return true
	if _interact_btn != null and _interact_btn.visible and _interact_btn.get_global_rect().has_point(pos):
		return true
	if _fire_btn != null and _fire_btn.visible and _fire_btn.get_global_rect().has_point(pos):
		return true
	if _drop_btn != null and _drop_btn.visible and _drop_btn.get_global_rect().has_point(pos):
		return true
	if _place_btn != null and _place_btn.visible and _place_btn.get_global_rect().has_point(pos):
		return true
	if _cancel_carry_btn != null and _cancel_carry_btn.visible and _cancel_carry_btn.get_global_rect().has_point(pos):
		return true
	if _room_hud != null and _room_hud.has_method("is_point_over_hud") and _room_hud.is_point_over_hud(pos):
		return true
	return false
