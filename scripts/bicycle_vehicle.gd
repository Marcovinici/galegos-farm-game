class_name BicycleVehicle
extends CharacterBody3D
## Bicicleta realista com garupa (Subetapa 5B):
## - 2 ocupantes: motorista (pilota em 1ª pessoa, arma guardada) e passageiro na garupa (pode atirar!)
## - Desmonta automaticamente ao entrar em água funda (rio/piscina)
## - Acidente grave ("Acidente grave") em colisões de alta velocidade ou quedas altas
## - Despawn automático por inatividade (~75s sem motorista nem passageiro).

const BIKE_SCENE_PATH := "res://assets/models/bicicleta/bicicleta.glb"
const WATER_LEVEL := 3.2
const IDLE_DESPAWN_SEC := 75.0

const MAX_FORWARD_SPEED := 16.5
const MAX_REVERSE_SPEED := 3.5
const ACCEL_RATE := 11.5
const BRAKE_RATE := 16.5
const COAST_DRAG := 4.0
const STEER_RATE := 2.35

const CRASH_MIN_SPEED := 9.2
const CRASH_SPEED_DROP := 7.0
const CRASH_FALL_HEIGHT := 5.0
const CRASH_FALL_SPEED := 10.0

var vehicle_id: String = ""
var vehicle_type: String = "bike"
var owner_peer_id: int = 1
var driver_peer_id: int = 0
var passenger_peer_id: int = 0
var idle_timer: float = 0.0

var _visual_root: Node3D = null
var _wheels: Array[Node3D] = []
var _driver_seat: Node3D = null
var _passenger_seat: Node3D = null
var _interactable: _BikeInteractable = null
var _water_sensor: Area3D = null
var _terrain: Terrain3D = null
var _net: NetworkManager = null

var _gravity: float = ProjectSettings.get_setting("physics/3d/default_gravity", 9.8)
var _forward_speed: float = 0.0
var _steer_visual: float = 0.0
var _crash_cooldown: float = 0.0
var _was_airborne: bool = false
var _fall_peak_y: float = 0.0
var _max_fall_speed: float = 0.0

# Interpolação para peers que não estão dirigindo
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
	floor_max_angle = deg_to_rad(46.0)
	add_to_group("vehicle")
	add_to_group("bicycle")

	var main := get_tree().root.get_node_or_null("Main")
	if main != null:
		_terrain = main.get_node_or_null("Terrain3D") as Terrain3D
		_net = main.get_node_or_null("NetworkManager") as NetworkManager

	_build_bike_structure()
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
	_net_packet_age = 0.0
	if _interactable != null:
		_interactable.interact_id = vehicle_id


func is_empty() -> bool:
	return driver_peer_id <= 0 and passenger_peer_id <= 0


func get_seat_world_position(role: String) -> Vector3:
	if role == "passenger" and _passenger_seat != null:
		return _passenger_seat.global_position
	if _driver_seat != null:
		return _driver_seat.global_position
	return global_position + Vector3(0.0, 0.45, 0.0)


func get_dismount_position(role: String) -> Vector3:
	var side := 1.15 if role == "driver" else -1.15
	var world_pos := to_global(Vector3(side, 0.15, 0.1))
	if _terrain != null and _terrain.data != null:
		var h: float = _terrain.data.get_height(world_pos)
		if not is_nan(h) and world_pos.y < h + 0.05:
			world_pos.y = h + 0.08
	return world_pos


func get_current_speed() -> float:
	return _forward_speed


func get_current_steer() -> float:
	return _steer_visual


func apply_network_transform(pos: Vector3, yaw: float, speed: float, steer: float) -> void:
	_net_target_pos = pos
	_net_target_yaw = yaw
	_net_target_speed = speed
	_net_target_steer = steer
	_has_net_target = true
	_net_packet_age = 0.0
	if global_position.distance_to(pos) > 10.0:
		global_position = pos
		rotation.y = yaw


