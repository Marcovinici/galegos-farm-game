extends CharacterBody3D
## Controlador em primeira pessoa para Desktop (WASD + Mouse) e Mobile (Touch),
## com nado (piscina/rio), sobrevivência, interação contextual (bancos/churrasqueira/espingarda),
## espingarda em 1ª pessoa e veículos (Bicicleta com garupa + Caiaque estilo Minecraft).

signal interaction_prompt_changed(prompt_text: String, has_target: bool)
signal shotgun_state_changed(equipped: bool, can_fire: bool)
signal shotgun_hit_feedback(hit_region: String)
signal vehicle_carry_changed(carrying_type: String, can_place: bool, hint_text: String)
signal vehicle_ride_changed(in_vehicle: bool, vehicle_type: String, seat_role: String)

const MAX_PITCH_RAD := deg_to_rad(85.0)
const STANDING_EYE_Y := 1.60
const SEATED_EYE_Y := 1.15
const BIKE_EYE_Y := 1.24
const KAYAK_EYE_Y := 1.04
const INTERACT_RAY_DIST := 3.4
const INTERACT_PROX_DIST := 2.7
const WATER_LEVEL := 3.2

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
@onready var _camera: Camera3D = $Head/Camera3D
@onready var _body_col: CollisionShape3D = $CollisionShape3D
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
var _network_manager: NetworkManager = null
var _was_airborne: bool = false
var _fall_peak_y: float = 0.0
var _max_fall_speed: float = 0.0
var _fall_grace_frames: int = 0

# Subetapa 5A: Interação contextual, bancos e espingarda
var _focused_interactable: Interactable = null
var _last_prompt_text: String = ""
var _seated_bench: InteractiveBench = null
var _has_shotgun: bool = false
var _weapon_holstered_by_vehicle: bool = false
var _shotgun_view: ShotgunWeapon = null

# Subetapa 5B: Carregar/posicionar veículo (preview) + pilotar/garupa
var _carrying_vehicle_type: String = ""
var _preview_root: Node3D = null
var _preview_mat: StandardMaterial3D = null
var _preview_valid: bool = false
var _preview_pos: Vector3 = Vector3.ZERO
var _preview_yaw: float = 0.0
var _preview_last_hint: String = ""
var _preview_last_valid: bool = false

var _active_vehicle: Node = null
var _active_vehicle_role: String = "" # "driver" ou "passenger"
var _last_vehicle_yaw: float = 0.0


func _ready() -> void:
	# Executa depois da interpolação dos veículos (priority 0) para câmera sem trepidação na garupa
	process_priority = 20
	collision_layer = 1
	collision_mask = 1
	_yaw = rotation.y
	if _head != null:
		_pitch = clampf(_head.rotation.x, -MAX_PITCH_RAD, MAX_PITCH_RAD)
	if _camera != null:
		_camera.near = 0.12
	if _local_avatar != null:
		_local_avatar.visible = false
		_local_avatar.process_mode = Node.PROCESS_MODE_DISABLED
	if not terrain_path.is_empty():
		_terrain = get_node_or_null(terrain_path) as Terrain3D
	_network_manager = get_node_or_null("../NetworkManager") as NetworkManager
	if _network_manager != null:
		_network_manager.returned_to_menu.connect(_on_returned_to_menu)

	_survival = get_node_or_null("Survival") as PlayerSurvival
	if _survival == null:
		_survival = PlayerSurvival.new()
		_survival.name = "Survival"
		add_child(_survival)
	_survival.player_died.connect(_on_player_died)

	_setup_water_sensor()
	_setup_underwater_overlay()
	_setup_shotgun_view()


func _setup_shotgun_view() -> void:
	if _camera == null:
		return
	_shotgun_view = ShotgunWeapon.new()
	_shotgun_view.name = "ShotgunView"
	_camera.add_child(_shotgun_view)
	_shotgun_view.fired.connect(func(hit_region: String) -> void:
		if not hit_region.is_empty():
			shotgun_hit_feedback.emit(hit_region)
	)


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
		_set_prompt("", false)
	_emit_shotgun_state()


func teleport_and_reset_physics(pos: Vector3) -> void:
	if is_carrying_vehicle():
		cancel_carrying_vehicle()
	if is_in_vehicle():
		exit_vehicle(false)
	if is_seated():
		exit_bench_seat(false)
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


func is_seated() -> bool:
	return _seated_bench != null and is_instance_valid(_seated_bench)


