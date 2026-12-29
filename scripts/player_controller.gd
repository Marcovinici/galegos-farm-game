extends CharacterBody3D
## Controlador em primeira pessoa para Desktop (WASD + Mouse) e Mobile (Touch),
## com suporte completo a nado em piscina e rio (flutuação, subir e mergulhar).

@export var walk_speed: float = 6.5
@export var sprint_speed: float = 11.0
@export var jump_velocity: float = 5.5
@export var swim_speed: float = 4.6
@export var swim_sprint_speed: float = 7.0
@export var swim_vertical_speed: float = 3.5
@export var mouse_sensitivity: float = 0.0024
@export var touch_look_sensitivity: float = 0.9
@export var terrain_path: NodePath

@onready var _head: Node3D = $Head

var _gravity: float = ProjectSettings.get_setting("physics/3d/default_gravity", 9.8)
var _yaw: float = 0.0
var _pitch: float = 0.0
var _touch_move: Vector2 = Vector2.ZERO
var _touch_sprint: bool = false
var _touch_jump_queued: bool = false
var _touch_ascend: bool = false
var _touch_dive: bool = false
var _terrain: Terrain3D = null

var _water_sensor: Area3D = null
var _water_areas: Array[Area3D] = []
var _is_swimming: bool = false
var _water_surface_y: float = -INF
var _underwater_overlay: ColorRect = null


func _ready() -> void:
	_yaw = rotation.y
	if _head != null:
		_pitch = _head.rotation.x
	if not terrain_path.is_empty():
		_terrain = get_node_or_null(terrain_path) as Terrain3D
	if not OS.has_feature("web") and not DisplayServer.is_touchscreen_available():
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	_setup_water_sensor()
	_setup_underwater_overlay()


func _setup_water_sensor() -> void:
	_water_sensor = get_node_or_null("WaterSensor") as Area3D
	if _water_sensor == null:
		_water_sensor = Area3D.new()
		_water_sensor.name = "WaterSensor"
		_water_sensor.monitoring = true
		_water_sensor.monitorable = false
		var col := CollisionShape3D.new()
		var cap := CapsuleShape3D.new()
		cap.radius = 0.35
		cap.height = 1.65
		col.shape = cap
		col.position = Vector3(0.0, 0.85, 0.0)
		_water_sensor.add_child(col)
		add_child(_water_sensor)

	_water_sensor.area_entered.connect(_on_water_area_entered)
	_water_sensor.area_exited.connect(_on_water_area_exited)


func _setup_underwater_overlay() -> void:
	var hud := get_node_or_null("../HUD")
	if hud == null:
		return
	_underwater_overlay = ColorRect.new()
	_underwater_overlay.name = "UnderwaterOverlay"
	_underwater_overlay.set_anchors_preset(Control.PRESET_FULL_RECT)
	_underwater_overlay.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_underwater_overlay.color = Color(0.05, 0.36, 0.48, 0.36)
	_underwater_overlay.visible = false
	hud.add_child(_underwater_overlay)
	hud.move_child(_underwater_overlay, 0)


func _on_water_area_entered(area: Area3D) -> void:
	if area != null and area.is_in_group("water") and not _water_areas.has(area):
		_water_areas.push_back(area)


func _on_water_area_exited(area: Area3D) -> void:
	_water_areas.erase(area)


func is_swimming() -> bool:
	return _is_swimming


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		_apply_look(-event.relative.x * mouse_sensitivity, -event.relative.y * mouse_sensitivity)
	elif event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_ESCAPE:
		if Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
			Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
		else:
			Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	elif event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
		if not DisplayServer.is_touchscreen_available() and Input.mouse_mode != Input.MOUSE_MODE_CAPTURED:
			Input.mouse_mode = Input.MOUSE_MODE_CAPTURED


func _physics_process(delta: float) -> void:
	_update_water_state()
	if _is_swimming:
		_process_swimming(delta)
	else:
		_process_ground(delta)

	move_and_slide()
	_clamp_above_terrain()
	_update_underwater_visual()


func _update_water_state() -> void:
	_water_surface_y = _compute_water_surface_y()
	if _water_surface_y == -INF:
		_is_swimming = false
		return

	var submersion := _water_surface_y - global_position.y
	if _is_swimming:
		if submersion < 0.55:
			_is_swimming = false
	else:
		if submersion >= 0.80:
			_is_swimming = true
			# Amortecimento suave ao entrar na água
			velocity.y *= 0.35


func _compute_water_surface_y() -> float:
	var best := -INF
	for i in range(_water_areas.size() - 1, -1, -1):
		var area := _water_areas[i]
		if not is_instance_valid(area):
			_water_areas.remove_at(i)
			continue
		var surf_y: float = area.global_position.y + float(area.get_meta("water_surface_local_y", 0.0))
		if surf_y > best:
			best = surf_y
	return best