func drive_step(delta: float, throttle: float, steer_input: float) -> void:
	if _crash_cooldown > 0.0:
		_crash_cooldown = maxf(0.0, _crash_cooldown - delta)

	# Aceleração / freio / inércia suave
	if throttle > 0.05:
		_forward_speed = move_toward(_forward_speed, MAX_FORWARD_SPEED * throttle, ACCEL_RATE * delta)
	elif throttle < -0.05:
		if _forward_speed > 0.8:
			_forward_speed = move_toward(_forward_speed, 0.0, BRAKE_RATE * delta)
		else:
			_forward_speed = move_toward(_forward_speed, MAX_REVERSE_SPEED * throttle, ACCEL_RATE * 0.7 * delta)
	else:
		_forward_speed = move_toward(_forward_speed, 0.0, COAST_DRAG * delta)

	# Direção proporcional à velocidade para estabilidade no desktop e mobile
	var speed_factor := clampf(absf(_forward_speed) / 3.2, 0.28, 1.0)
	if absf(_forward_speed) > 0.15:
		var dir_sign := 1.0 if _forward_speed >= 0.0 else -1.0
		rotation.y = wrapf(rotation.y - steer_input * STEER_RATE * speed_factor * dir_sign * delta, -PI, PI)

	_steer_visual = lerpf(_steer_visual, steer_input, clampf(10.0 * delta, 0.0, 1.0))

	if not is_on_floor():
		velocity.y -= _gravity * delta
		if not _was_airborne:
			_was_airborne = true
			_fall_peak_y = global_position.y
			_max_fall_speed = maxf(0.0, -velocity.y)
		else:
			_fall_peak_y = maxf(_fall_peak_y, global_position.y)
			_max_fall_speed = maxf(_max_fall_speed, -velocity.y)
	else:
		velocity.y = minf(velocity.y, 0.0)

	var fwd := -transform.basis.z
	fwd.y = 0.0
	if fwd.length_squared() > 0.001:
		fwd = fwd.normalized()

	var prev_horiz_speed := absf(_forward_speed)
	velocity.x = fwd.x * _forward_speed
	velocity.z = fwd.z * _forward_speed

	move_and_slide()
	var terrain_landed := _clamp_above_terrain()

	# Checa colisão forte em alta velocidade contra paredes, árvores ou terreno íngreme
	var after_horiz := Vector2(velocity.x, velocity.z).length()
	if _crash_cooldown <= 0.0 and prev_horiz_speed >= CRASH_MIN_SPEED:
		var hit_obstacle := false
		for i in range(get_slide_collision_count()):
			var col := get_slide_collision(i)
			if col.get_normal().y < 0.62:
				hit_obstacle = true
				break
		if hit_obstacle and (prev_horiz_speed - after_horiz) >= CRASH_SPEED_DROP:
			_trigger_severe_accident(prev_horiz_speed, 0.0)
			_forward_speed = 0.0
			velocity.x = 0.0
			velocity.z = 0.0

	# Checa queda alta de bicicleta
	if _was_airborne and (is_on_floor() or terrain_landed):
		var fall_h := _fall_peak_y - global_position.y
		var impact_v := _max_fall_speed
		_was_airborne = false
		_fall_peak_y = global_position.y
		_max_fall_speed = 0.0
		if _crash_cooldown <= 0.0 and fall_h >= CRASH_FALL_HEIGHT and impact_v >= CRASH_FALL_SPEED:
			_trigger_severe_accident(0.0, fall_h)

	_update_visuals(delta, _forward_speed, _steer_visual)

	# Água funda (rio ou piscina) -> desmonta os ocupantes automaticamente
	if is_in_deep_water():
		_forward_speed = 0.0
		velocity = Vector3.ZERO
		if _net != null:
			_net.request_dismount_all_from_vehicle(vehicle_id)