func is_in_vehicle() -> bool:
	return _active_vehicle != null and is_instance_valid(_active_vehicle)


func is_carrying_vehicle() -> bool:
	return not _carrying_vehicle_type.is_empty()


func get_active_vehicle() -> Node:
	return _active_vehicle if is_in_vehicle() else null


func get_active_vehicle_role() -> String:
	return _active_vehicle_role if is_in_vehicle() else ""


func get_seated_bench_id() -> String:
	return _seated_bench.interact_id if is_seated() else ""


func enter_bench_seat(bench: InteractiveBench) -> void:
	if bench == null or not is_instance_valid(bench):
		return
	if is_carrying_vehicle():
		cancel_carrying_vehicle()
	if is_in_vehicle():
		exit_vehicle(true)
	_seated_bench = bench
	velocity = Vector3.ZERO
	_is_swimming = false
	global_position = bench.get_seat_world_position()
	_yaw = bench.get_seat_facing_yaw()
	rotation.y = _yaw
	reset_fall_tracking(3)
	_emit_shotgun_state()


func exit_bench_seat(notify_network: bool = true) -> void:
	if not is_seated():
		_seated_bench = null
		return
	var prev_bench := _seated_bench
	_seated_bench = null
	var stand_pos := prev_bench.get_stand_world_position()
	global_position = stand_pos
	velocity = Vector3.ZERO
	reset_fall_tracking(3)
	if notify_network and _network_manager != null:
		_network_manager.request_stand_bench(prev_bench.interact_id)
	_emit_shotgun_state()


# ==============================================================================
# SUBETAPA 5B: CARREGAR/PREVIEW DE VEÍCULO + ENTRAR/SAIR (BICICLETA E CAIAQUE)
# ==============================================================================

func start_carrying_vehicle(vtype: String) -> void:
	if vtype != "bike" and vtype != "kayak":
		return
	if is_in_vehicle() or is_seated():
		return
	cancel_carrying_vehicle()
	_carrying_vehicle_type = vtype
	_preview_last_hint = "__init__"
	_build_vehicle_preview(vtype)
	set_vehicle_weapon_holstered(true)
	_update_vehicle_preview()


func cancel_carrying_vehicle() -> void:
	if _carrying_vehicle_type.is_empty():
		return
	_carrying_vehicle_type = ""
	_preview_valid = false
	_preview_last_hint = ""
	if _preview_root != null and is_instance_valid(_preview_root):
		_preview_root.queue_free()
	_preview_root = null
	_preview_mat = null
	if not is_in_vehicle():
		set_vehicle_weapon_holstered(false)
	vehicle_carry_changed.emit("", false, "")


func try_place_carried_vehicle() -> bool:
	if not is_carrying_vehicle():
		return false
	_update_vehicle_preview()
	if not _preview_valid:
		return false
	var vtype := _carrying_vehicle_type
	var pos := _preview_pos
	var yaw := _preview_yaw
	cancel_carrying_vehicle()
	if _network_manager != null:
		_network_manager.request_spawn_vehicle(vtype, pos, yaw)
	return true


func get_preview_state() -> Dictionary:
	return {
		"carrying": _carrying_vehicle_type,
		"valid": _preview_valid,
		"pos": _preview_pos,
		"yaw": _preview_yaw,
	}


func enter_vehicle(vehicle: Node, role: String) -> void:
	if vehicle == null or not is_instance_valid(vehicle):
		return
	if is_carrying_vehicle():
		cancel_carrying_vehicle()
	if is_seated():
		exit_bench_seat(true)
	if is_in_vehicle() and _active_vehicle != vehicle:
		exit_vehicle(true)

	_active_vehicle = vehicle
	_active_vehicle_role = role
	velocity = Vector3.ZERO
	_is_swimming = false
	if _body_col != null:
		_body_col.disabled = true
	global_position = vehicle.get_seat_world_position(role)
	_yaw = (vehicle as Node3D).rotation.y
	_last_vehicle_yaw = _yaw
	rotation.y = _yaw
	reset_fall_tracking(4)

	# Motorista da bicicleta e piloto do caiaque guardam a arma; passageiro na garupa pode atirar!
	var should_holster := (role == "driver")
	set_vehicle_weapon_holstered(should_holster)
	var vtype: String = str(vehicle.vehicle_type) if "vehicle_type" in vehicle else "bike"
	vehicle_ride_changed.emit(true, vtype, role)


