extends CharacterBody3D
## Controlador em primeira pessoa para Desktop (WASD + Mouse) e Mobile (Touch).

@export var walk_speed: float = 6.5
@export var sprint_speed: float = 11.0
@export var jump_velocity: float = 5.5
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
var _terrain: Terrain3D = null


func _ready() -> void:
	_yaw = rotation.y
	if _head != null:
		_pitch = _head.rotation.x
	if not terrain_path.is_empty():
		_terrain = get_node_or_null(terrain_path) as Terrain3D
	if not OS.has_feature("web") and not DisplayServer.is_touchscreen_available():
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED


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
	if not is_on_floor():
		velocity.y -= _gravity * delta

	var wants_jump := Input.is_key_pressed(KEY_SPACE) or _touch_jump_queued
	_touch_jump_queued = false
	if wants_jump and is_on_floor():
		velocity.y = jump_velocity

	var move_2d := _get_keyboard_move()
	if _touch_move.length_squared() > 0.001:
		move_2d = _touch_move

	var forward := -transform.basis.z
	var right := transform.basis.x
	var wish_dir := (right * move_2d.x + forward * (-move_2d.y))
	if wish_dir.length_squared() > 1.0:
		wish_dir = wish_dir.normalized()

	var is_sprinting := Input.is_key_pressed(KEY_SHIFT) or _touch_sprint
	var speed := sprint_speed if is_sprinting else walk_speed

	velocity.x = wish_dir.x * speed
	velocity.z = wish_dir.z * speed

	move_and_slide()
	_clamp_above_terrain()


func set_touch_move(vec: Vector2) -> void:
	_touch_move = vec


func add_touch_look(norm_delta: Vector2) -> void:
	var clamped := norm_delta.limit_length(0.12)
	_apply_look(-clamped.x * touch_look_sensitivity, -clamped.y * touch_look_sensitivity)


func trigger_touch_jump() -> void:
	_touch_jump_queued = true


func set_touch_sprint(active: bool) -> void:
	_touch_sprint = active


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