func _trigger_severe_accident(impact_speed: float, fall_height: float) -> void:
	_crash_cooldown = 0.85
	var dmg := 0.0
	if impact_speed >= CRASH_MIN_SPEED:
		# 9.2 m/s = ~55 HP; >=13.5 m/s = 100 HP (morte imediata por "Acidente grave")
		dmg = maxf(dmg, clampf(55.0 + (impact_speed - CRASH_MIN_SPEED) * 11.0, 50.0, 100.0))
	if fall_height >= CRASH_FALL_HEIGHT:
		# 5m = ~55 HP; >=9m = 100 HP
		dmg = maxf(dmg, clampf(55.0 + (fall_height - CRASH_FALL_HEIGHT) * 12.0, 50.0, 100.0))
	if dmg <= 0.0 or _net == null:
		return
	if driver_peer_id > 0:
		_net.request_damage_peer(driver_peer_id, dmg, "Acidente grave")
	if passenger_peer_id > 0:
		_net.request_damage_peer(passenger_peer_id, dmg, "Acidente grave")


func is_in_deep_water() -> bool:
	if _water_sensor != null:
		for area in _water_sensor.get_overlapping_areas():
			if is_instance_valid(area) and area.is_in_group("water"):
				var surf_y: float = area.global_position.y + float(area.get_meta("water_surface_local_y", 0.0))
				if surf_y - global_position.y >= 0.52:
					return true
	if global_position.y < WATER_LEVEL - 0.52:
		return true
	return false


func _process(delta: float) -> void:
	var local_is_driver := (_net != null and driver_peer_id == _net.get_local_peer_id())
	if not is_empty() and not local_is_driver and _has_net_target:
		# Interpola na taxa de render (60fps) + leve predição por velocidade antes de
		# PlayerController (priority 20) e RemotePlayer (priority 30) colarem nos assentos.
		_net_packet_age = minf(_net_packet_age + delta, 0.12)
		var fwd := Vector3(-sin(_net_target_yaw), 0.0, -cos(_net_target_yaw))
		var predicted_pos := _net_target_pos + fwd * (_net_target_speed * _net_packet_age)
		global_position = global_position.lerp(predicted_pos, clampf(18.0 * delta, 0.0, 1.0))
		rotation.y = lerp_angle(rotation.y, _net_target_yaw, clampf(18.0 * delta, 0.0, 1.0))
		_forward_speed = _net_target_speed
		_steer_visual = _net_target_steer
		_update_visuals(delta, _forward_speed, _steer_visual)


func _physics_process(delta: float) -> void:
	if is_empty():
		idle_timer += delta
		# Mantém bicicleta parada apoiada no chão quando sem motorista
		if not is_on_floor():
			velocity.y -= _gravity * delta
			velocity.x = lerpf(velocity.x, 0.0, clampf(8.0 * delta, 0.0, 1.0))
			velocity.z = lerpf(velocity.z, 0.0, clampf(8.0 * delta, 0.0, 1.0))
			move_and_slide()
			_clamp_above_terrain()
		_forward_speed = move_toward(_forward_speed, 0.0, 10.0 * delta)
		_steer_visual = lerpf(_steer_visual, 0.0, clampf(8.0 * delta, 0.0, 1.0))
		_update_visuals(delta, _forward_speed, _steer_visual)
	else:
		idle_timer = 0.0


func _update_visuals(delta: float, speed: float, steer: float) -> void:
	if _visual_root != null:
		var lean := clampf(-steer * clampf(absf(speed) / 10.0, 0.0, 1.0) * deg_to_rad(14.0), deg_to_rad(-16.0), deg_to_rad(16.0))
		_visual_root.rotation.z = lerpf(_visual_root.rotation.z, lean, clampf(10.0 * delta, 0.0, 1.0))
	var wheel_spin := -speed * delta * 2.8
	for w in _wheels:
		if is_instance_valid(w):
			w.rotate_x(wheel_spin)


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