func exit_vehicle(notify_network: bool = true) -> void:
	if not is_in_vehicle():
		_active_vehicle = null
		_active_vehicle_role = ""
		if _body_col != null:
			_body_col.disabled = false
		return
	var prev_vehicle := _active_vehicle
	var prev_role := _active_vehicle_role
	var vid: String = str(prev_vehicle.vehicle_id) if "vehicle_id" in prev_vehicle else ""
	var dismount_pos: Vector3 = prev_vehicle.get_dismount_position(prev_role)

	_active_vehicle = null
	_active_vehicle_role = ""
	if _body_col != null:
		_body_col.disabled = false
	global_position = dismount_pos
	velocity = Vector3.ZERO
	reset_fall_tracking(4)
	set_vehicle_weapon_holstered(false)
	vehicle_ride_changed.emit(false, "", "")

	if notify_network and _network_manager != null and not vid.is_empty():
		_network_manager.request_exit_vehicle(vid)


func _build_vehicle_preview(vtype: String) -> void:
	_preview_root = Node3D.new()
	_preview_root.name = "VehiclePlacementPreview"
	var scene_path := VehiclePickup.BIKE_SCENE_PATH if vtype == "bike" else VehiclePickup.KAYAK_SCENE_PATH
	var packed := ResourceLoader.load(scene_path) as PackedScene
	if packed != null:
		var model := packed.instantiate() as Node3D
		model.scale = Vector3(3.0, 3.0, 3.0) if vtype == "bike" else Vector3(2.7, 2.7, 2.7)
		if vtype == "kayak":
			model.position = Vector3(0.0, 0.14, 0.0)
		_preview_root.add_child(model)

	_preview_mat = StandardMaterial3D.new()
	_preview_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_preview_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_preview_mat.albedo_color = Color(0.22, 0.90, 0.45, 0.48)
	_apply_preview_mat_recursive(_preview_root, _preview_mat)
	get_tree().root.add_child(_preview_root)


func _apply_preview_mat_recursive(node: Node, mat: Material) -> void:
	if node is GeometryInstance3D:
		var gi := node as GeometryInstance3D
		gi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		gi.material_override = mat
	for c in node.get_children():
		_apply_preview_mat_recursive(c, mat)


func _update_vehicle_preview() -> void:
	if not is_carrying_vehicle() or _preview_root == null or not is_instance_valid(_preview_root):
		return
	var fwd := -transform.basis.z
	fwd.y = 0.0
	if fwd.length_squared() < 0.001:
		fwd = Vector3.FORWARD
	fwd = fwd.normalized()

	var dist := 3.1 if _carrying_vehicle_type == "bike" else 3.6
	var probe_xz := global_position + fwd * dist
	var space := get_world_3d().direct_space_state
	var exclude: Array[RID] = [get_rid()]

	# Raycast vertical para achar o chão/piso/terreno
	var down_q := PhysicsRayQueryParameters3D.create(
		Vector3(probe_xz.x, global_position.y + 4.5, probe_xz.z),
		Vector3(probe_xz.x, global_position.y - 12.0, probe_xz.z),
		1,
		exclude
	)
	down_q.collide_with_bodies = true
	down_q.collide_with_areas = false
	var down_hit := space.intersect_ray(down_q)

	var ground_y := global_position.y
	var ground_normal := Vector3.UP
	var has_ground := false
	if not down_hit.is_empty():
		ground_y = (down_hit["position"] as Vector3).y
		ground_normal = down_hit["normal"]
		has_ground = true
	elif _terrain != null and _terrain.data != null:
		var th: float = _terrain.data.get_height(probe_xz)
		if not is_nan(th):
			ground_y = th
			has_ground = true

	var water_surf := _query_water_surface_at(Vector3(probe_xz.x, ground_y, probe_xz.z))

	# Verifica se não há parede bloqueando entre o jogador e o ponto escolhido
	var line_q := PhysicsRayQueryParameters3D.create(
		global_position + Vector3(0.0, 1.1, 0.0),
		Vector3(probe_xz.x, maxf(ground_y, water_surf if water_surf != -INF else ground_y) + 0.65, probe_xz.z),
		1,
		exclude
	)
	line_q.collide_with_bodies = true
	line_q.collide_with_areas = false
	var blocked := not space.intersect_ray(line_q).is_empty()

	var valid := false
	var place_pos := Vector3(probe_xz.x, ground_y, probe_xz.z)
	var hint := ""

	if _carrying_vehicle_type == "bike":
		var in_water := (water_surf != -INF and ground_y <= water_surf + 0.18) or ground_y <= WATER_LEVEL + 0.15
		if blocked:
			hint = "Local obstruído"
		elif in_water:
			hint = "Bicicleta só pode ser colocada em terra firme"
		elif not has_ground or ground_normal.y < 0.72:
			hint = "Terreno muito íngreme"
		else:
			valid = true
			place_pos = Vector3(probe_xz.x, ground_y + 0.03, probe_xz.z)
			hint = "Colocar bicicleta"
	else:
		# Caiaque: válido na água (rio/piscina) ou na margem próxima
		var over_water := water_surf != -INF and ground_y <= water_surf + 0.25
		var near_bank := _is_near_water_bank(Vector3(probe_xz.x, ground_y, probe_xz.z))
		if blocked:
			hint = "Local obstruído"
		elif over_water:
			valid = true
			place_pos = Vector3(probe_xz.x, water_surf - 0.03, probe_xz.z)
			hint = "Colocar caiaque"
		elif has_ground and near_bank and ground_normal.y >= 0.65:
			valid = true
			place_pos = Vector3(probe_xz.x, ground_y + 0.05, probe_xz.z)
			hint = "Colocar caiaque (margem)"
		else:
			hint = "Coloque o caiaque na água ou na margem"

	_preview_valid = valid
	_preview_pos = place_pos
	_preview_yaw = _yaw
	_preview_root.global_position = place_pos
	_preview_root.rotation = Vector3(0.0, _preview_yaw, 0.0)
	if _preview_mat != null:
		_preview_mat.albedo_color = Color(0.22, 0.90, 0.45, 0.50) if valid else Color(0.95, 0.25, 0.22, 0.48)

	if hint != _preview_last_hint or valid != _preview_last_valid:
		_preview_last_hint = hint
		_preview_last_valid = valid
		vehicle_carry_changed.emit(_carrying_vehicle_type, valid, hint)


