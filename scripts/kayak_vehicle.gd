class_name KayakVehicle
extends CharacterBody3D
## Caiaque de 1 lugar estilo barco do Minecraft (Subetapa 5B):
## - Remar frente/ré + girar esquerda/direita com leve inércia na água (desktop e mobile)
## - Em terra firme desliza bem devagar (estilo barco do Minecraft)
## - Arma fica guardada enquanto rema; despawn automático após ~75s sem uso.

const KAYAK_SCENE_PATH := "res://assets/models/caiaque/caiaque.glb"
const PADDLE_SCENE_PATH := "res://assets/models/caiaque/remo.glb"
const WATER_LEVEL := 3.2
const IDLE_DESPAWN_SEC := 75.0

const MAX_WATER_FORWARD := 9.2
const MAX_WATER_REVERSE := 4.0
const WATER_ACCEL := 8.5
const WATER_DRAG := 1.9

const MAX_LAND_FORWARD := 2.0
const MAX_LAND_REVERSE := 1.2
const LAND_ACCEL := 4.5
const LAND_DRAG := 6.8

const TURN_RATE_WATER := 2.25
const TURN_RATE_LAND := 1.45

var vehicle_id: String = ""
var vehicle_type: String = "kayak"
var owner_peer_id: int = 1
var driver_peer_id: int = 0
var passenger_peer_id: int = 0 # Mantido 0 (caiaque tem 1 lugar apenas)
var idle_timer: float = 0.0

var _visual_root: Node3D = null
var _paddle_pivot: Node3D = null
var _seat_point: Node3D = null
var _interactable: _KayakInteractable = null
var _water_sensor: Area3D = null
var _terrain: Terrain3D = null
var _net: NetworkManager = null

var _gravity: float = ProjectSettings.get_setting("physics/3d/default_gravity", 9.8)
var _forward_speed: float = 0.0
var _steer_visual: float = 0.0
var _row_time: float = 0.0
var _bob_time: float = 0.0

var _net_target_pos: Vector3 = Vector3.ZERO
var _net_target_yaw: float = 0.0
var _net_target_speed: float = 0.0
var _net_target_steer: float = 0.0
var _has_net_target: bool = false
var _net_packet_age: float = 0.0


func _ready() -> void:
	process_priority = 0
	collision_layer = 1
	collision_mask = 1
	floor_max_angle = deg_to_rad(38.0)
	add_to_group("vehicle")
	add_to_group("kayak")

	var main := get_tree().root.get_node_or_null("Main")
	if main != null:
		_terrain = main.get_node_or_null("Terrain3D") as Terrain3D
		_net = main.get_node_or_null("NetworkManager") as NetworkManager

	_build_kayak_structure()
	_net_target_pos = global_position
	_net_target_yaw = rotation.y


func setup(p_vehicle_id: String, p_owner_peer_id: int, spawn_pos: Vector3, spawn_yaw: float) -> void:
	vehicle_id = p_vehicle_id
	owner_peer_id = p_owner_peer_id
	global_position = spawn_pos
	rotation = Vector3(0.0, spawn_yaw, 0.0)
	_net_target_pos = spawn_pos
	_net_target_yaw = spawn_yaw
	_has_net_target = true
	if _interactable != null:
		_interactable.interact_id = vehicle_id


func is_empty() -> bool:
	return driver_peer_id <= 0


func get_seat_world_position(_role: String = "driver") -> Vector3:
	if _seat_point != null:
		return _seat_point.global_position
	return global_position + Vector3(0.0, 0.12, 0.0)


func get_dismount_position(_role: String = "driver") -> Vector3:
	var candidate := to_global(Vector3(1.25, 0.25, 0.0))
	if _terrain != null and _terrain.data != null:
		var h: float = _terrain.data.get_height(candidate)
		if not is_nan(h) and candidate.y < h + 0.05:
			candidate.y = h + 0.08
	return candidate


func get_current_speed() -> float:
	return _forward_speed


func get_current_steer() -> float:
	return _steer_visual


func apply_network_transform(pos: Vector3, yaw: float, speed: float, steer: float) -> void:
	_net_target_pos = pos
	_net_target_yaw = yaw
	_net_target_speed = speed
	_net_target_steer = steer
	_net_packet_age = 0.0
	_has_net_target = true
	if global_position.distance_to(pos) > 10.0:
		global_position = pos
		rotation.y = yaw


func get_water_surface_here() -> float:
	var best := -INF
	if _water_sensor != null:
		for area in _water_sensor.get_overlapping_areas():
			if is_instance_valid(area) and area.is_in_group("water"):
				var surf_y: float = area.global_position.y + float(area.get_meta("water_surface_local_y", 0.0))
				if surf_y > best:
					best = surf_y
	if best == -INF and _terrain != null and _terrain.data != null:
		var h: float = _terrain.data.get_height(global_position)
		if not is_nan(h) and h < WATER_LEVEL + 0.05:
			best = WATER_LEVEL
	return best


