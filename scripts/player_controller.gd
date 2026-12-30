extends CharacterBody3D
## Controlador em primeira pessoa para Desktop (WASD + Mouse) e Mobile (Touch),
## com nado (piscina/rio), sensores de sobrevivência (submersão/cura/queda)
## e integração multiplayer (estado de animação e bloqueio no menu/morte).

const MAX_PITCH_RAD := deg_to_rad(85.0)

@export var walk_speed: float = 6.5
@export var sprint_speed: float = 11.0
@export var jump_velocity: float = 5.5
@export var swim_speed: float = 4.6
@export var swim_sprint_speed: float = 7.0
@export var swim_vertical_speed: float = 3.5
@export var mouse_sensitivity: float = 0.0024
@export var touch_look_sensitivity: float = 2.35
@export var terrain_path: NodePath

@onready var _head: Node3D = $Head
@onready var _local_avatar: Node3D = get_node_or_null("LocalAvatar") as Node3D

var _gravity: float = ProjectSettings.get_setting("physics/3d/default_gravity", 9.8)
var _yaw: float = 0.0
var _pitch: float = 0.0
var _touch_move: Vector2 = Vector2.ZERO
var _touch_sprint: bool = false
var _touch_jump_queued: bool = false
var _touch_ascend: bool = false
var _touch_dive: bool = false
var _terrain: Terrain3D = null
var _controls_enabled: bool = false

var _water_sensor: Area3D = null
var _water_areas: Array[Area3D] = []
var _heal_areas: Array[Area3D] = []
var _is_swimming: bool = false
var _water_surface_y: float = -INF
var _underwater_overlay: ColorRect = null

var _survival: PlayerSurvival = null
var _was_airborne: bool = false
var _fall_peak_y: float = 0.0
var _max_fall_speed: float = 0.0
var _fall_grace_frames: int = 0


func _ready() -> void:
	collision_layer = 1
	collision_mask = 1
	_yaw = rotation.y
	if _head != null:
		_pitch = clampf(_head.rotation.x, -MAX_PITCH_RAD, MAX_PITCH_RAD)
	if _local_avatar != null:
		# Corpo do jogador local permanece oculto e inativo para a própria câmera FPS
		_local_avatar.visible = false
		_local_avatar.process_mode = Node.PROCESS_MODE_DISABLED
	if not terrain_path.is_empty():
		_terrain = get_node_or_null(terrain_path) as Terrain3D
	_survival = get_node_or_null("Survival") as PlayerSurvival
	if _survival == null:
		_survival = PlayerSurvival.new()
		_survival.name = "Survival"
		add_child(_survival)
	_setup_water_sensor()
	_setup_underwater_overlay()


func get_survival() -> PlayerSurvival:
	return _survival


func set_controls_enabled(enabled: bool) -> void:
	_controls_enabled = enabled
	_touch_move = Vector2.ZERO
	_touch_sprint = false
	_touch_jump_queued = false
	_touch_ascend = false
	_touch_dive = false
	reset_fall_tracking(3)
	if enabled:
		if not OS.has_feature("web") and not DisplayServer.is_touchscreen_available():
			Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	else:
		velocity = Vector3.ZERO
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
		if _underwater_overlay != null:
			_underwater_overlay.visible = false


func teleport_and_reset_physics(pos: Vector3) -> void:
	global_position = pos
	velocity = Vector3.ZERO
	_is_swimming = false
	_water_surface_y = -INF
	reset_fall_tracking(4)
	if _underwater_overlay != null:
		_underwater_overlay.visible = false


func reset_fall_tracking(grace_frames: int = 0) -> void:
	_was_airborne = false
	_fall_peak_y = global_position.y
	_max_fall_speed = 0.0
	_fall_grace_frames = maxi(_fall_grace_frames, grace_frames)


func is_controls_enabled() -> bool:
	return _controls_enabled


func get_head_pitch() -> float:
	return _pitch


func get_anim_state() -> int:
	if _is_swimming:
		return AvatarHelper.AnimState.SWIM
	var horiz_speed := Vector2(velocity.x, velocity.z).length()
	if horiz_speed > 7.5:
		return AvatarHelper.AnimState.RUN
	if horiz_speed > 0.35:
		return AvatarHelper.AnimState.WALK
	return AvatarHelper.AnimState.IDLE


func _setup_water_sensor() -> void:
	_water_sensor = get_node_or_null("WaterSensor") as Area3D
	if _water_sensor == null:
		_water_sensor = Area3D.new()
		_water_sensor.name = "WaterSensor"
		_water_sensor.collision_layer = 0
		_water_sensor.collision_mask = 1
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

	_water_sensor.area_entered.connect(_on_sensor_area_entered)
	_water_sensor.area_exited.connect(_on_sensor_area_exited)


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


func _on_sensor_area_entered(area: Area3D) -> void:
	if area == null:
		return
	if area.is_in_group("water") and not _water_areas.has(area):
		_water_areas.push_back(area)
	if area.is_in_group("heal_zone") and not _heal_areas.has(area):
		_heal_areas.push_back(area)


func _on_sensor_area_exited(area: Area3D) -> void:
	if area == null:
		return
	_water_areas.erase(area)
	_heal_areas.erase(area)