func _query_water_surface_at(pos: Vector3) -> float:
	var best := -INF
	var space := get_world_3d().direct_space_state
	var q := PhysicsRayQueryParameters3D.create(
		Vector3(pos.x, pos.y + 4.0, pos.z),
		Vector3(pos.x, pos.y - 3.0, pos.z),
		1
	)
	q.collide_with_bodies = false
	q.collide_with_areas = true
	var hit := space.intersect_ray(q)
	if not hit.is_empty():
		var col = hit.get("collider")
		if col is Area3D and (col as Area3D).is_in_group("water"):
			var area := col as Area3D
			var surf_y: float = area.global_position.y + float(area.get_meta("water_surface_local_y", 0.0))
			best = maxf(best, surf_y)
	if _terrain != null and _terrain.data != null:
		var th: float = _terrain.data.get_height(pos)
		if not is_nan(th) and th < WATER_LEVEL + 0.08:
			best = maxf(best, WATER_LEVEL)
	return best


func _is_near_water_bank(pos: Vector3) -> bool:
	if _terrain == null or _terrain.data == null:
		return false
	var h0: float = _terrain.data.get_height(pos)
	if is_nan(h0) or h0 > WATER_LEVEL + 1.8:
		return false
	for ang_idx in range(8):
		var ang := float(ang_idx) * (TAU / 8.0)
		var sample := pos + Vector3(cos(ang) * 5.5, 0.0, sin(ang) * 5.5)
		var hs: float = _terrain.data.get_height(sample)
		if not is_nan(hs) and hs < WATER_LEVEL:
			return true
	return false


# ==============================================================================
# ESPINGARDA E INTERAÇÃO CONTEXTUAL
# ==============================================================================

func equip_shotgun(equipped: bool) -> void:
	_has_shotgun = equipped
	if _shotgun_view != null:
		_shotgun_view.set_equipped(equipped)
	_emit_shotgun_state()


func drop_shotgun() -> void:
	if not _has_shotgun:
		return
	equip_shotgun(false)
	if _network_manager != null:
		_network_manager.notify_local_equipment(false)
	_update_focused_interactable()


func has_shotgun_equipped() -> bool:
	return _has_shotgun


func set_vehicle_weapon_holstered(holstered: bool) -> void:
	_weapon_holstered_by_vehicle = holstered
	if _shotgun_view != null:
		_shotgun_view.set_holstered(holstered)
	_emit_shotgun_state()


func can_fire_shotgun() -> bool:
	return _has_shotgun and _controls_enabled and not _weapon_holstered_by_vehicle and not is_carrying_vehicle()