func is_on_water() -> bool:
	var surf := get_water_surface_here()
	if surf == -INF:
		return false
	return global_position.y <= surf + 0.35


func drive_step(delta: float, throttle: float, steer_input: float) -> void:
	var surf_y := get_water_surface_here()
	var on_water := surf_y != -INF and global_position.y <= surf_y + 0.35

	var max_fwd := MAX_WATER_FORWARD if on_water else MAX_LAND_FORWARD
	var max_rev := MAX_WATER_REVERSE if on_water else MAX_LAND_REVERSE
	var accel := WATER_ACCEL if on_water else LAND_ACCEL
	var drag := WATER_DRAG if on_water else LAND_DRAG
	var turn_rate := TURN_RATE_WATER if on_water else TURN_RATE_LAND

	# Giro estilo barco do Minecraft (pode girar parado ou remando)
	if absf(steer_input) > 0.04:
		rotation.y = wrapf(rotation.y - steer_input * turn_rate * delta, -PI, PI)

	if throttle > 0.05:
		_forward_speed = move_toward(_forward_speed, max_fwd * throttle, accel * delta)
	elif throttle < -0.05:
		_forward_speed = move_toward(_forward_speed, max_rev * throttle, accel * delta)
	else:
		_forward_speed = move_toward(_forward_speed, 0.0, drag * delta)

	_steer_visual = lerpf(_steer_visual, steer_input, clampf(8.0 * delta, 0.0, 1.0))

	var fwd := -transform.basis.z
	fwd.y = 0.0
	if fwd.length_squared() > 0.001:
		fwd = fwd.normalized()

	velocity.x = fwd.x * _forward_speed
	velocity.z = fwd.z * _forward_speed

	if on_water:
		var target_y := surf_y - 0.04
		velocity.y = clampf((target_y - global_position.y) * 8.0, -3.5, 3.5)
	else:
		if not is_on_floor():
			velocity.y -= _gravity * delta
		else:
			velocity.y = minf(velocity.y, 0.0)

	move_and_slide()
	_clamp_above_terrain()
	_update_visuals(delta, _forward_speed, _steer_visual, on_water)


func _process(delta: float) -> void:
	var local_is_driver := (_net != null and driver_peer_id == _net.get_local_peer_id())
	if not is_empty() and not local_is_driver and _has_net_target:
		_net_packet_age = minf(_net_packet_age + delta, 0.12)
		var fwd := Vector3(-sin(_net_target_yaw), 0.0, -cos(_net_target_yaw))
		var predicted_pos := _net_target_pos + fwd * (_net_target_speed * _net_packet_age)
		global_position = global_position.lerp(predicted_pos, clampf(18.0 * delta, 0.0, 1.0))
		rotation.y = lerp_angle(rotation.y, _net_target_yaw, clampf(18.0 * delta, 0.0, 1.0))
		_forward_speed = _net_target_speed
		_steer_visual = _net_target_steer
		_update_visuals(delta, _forward_speed, _steer_visual, is_on_water())


func _physics_process(delta: float) -> void:
	var surf_y := get_water_surface_here()
	var on_water := surf_y != -INF and global_position.y <= surf_y + 0.35

	if is_empty():
		idle_timer += delta
		_forward_speed = move_toward(_forward_speed, 0.0, 3.5 * delta)
		_steer_visual = lerpf(_steer_visual, 0.0, clampf(6.0 * delta, 0.0, 1.0))
		if on_water:
			velocity.x = lerpf(velocity.x, 0.0, clampf(3.0 * delta, 0.0, 1.0))
			velocity.z = lerpf(velocity.z, 0.0, clampf(3.0 * delta, 0.0, 1.0))
			velocity.y = clampf(((surf_y - 0.04) - global_position.y) * 6.0, -2.5, 2.5)
			move_and_slide()
			_clamp_above_terrain()
		elif not is_on_floor():
			velocity.y -= _gravity * delta
			move_and_slide()
			_clamp_above_terrain()
		_update_visuals(delta, 0.0, 0.0, on_water)
	else:
		idle_timer = 0.0