func _build_bike_structure() -> void:
	var col := CollisionShape3D.new()
	col.name = "BodyCol"
	var bx := BoxShape3D.new()
	bx.size = Vector3(0.62, 0.95, 1.72)
	col.shape = bx
	col.position = Vector3(0.0, 0.50, 0.0)
	add_child(col)

	_visual_root = Node3D.new()
	_visual_root.name = "VisualRoot"
	add_child(_visual_root)

	var packed := ResourceLoader.load(BIKE_SCENE_PATH) as PackedScene
	if packed != null:
		var model := packed.instantiate() as Node3D
		model.name = "BikeMesh"
		model.scale = Vector3(3.0, 3.0, 3.0)
		VehiclePickup.sanitize_vehicle_meshes(model, not EnvironmentSkyLoader.is_mobile_profile())
		_visual_root.add_child(model)
		_collect_wheels(model)

	# Assento do motorista (selim) e passageiro (garupa traseira)
	_driver_seat = Node3D.new()
	_driver_seat.name = "DriverSeat"
	_driver_seat.position = Vector3(0.0, 0.34, 0.08)
	_visual_root.add_child(_driver_seat)

	_passenger_seat = Node3D.new()
	_passenger_seat.name = "PassengerSeat"
	_passenger_seat.position = Vector3(0.0, 0.28, 0.62)
	_visual_root.add_child(_passenger_seat)

	# Sensor de água (Layer 1) para desmontar automaticamente em água funda
	_water_sensor = Area3D.new()
	_water_sensor.name = "WaterSensor"
	_water_sensor.collision_layer = 0
	_water_sensor.collision_mask = 1
	_water_sensor.monitoring = true
	_water_sensor.monitorable = false
	var wcol := CollisionShape3D.new()
	var wbx := BoxShape3D.new()
	wbx.size = Vector3(0.6, 0.9, 1.6)
	wcol.shape = wbx
	wcol.position = Vector3(0.0, 0.45, 0.0)
	_water_sensor.add_child(wcol)
	add_child(_water_sensor)

	# Interactable (Layer 7) para Pilotar / Subir na garupa
	_interactable = _BikeInteractable.new()
	_interactable.name = "BikeInteractable"
	_interactable.bike = self
	var icol := CollisionShape3D.new()
	var ibx := BoxShape3D.new()
	ibx.size = Vector3(1.15, 1.25, 2.05)
	icol.shape = ibx
	icol.position = Vector3(0.0, 0.62, 0.0)
	_interactable.add_child(icol)
	add_child(_interactable)


func _collect_wheels(node: Node) -> void:
	if node is Node3D and node.name.to_lower().begins_with("roda"):
		_wheels.append(node as Node3D)
	for c in node.get_children():
		_collect_wheels(c)


class _BikeInteractable extends Interactable:
	var bike: BicycleVehicle = null

	func _ready() -> void:
		super._ready()
		max_distance = 3.5

	func can_interact(player: Node) -> bool:
		if bike == null or not is_instance_valid(bike) or player == null:
			return false
		if player.has_method("is_seated") and player.is_seated():
			return false
		if player.has_method("is_in_vehicle") and player.is_in_vehicle():
			return false
		if player.has_method("is_carrying_vehicle") and player.is_carrying_vehicle():
			return false
		if bike.is_in_deep_water():
			return false
		return bike.driver_peer_id <= 0 or bike.passenger_peer_id <= 0

	func get_action_text(_player: Node) -> String:
		if bike == null:
			return "Pilotar bicicleta"
		if bike.driver_peer_id <= 0:
			return "Pilotar bicicleta"
		return "Subir na garupa"

	func interact(player: Node, net: NetworkManager) -> void:
		if bike == null or player == null:
			return
		var role := "driver" if bike.driver_peer_id <= 0 else "passenger"
		if net != null:
			net.request_enter_vehicle(bike.vehicle_id, role)