func _emit_shotgun_state() -> void:
	shotgun_state_changed.emit(_has_shotgun, can_fire_shotgun())


func trigger_interact() -> void:
	if not _controls_enabled:
		return
	if is_carrying_vehicle():
		try_place_carried_vehicle()
		return
	if is_in_vehicle():
		exit_vehicle(true)
		return
	if is_seated():
		exit_bench_seat(true)
		return
	_update_focused_interactable()
	if _focused_interactable != null and is_instance_valid(_focused_interactable) and _focused_interactable.can_interact(self):
		_focused_interactable.interact(self, _network_manager)
		_update_focused_interactable()


func trigger_fire_shotgun() -> Dictionary:
	if not can_fire_shotgun() or _shotgun_view == null:
		return {"fired": false}
	return _shotgun_view.try_fire(_camera, self, _network_manager)


func get_focused_interactable() -> Interactable:
	return _focused_interactable


func get_head_pitch() -> float:
	return _pitch


func get_anim_state() -> int:
	if is_seated() or is_in_vehicle():
		return AvatarHelper.AnimState.SIT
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


func _on_player_died(_cause: String, _delay: float) -> void:
	if is_carrying_vehicle():
		cancel_carrying_vehicle()
	if is_in_vehicle():
		exit_vehicle(true)
	if is_seated():
		exit_bench_seat(true)
	if _has_shotgun:
		equip_shotgun(false)
		if _network_manager != null:
			_network_manager.notify_local_equipment(false)


func _on_returned_to_menu(_notice: String) -> void:
	if is_carrying_vehicle():
		cancel_carrying_vehicle()
	if is_in_vehicle():
		exit_vehicle(false)
	if is_seated():
		exit_bench_seat(false)
	equip_shotgun(false)
	set_vehicle_weapon_holstered(false)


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
	elif event is InputEventKey and event.pressed and not event.echo:
		if event.keycode == KEY_ESCAPE:
			if is_carrying_vehicle():
				cancel_carrying_vehicle()
				get_viewport().set_input_as_handled()
			elif Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
				Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
			else:
				Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
		elif event.keycode == KEY_E:
			trigger_interact()
			get_viewport().set_input_as_handled()
		elif event.keycode == KEY_G:
			if is_carrying_vehicle():
				cancel_carrying_vehicle()
				get_viewport().set_input_as_handled()
			elif _has_shotgun:
				drop_shotgun()
				get_viewport().set_input_as_handled()
		elif event.keycode == KEY_SPACE and is_seated():
			exit_bench_seat(true)
			get_viewport().set_input_as_handled()
	elif event is InputEventMouseButton and event.pressed:
		if DisplayServer.is_touchscreen_available():
			return
		if event.button_index == MOUSE_BUTTON_RIGHT and is_carrying_vehicle():
			cancel_carrying_vehicle()
			get_viewport().set_input_as_handled()
		elif event.button_index == MOUSE_BUTTON_LEFT:
			if Input.mouse_mode != Input.MOUSE_MODE_CAPTURED:
				Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
			elif is_carrying_vehicle():
				try_place_carried_vehicle()
				get_viewport().set_input_as_handled()
			elif can_fire_shotgun():
				trigger_fire_shotgun()
				get_viewport().set_input_as_handled()


func _process(_delta: float) -> void:
	# Mantém a câmera do passageiro/motorista travada no assento após o frame visual do veículo
	if is_in_vehicle() and is_instance_valid(_active_vehicle):
		global_position = _active_vehicle.get_seat_world_position(_active_vehicle_role)
		if _active_vehicle_role == "passenger":
			var cur_vyaw: float = (_active_vehicle as Node3D).rotation.y
			var dyaw := angle_difference(_last_vehicle_yaw, cur_vyaw)
			_last_vehicle_yaw = cur_vyaw
			if absf(dyaw) > 0.00001:
				_yaw = wrapf(_yaw + dyaw, -PI, PI)
				rotation.y = _yaw