func _update_visuals(delta: float, speed: float, steer: float, on_water: bool) -> void:
	if _visual_root != null:
		if on_water:
			_bob_time += delta * 2.6
			_visual_root.position.y = sin(_bob_time) * 0.025
			_visual_root.rotation.z = lerpf(_visual_root.rotation.z, -steer * 0.08, clampf(6.0 * delta, 0.0, 1.0))
		else:
			_visual_root.position.y = lerpf(_visual_root.position.y, 0.0, clampf(6.0 * delta, 0.0, 1.0))
			_visual_root.rotation.z = lerpf(_visual_root.rotation.z, 0.0, clampf(6.0 * delta, 0.0, 1.0))

	if _paddle_pivot != null:
		var rowing := absf(speed) > 0.35 or absf(steer) > 0.15
		if rowing:
			_row_time += delta * (4.2 + clampf(absf(speed) * 0.45, 0.0, 4.0))
			_paddle_pivot.rotation.y = sin(_row_time) * 0.55
			_paddle_pivot.rotation.z = cos(_row_time) * 0.25
		else:
			_paddle_pivot.rotation.y = lerpf(_paddle_pivot.rotation.y, 0.0, clampf(6.0 * delta, 0.0, 1.0))
			_paddle_pivot.rotation.z = lerpf(_paddle_pivot.rotation.z, 0.0, clampf(6.0 * delta, 0.0, 1.0))


func _clamp_above_terrain() -> void:
	if _terrain == null or _terrain.data == null:
		return
	var h: float = _terrain.data.get_height(global_position)
	if not is_nan(h) and global_position.y < h + 0.02:
		global_position.y = h + 0.02
		if velocity.y < 0.0:
			velocity.y = 0.0


func _build_kayak_structure() -> void:
	var col := CollisionShape3D.new()
	col.name = "HullCol"
	var bx := BoxShape3D.new()
	bx.size = Vector3(0.84, 0.46, 2.85)
	col.shape = bx
	col.position = Vector3(0.0, 0.24, 0.0)
	add_child(col)

	_visual_root = Node3D.new()
	_visual_root.name = "VisualRoot"
	add_child(_visual_root)

	var packed := ResourceLoader.load(KAYAK_SCENE_PATH) as PackedScene
	if packed != null:
		var model := packed.instantiate() as Node3D
		model.name = "KayakMesh"
		model.scale = Vector3(2.7, 2.7, 2.7)
		model.position = Vector3(0.0, 0.14, 0.0)
		VehiclePickup.sanitize_vehicle_meshes(model, not EnvironmentSkyLoader.is_mobile_profile())
		_visual_root.add_child(model)

	# Remo animado acoplado ao caiaque
	_paddle_pivot = Node3D.new()
	_paddle_pivot.name = "PaddlePivot"
	_paddle_pivot.position = Vector3(0.0, 0.48, -0.18)
	_visual_root.add_child(_paddle_pivot)

	var p_packed := ResourceLoader.load(PADDLE_SCENE_PATH) as PackedScene
	if p_packed != null:
		var paddle := p_packed.instantiate() as Node3D
		paddle.name = "PaddleMesh"
		paddle.scale = Vector3(2.8, 2.8, 2.8)
		paddle.rotation_degrees = Vector3(0.0, 90.0, 12.0)
		VehiclePickup.sanitize_vehicle_meshes(paddle, false)
		_paddle_pivot.add_child(paddle)

	_seat_point = Node3D.new()
	_seat_point.name = "SeatPoint"
	_seat_point.position = Vector3(0.0, 0.04, 0.08)
	_visual_root.add_child(_seat_point)

	_water_sensor = Area3D.new()
	_water_sensor.name = "WaterSensor"
	_water_sensor.collision_layer = 0
	_water_sensor.collision_mask = 1
	_water_sensor.monitoring = true
	_water_sensor.monitorable = false
	var wcol := CollisionShape3D.new()
	var wbx := BoxShape3D.new()
	wbx.size = Vector3(0.9, 0.8, 2.8)
	wcol.shape = wbx
	wcol.position = Vector3(0.0, 0.25, 0.0)
	_water_sensor.add_child(wcol)
	add_child(_water_sensor)

	_interactable = _KayakInteractable.new()
	_interactable.name = "KayakInteractable"
	_interactable.kayak = self
	var icol := CollisionShape3D.new()
	var ibx := BoxShape3D.new()
	ibx.size = Vector3(1.25, 0.95, 3.15)
	icol.shape = ibx
	icol.position = Vector3(0.0, 0.45, 0.0)
	_interactable.add_child(icol)
	add_child(_interactable)


class _KayakInteractable extends Interactable:
	var kayak: KayakVehicle = null

	func _ready() -> void:
		super._ready()
		max_distance = 3.8

	func can_interact(player: Node) -> bool:
		if kayak == null or not is_instance_valid(kayak) or player == null:
			return false
		if player.has_method("is_seated") and player.is_seated():
			return false
		if player.has_method("is_in_vehicle") and player.is_in_vehicle():
			return false
		if player.has_method("is_carrying_vehicle") and player.is_carrying_vehicle():
			return false
		return kayak.driver_peer_id <= 0

	func get_action_text(_player: Node) -> String:
		return "Entrar no caiaque"

	func interact(player: Node, net: NetworkManager) -> void:
		if kayak == null or player == null:
			return
		if net != null:
			net.request_enter_vehicle(kayak.vehicle_id, "driver")