func is_swimming() -> bool:
	return _is_swimming


func is_head_submerged() -> bool:
	var eye_y := global_position.y + 1.55
	return _water_surface_y != -INF and eye_y < _water_surface_y


func is_in_heal_zone() -> bool:
	if _water_sensor != null:
		for area in _water_sensor.get_overlapping_areas():
			if is_instance_valid(area) and area.is_in_group("heal_zone"):
				return true
	for i in range(_heal_areas.size() - 1, -1, -1):
		if not is_instance_valid(_heal_areas[i]):
			_heal_areas.remove_at(i)
	return not _heal_areas.is_empty()


func _unhandled_input(event: InputEvent) -> void:
	if not _controls_enabled:
		return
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
	if not _controls_enabled:
		return

	if _fall_grace_frames > 0:
		_fall_grace_frames -= 1

	_update_water_state()
	if _is_swimming:
		reset_fall_tracking(0)
		_process_swimming(delta)
	else:
		_process_ground(delta)
		if not is_on_floor():
			if not _was_airborne:
				_was_airborne = true
				_fall_peak_y = global_position.y
				_max_fall_speed = maxf(0.0, -velocity.y)
			else:
				_fall_peak_y = maxf(_fall_peak_y, global_position.y)
				_max_fall_speed = maxf(_max_fall_speed, -velocity.y)

	move_and_slide()
	var terrain_landed := _clamp_above_terrain()

	if _is_swimming:
		reset_fall_tracking(0)
	elif _was_airborne and (is_on_floor() or terrain_landed):
		var fall_height := _fall_peak_y - global_position.y
		var impact_speed := _max_fall_speed
		_was_airborne = false
		_fall_peak_y = global_position.y
		_max_fall_speed = 0.0
		if _fall_grace_frames <= 0 and _survival != null:
			_survival.apply_fall_impact(fall_height, impact_speed)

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
			velocity.y *= 0.35
			reset_fall_tracking(0)


func _compute_water_surface_y() -> float:
	var best := -INF
	if _water_sensor != null:
		for area in _water_sensor.get_overlapping_areas():
			if is_instance_valid(area) and area.is_in_group("water"):
				var surf_y: float = area.global_position.y + float(area.get_meta("water_surface_local_y", 0.0))
				if surf_y > best:
					best = surf_y
		if best != -INF:
			return best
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

	var accel := 6.5 * delta
	velocity.x = lerpf(velocity.x, wish_horiz.x * max_spd, accel)
	velocity.z = lerpf(velocity.z, wish_horiz.z * max_spd, accel)

	var wants_ascend := Input.is_key_pressed(KEY_SPACE) or _touch_ascend
	var wants_dive := Input.is_key_pressed(KEY_C) or Input.is_key_pressed(KEY_CTRL) or _touch_dive
	var jump_pressed := _touch_jump_queued
	_touch_jump_queued = false

	var submersion := _water_surface_y - global_position.y
	var float_y := _water_surface_y - 1.22

	if wants_ascend and not wants_dive:
		if submersion <= 1.28 and (jump_pressed or is_on_wall() or Input.is_key_pressed(KEY_SPACE)):
			velocity.y = maxf(velocity.y, 5.2)
		else:
			velocity.y = lerpf(velocity.y, swim_vertical_speed, 7.5 * delta)
	elif wants_dive and not wants_ascend:
		velocity.y = lerpf(velocity.y, -swim_vertical_speed, 7.5 * delta)
	else:
		var pitch_swim := 0.0
		if absf(move_2d.y) > 0.15 and absf(_pitch) > 0.25:
			pitch_swim = sin(_pitch) * (-move_2d.y) * max_spd * 0.65
		var buoyancy := clampf((float_y - global_position.y) * 3.8, -1.5, 2.4)
		var target_vy := buoyancy + pitch_swim
		if global_position.y >= float_y and target_vy > 0.0:
			target_vy = 0.0
		velocity.y = lerpf(velocity.y, target_vy, 5.5 * delta)


func _update_underwater_visual() -> void:
	if _underwater_overlay == null:
		return
	_underwater_overlay.visible = is_head_submerged()


func _get_move_input_2d() -> Vector2:
	var move_2d := _get_keyboard_move()
	if _touch_move.length_squared() > 0.001:
		move_2d = _touch_move
	return move_2d


func set_touch_move(vec: Vector2) -> void:
	_touch_move = vec


func add_touch_look(norm_delta: Vector2) -> void:
	if not _controls_enabled or not norm_delta.is_finite():
		return
	var clamped := norm_delta.limit_length(0.16)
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
	if is_nan(delta_yaw) or is_nan(delta_pitch):
		return
	_yaw = wrapf(_yaw + delta_yaw, -PI, PI)
	_pitch = clampf(_pitch + delta_pitch, -MAX_PITCH_RAD, MAX_PITCH_RAD)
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


func _clamp_above_terrain() -> bool:
	if _terrain == null or _terrain.data == null:
		return false
	var h: float = _terrain.data.get_height(global_position)
	if not is_nan(h) and global_position.y < h:
		var landed := velocity.y < -0.5
		global_position.y = h
		if velocity.y < 0.0:
			velocity.y = 0.0
		return landed
	return false
