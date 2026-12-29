extends Control
## Controles touch simples para dispositivos móveis (joystick virtual + giro de câmera + Pular/Subir, Mergulhar e Correr).
## Pressione T no desktop para alternar a visualização para testes.

@export var player_path: NodePath
@export var joystick_radius: float = 76.0
@export var knob_radius: float = 28.0
@export var deadzone: float = 0.14

var _player: Node = null
var _move_finger: int = -1
var _look_finger: int = -1
var _last_look_pos: Vector2 = Vector2.ZERO
var _joy_center: Vector2 = Vector2.ZERO
var _joy_knob: Vector2 = Vector2.ZERO
var _touch_active: bool = false
var _was_swimming: bool = false

var _jump_btn: Button
var _sprint_btn: Button
var _dive_btn: Button


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	if not player_path.is_empty():
		_player = get_node_or_null(player_path)

	_create_action_buttons()
	_update_joystick_home()

	_touch_active = EnvironmentSkyLoader.is_mobile_profile()
	visible = _touch_active


func _process(_delta: float) -> void:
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


func _notification(what: int) -> void:
	if what == NOTIFICATION_RESIZED:
		_update_joystick_home()


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_T:
		_touch_active = not _touch_active
		visible = _touch_active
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
		if event.position.x < split_x and _move_finger == -1:
			_move_finger = event.index
			_joy_center = event.position
			_joy_knob = event.position
			queue_redraw()
			get_viewport().set_input_as_handled()
		elif event.position.x >= split_x and _look_finger == -1:
			if not _is_over_action_buttons(event.position):
				_look_finger = event.index
				_last_look_pos = event.position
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
		# Descarta saltos anômalos de índice de toque no navegador mobile
		if norm_delta.length() <= 0.15 and _player != null and _player.has_method("add_touch_look"):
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


func _is_over_action_buttons(pos: Vector2) -> bool:
	if _jump_btn.get_global_rect().has_point(pos) or _sprint_btn.get_global_rect().has_point(pos):
		return true
	if _dive_btn.visible and _dive_btn.get_global_rect().has_point(pos):
		return true
	return false