func _process_ground(delta: float) -> void:
	if not is_on_floor():
		velocity.y -= _gravity * delta

	var wants_jump := Input.is_key_pressed(KEY_SPACE) or _touch_jump_queued
	_touch_jump_queued = false
	if wants_jump and is_on_floor():
		velocity.y = jump_velocity

	var move_2d := _get_move_input_2d()
	var forward := -transform.basis.z
	var right := transform.basis.x
	var wish_dir := (right * move_2d.x + forward * (-move_2d.y))
	if wish_dir.length_squared() > 1.0:
		wish_dir = wish_dir.normalized()

	var is_sprinting := Input.is_key_pressed(KEY_SHIFT) or _touch_sprint
	var speed := sprint_speed if is_sprinting else walk_speed

	velocity.x = wish_dir.x * speed
	velocity.z = wish_dir.z * speed


func _process_swimming(delta: float) -> void:
	var move_2d := _get_move_input_2d()
	var forward := -transform.basis.z
	var right := transform.basis.x
	var wish_horiz := (right * move_2d.x + forward * (-move_2d.y))
	if wish_horiz.length_squared() > 1.0:
		wish_horiz = wish_horiz.normalized()

	var is_sprinting := Input.is_key_pressed(KEY_SHIFT) or _touch_sprint
	var max_spd := swim_sprint_speed if is_sprinting else swim_speed

	# Resistência suave da água na horizontal
	var accel := 6.5 * delta
	velocity.x = lerpf(velocity.x, wish_horiz.x * max_spd, accel)
	velocity.z = lerpf(velocity.z, wish_horiz.z * max_spd, accel)

	var wants_ascend := Input.is_key_pressed(KEY_SPACE) or _touch_ascend
	var wants_dive := Input.is_key_pressed(KEY_C) or Input.is_key_pressed(KEY_CTRL) or _touch_dive
	var jump_pressed := _touch_jump_queued
	_touch_jump_queued = false

	var submersion := _water_surface_y - global_position.y
	# Altura de flutuação confortável (olhos ~0.38 m acima da linha d'água)
	var float_y := _water_surface_y - 1.22

	if wants_ascend and not wants_dive:
		if submersion <= 1.28 and (jump_pressed or is_on_wall() or Input.is_key_pressed(KEY_SPACE)):
			# Impulso para sair facilmente da piscina ou subir na margem do rio
			velocity.y = maxf(velocity.y, 5.2)
		else:
			velocity.y = lerpf(velocity.y, swim_vertical_speed, 7.5 * delta)
	elif wants_dive and not wants_ascend:
		velocity.y = lerpf(velocity.y, -swim_vertical_speed, 7.5 * delta)
	else:
		# Nado 3D leve acompanhando a inclinação da câmera quando avança submerso + flutuação natural
		var pitch_swim := 0.0
		if absf(move_2d.y) > 0.15 and absf(_pitch) > 0.25:
			pitch_swim = sin(_pitch) * (-move_2d.y) * max_spd * 0.65
		var buoyancy := clampf((float_y - global_position.y) * 3.8, -1.5, 2.4)
		var target_vy := buoyancy + pitch_swim
		# Evita saltar fora da água passivamente só por flutuação
		if global_position.y >= float_y and target_vy > 0.0:
			target_vy = 0.0
		velocity.y = lerpf(velocity.y, target_vy, 5.5 * delta)


func _update_underwater_visual() -> void:
	if _underwater_overlay == null:
		return
	var eye_y := global_position.y + 1.55
	_underwater_overlay.visible = (_water_surface_y != -INF and eye_y < _water_surface_y)


func _get_move_input_2d() -> Vector2:
	var move_2d := _get_keyboard_move()
	if _touch_move.length_squared() > 0.001:
		move_2d = _touch_move
	return move_2d


func set_touch_move(vec: Vector2) -> void:
	_touch_move = vec


func add_touch_look(norm_delta: Vector2) -> void:
	var clamped := norm_delta.limit_length(0.12)
	_apply_look(-clamped.x * touch_look_sensitivity, -clamped.y * touch_look_sensitivity)


func trigger_touch_jump() -> void:
	_touch_jump_queued = true


func set_touch_sprint(active: bool) -> void:
	_touch_sprint = active


func set_touch_ascend(active: bool) -> void:
	_touch_ascend = active


func set_touch_dive(active: bool) -> void:
	_touch_dive = active


func _apply_look(delta_yaw: float, delta_pitch: float) -> void:
	_yaw += delta_yaw
	_pitch = clampf(_pitch + delta_pitch, -1.45, 1.45)
	rotation.y = _yaw
	if _head != null:
		_head.rotation.x = _pitch


func _get_keyboard_move() -> Vector2:
	var x := 0.0
	var y := 0.0
	if Input.is_key_pressed(KEY_D):
		x += 1.0
	if Input.is_key_pressed(KEY_A):
		x -= 1.0
	if Input.is_key_pressed(KEY_S):
		y += 1.0
	if Input.is_key_pressed(KEY_W):
		y -= 1.0
	var v := Vector2(x, y)
	return v.normalized() if v.length_squared() > 1.0 else v


func _clamp_above_terrain() -> void:
	if _terrain == null or _terrain.data == null:
		return
	var h: float = _terrain.data.get_height(global_position)
	if not is_nan(h) and global_position.y < h:
		global_position.y = h
		if velocity.y < 0.0:
			velocity.y = 0.0