func _physics_process(delta: float) -> void:
	if not _controls_enabled:
		return

	if _fall_grace_frames > 0:
		_fall_grace_frames -= 1

	# Altura suave dos olhos (em pé, banco, bicicleta ou caiaque)
	if _head != null:
		var target_eye := STANDING_EYE_Y
		if is_in_vehicle():
			var is_kayak := (_active_vehicle is KayakVehicle)
			target_eye = KAYAK_EYE_Y if is_kayak else BIKE_EYE_Y
		elif is_seated():
			target_eye = SEATED_EYE_Y
		_head.position.y = lerpf(_head.position.y, target_eye, clampf(12.0 * delta, 0.0, 1.0))

	if is_in_vehicle():
		_process_vehicle_ride(delta)
		return

	if is_seated():
		velocity = Vector3.ZERO
		global_position = _seated_bench.get_seat_world_position()
		reset_fall_tracking(0)
		_update_focused_interactable()
		return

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
	if is_carrying_vehicle():
		_update_vehicle_preview()
		_set_prompt("", false)
	else:
		_update_focused_interactable()


func _process_vehicle_ride(delta: float) -> void:
	if not is_instance_valid(_active_vehicle):
		exit_vehicle(false)
		return

	if _active_vehicle_role == "driver":
		var move_2d := _get_move_input_2d()
		var throttle := clampf(-move_2d.y, -1.0, 1.0)
		var steer := clampf(move_2d.x, -1.0, 1.0)
		var prev_vyaw: float = (_active_vehicle as Node3D).rotation.y
		_active_vehicle.drive_step(delta, throttle, steer)
		if not is_in_vehicle() or not is_instance_valid(_active_vehicle):
			return
		var dyaw := angle_difference(prev_vyaw, (_active_vehicle as Node3D).rotation.y)
		if absf(dyaw) > 0.00001:
			_yaw = wrapf(_yaw + dyaw, -PI, PI)
			rotation.y = _yaw

	velocity = Vector3.ZERO
	global_position = _active_vehicle.get_seat_world_position(_active_vehicle_role)
	reset_fall_tracking(0)
	_update_water_state()
	_update_underwater_visual()
	var exit_label := "Sair do caiaque" if (_active_vehicle is KayakVehicle) else "Descer da bicicleta"
	_set_prompt(exit_label, true)


func _update_focused_interactable() -> void:
	if not _controls_enabled or is_carrying_vehicle():
		_focused_interactable = null
		_set_prompt("", false)
		return
	if is_seated():
		_focused_interactable = null
		_set_prompt("Levantar", true)
		return
	if _camera == null:
		_focused_interactable = null
		_set_prompt("", false)
		return

	var cam_origin := _camera.global_position
	var cam_fwd := -_camera.global_transform.basis.z.normalized()
	var space := _camera.get_world_3d().direct_space_state

	# 1. Raycast direto à frente da câmera no Layer 7 (Interactable)
	var ray_q := PhysicsRayQueryParameters3D.create(
		cam_origin,
		cam_origin + cam_fwd * INTERACT_RAY_DIST,
		Interactable.INTERACTABLE_COLLISION_LAYER
	)
	ray_q.collide_with_bodies = false
	ray_q.collide_with_areas = true
	var hit := space.intersect_ray(ray_q)
	var candidate: Interactable = null
	if not hit.is_empty():
		var col = hit.get("collider")
		if col is Interactable:
			var ia := col as Interactable
			var dist := cam_origin.distance_to(hit["position"])
			if dist <= ia.max_distance and ia.can_interact(self):
				candidate = ia

	# 2. Fallback por proximidade + cone frontal
	if candidate == null:
		var best_score := -INF
		for node in get_tree().get_nodes_in_group("interactable"):
			if not (node is Interactable):
				continue
			var ia := node as Interactable
			if not ia.can_interact(self):
				continue
			var to_ia := ia.global_position + Vector3(0.0, 0.35, 0.0) - cam_origin
			var dist := to_ia.length()
			if dist > minf(INTERACT_PROX_DIST, ia.max_distance) or dist < 0.05:
				continue
			var dot := cam_fwd.dot(to_ia / dist)
			if dot < 0.62:
				continue
			var score := dot * 2.5 - dist * 0.45
			if score > best_score:
				best_score = score
				candidate = ia

	_focused_interactable = candidate
	if _focused_interactable != null:
		_set_prompt(_focused_interactable.get_action_text(self), true)
	else:
		_set_prompt("", false)


func _set_prompt(action_text: String, active: bool) -> void:
	if action_text == _last_prompt_text:
		return
	_last_prompt_text = action_text
	interaction_prompt_changed.emit(action_text, active)


func _update_water_state() -> void:
	_water_surface_y = _compute_water_surface_y()
	if _water_surface_y == -INF or is_in_vehicle():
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
	if is_seated():
		exit_bench_seat(true)
		return
	if is_in_vehicle():
		return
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
