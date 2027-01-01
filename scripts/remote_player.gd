extends Node3D
## Representação visual 3D de um jogador remoto na sala multiplayer:
## - Interpolação suave de posição, rotação (corpo/olhar) e estado de movimento/nado/sentado
## - Pose real sentada nos bancos (joelhos 90°, pés no chão) e segurando a espingarda com as duas mãos
## - Em Mobile WebGL2, usa cache compartilhado de poses estáticas (sem Skeleton3D na GPU)
## - Hitboxes por região corporal em Layer 8 (head 100%, chest 50%, torso 25%, limbs 10%)
## - Label3D discreto com nível e apelido ("Nv. X • Nome") acima da cabeça.

@export var position_lerp_speed: float = 12.0
@export var rotation_lerp_speed: float = 14.0
@export var teleport_snap_distance: float = 12.0

@onready var _avatar_pivot: Node3D = $AvatarPivot
@onready var _avatar_model: Node3D = $AvatarPivot/AvatarModel
@onready var _name_label: Label3D = $NameLabel

var peer_id: int = 0
var nickname: String = "Jogador"
var level: int = 1
var is_alive: bool = true
var has_shotgun: bool = false

var _target_pos: Vector3 = Vector3.ZERO
var _target_yaw: float = 0.0
var _target_pitch: float = 0.0
var _anim_state: int = AvatarHelper.AnimState.IDLE
var _current_anim: String = ""
var _anim_player: AnimationPlayer = null
var _skeleton: Skeleton3D = null
var _initialized: bool = false
var _swim_time: float = 0.0

var _use_static_cache: bool = false
var _static_mesh_inst: MeshInstance3D = null
var _static_anim_time: float = 0.0
var _static_pose_key: String = "Idle"
var _static_anim_speed: float = 1.0
var _hitboxes: Array[PlayerHitbox] = []
var _hitboxes_root: Node3D = null

var _remote_shotgun: Node3D = null
var _remote_flash: MeshInstance3D = null
var _remote_flash_timer: float = 0.0
var _attached_vehicle: Node = null
var _attached_role: String = ""


func _ready() -> void:
	add_to_group("quality_responsive")
	# Executa depois da interpolação dos veículos (priority 0) para colar 100% no assento sem atraso
	process_priority = 30
	process_physics_priority = 30
	var low := EnvironmentSkyLoader.is_low_quality()
	var vis_end := 95.0 if low else 200.0
	_use_static_cache = AvatarHelper.should_use_static_pose_cache() and not AvatarHelper.is_static_pose_cache_failed()

	if _use_static_cache:
		AvatarHelper.ensure_static_pose_cache(get_tree())
		if _avatar_model != null:
			_avatar_model.queue_free()
			_avatar_model = null
		_static_mesh_inst = MeshInstance3D.new()
		_static_mesh_inst.name = "StaticAvatarMesh"
		_static_mesh_inst.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		_static_mesh_inst.visibility_range_end = vis_end
		_static_mesh_inst.visibility_range_end_margin = 0.0
		_static_mesh_inst.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_DISABLED
		_avatar_pivot.add_child(_static_mesh_inst)
		_apply_static_pose_mesh()
	else:
		_anim_player = AvatarHelper.configure_avatar_instance(_avatar_model, not low, vis_end)
		_skeleton = AvatarHelper._find_skeleton(_avatar_model)
		if _anim_player != null:
			# Controle manual para aplicar IK de sentado/espingarda logo após cada avanço sem flicker
			_anim_player.callback_mode_process = AnimationPlayer.ANIMATION_CALLBACK_MODE_PROCESS_MANUAL

	# Espingarda em 3ª pessoa alinhada às mãos do avatar (em pé e sentado)
	_setup_remote_shotgun(vis_end)

	# Hitboxes por região corporal em layer separado (Layer 8) sem afetar movimento ou câmera
	_hitboxes = AvatarHelper.attach_region_hitboxes(_avatar_pivot, self, peer_id)
	_hitboxes_root = _avatar_pivot.get_node_or_null("Hitboxes") as Node3D

	if _name_label != null:
		_name_label.visibility_range_end = 48.0 if low else 90.0
		_name_label.visibility_range_end_margin = 0.0
		_name_label.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_DISABLED
	_refresh_name_label()
	_play_anim_for_state(AvatarHelper.AnimState.IDLE)


func apply_quality_mode(mode: String) -> void:
	var low := (mode == EnvironmentSkyLoader.QUALITY_LOW)
	var vis_end := 95.0 if low else 200.0
	if _static_mesh_inst != null and is_instance_valid(_static_mesh_inst):
		_static_mesh_inst.visibility_range_end = vis_end
	elif _avatar_model != null and is_instance_valid(_avatar_model):
		_update_avatar_vis_recursive(_avatar_model, vis_end, not low)
	if _remote_shotgun != null and is_instance_valid(_remote_shotgun):
		_configure_remote_gun_meshes(_remote_shotgun, vis_end)
	if _name_label != null and is_instance_valid(_name_label):
		_name_label.visibility_range_end = 48.0 if low else 90.0


func _update_avatar_vis_recursive(node: Node, vis_end: float, allow_shadow: bool) -> void:
	if node is GeometryInstance3D:
		var gi := node as GeometryInstance3D
		gi.visibility_range_end = vis_end
		gi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if allow_shadow else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	for c in node.get_children():
		_update_avatar_vis_recursive(c, vis_end, allow_shadow)


func setup(p_peer_id: int, p_nickname: String, spawn_pos: Vector3, p_level: int = 1, p_alive: bool = true, p_has_shotgun: bool = false) -> void:
	peer_id = p_peer_id
	nickname = p_nickname
	level = maxi(p_level, 1)
	_target_pos = spawn_pos
	global_position = spawn_pos
	_initialized = true
	for hb in _hitboxes:
		if is_instance_valid(hb):
			hb.set_owner_peer_id(peer_id)
	set_has_shotgun(p_has_shotgun)
	set_alive(p_alive)
	_refresh_name_label()


func set_level(new_level: int) -> void:
	level = maxi(new_level, 1)
	_refresh_name_label()


func set_has_shotgun(equipped: bool) -> void:
	has_shotgun = equipped
	if _remote_shotgun != null:
		_remote_shotgun.visible = has_shotgun and is_alive and not _is_driving_vehicle()
	_play_anim_for_state(_anim_state)


func attach_to_vehicle(vehicle: Node, role: String) -> void:
	_attached_vehicle = vehicle
	_attached_role = role
	if _attached_vehicle != null and is_instance_valid(_attached_vehicle):
		global_position = _attached_vehicle.get_seat_world_position(_attached_role)
		_target_pos = global_position
		_anim_state = AvatarHelper.AnimState.SIT
		_play_anim_for_state(_anim_state)
	if _remote_shotgun != null:
		_remote_shotgun.visible = has_shotgun and is_alive and not _is_driving_vehicle()


func detach_from_vehicle() -> void:
	_attached_vehicle = null
	_attached_role = ""
	if _avatar_pivot != null:
		_avatar_pivot.rotation.z = 0.0
	if _remote_shotgun != null:
		_remote_shotgun.visible = has_shotgun and is_alive


func _is_driving_vehicle() -> bool:
	return _attached_vehicle != null and is_instance_valid(_attached_vehicle) and _attached_role == "driver"


func set_alive(alive: bool) -> void:
	is_alive = alive
	if _avatar_pivot != null:
		_avatar_pivot.visible = alive
	if _name_label != null:
		_name_label.visible = alive
	if _remote_shotgun != null:
		_remote_shotgun.visible = has_shotgun and alive and not _is_driving_vehicle()
	for hb in _hitboxes:
		if is_instance_valid(hb):
			hb.monitorable = alive


func play_remote_shot(muzzle_pos: Vector3, hit_pos: Vector3) -> void:
	_remote_flash_timer = 0.08
	if _remote_flash != null:
		_remote_flash.visible = true
	ShotgunWeapon.spawn_tracer_effect(get_tree(), muzzle_pos, hit_pos)


func _refresh_name_label() -> void:
	if _name_label != null:
		_name_label.text = "Nv. %d • %s" % [level, nickname]


func apply_network_state(pos: Vector3, yaw: float, pitch: float, anim_state: int) -> void:
	_target_yaw = yaw
	_target_pitch = pitch
	var on_vehicle := _attached_vehicle != null and is_instance_valid(_attached_vehicle)
	if on_vehicle:
		# Enquanto montado em veículo, ignora posição atrasada do pacote de player (cola direto no assento)
		_target_pos = _attached_vehicle.get_seat_world_position(_attached_role)
		global_position = _target_pos
		_initialized = true
	else:
		_target_pos = pos
		if not _initialized:
			global_position = pos
			rotation.y = yaw
			_initialized = true
		elif global_position.distance_to(pos) > teleport_snap_distance:
			global_position = pos
			rotation.y = yaw

	if anim_state != _anim_state:
		_anim_state = anim_state
		_play_anim_for_state(_anim_state)


func _physics_process(_delta: float) -> void:
	if not _initialized:
		return
	if _attached_vehicle != null and is_instance_valid(_attached_vehicle):
		# Mantém hitboxes e posição sincronizados no tick de física (útil para tiros em movimento)
		global_position = _attached_vehicle.get_seat_world_position(_attached_role)
		_target_pos = global_position
		if _attached_role == "driver":
			rotation.y = (_attached_vehicle as Node3D).rotation.y


func _process(delta: float) -> void:
	if not _initialized:
		return

	if _remote_flash_timer > 0.0:
		_remote_flash_timer -= delta
		if _remote_flash_timer <= 0.0 and _remote_flash != null:
			_remote_flash.visible = false

	var pos_t := clampf(position_lerp_speed * delta, 0.0, 1.0)
	var rot_t := clampf(rotation_lerp_speed * delta, 0.0, 1.0)
	var on_vehicle := _attached_vehicle != null and is_instance_valid(_attached_vehicle)
	if on_vehicle:
		# Cola diretamente no assento do veículo (zero lag/flutuação em alta velocidade)
		global_position = _attached_vehicle.get_seat_world_position(_attached_role)
		_target_pos = global_position
		if _attached_role == "driver":
			rotation.y = (_attached_vehicle as Node3D).rotation.y
		else:
			rotation.y = lerp_angle(rotation.y, _target_yaw, rot_t)
	else:
		if _attached_vehicle != null:
			detach_from_vehicle()
		global_position = global_position.lerp(_target_pos, pos_t)
		rotation.y = lerp_angle(rotation.y, _target_yaw, rot_t)

	if not is_alive:
		return

	var is_swim := (not on_vehicle) and (_anim_state == AvatarHelper.AnimState.SWIM)
	var is_sit := on_vehicle or (_anim_state == AvatarHelper.AnimState.SIT)
	var show_gun := has_shotgun and not is_swim and not _is_driving_vehicle()

	if _use_static_cache and _static_mesh_inst != null:
		_static_anim_time += delta * _static_anim_speed
		_apply_static_pose_mesh()
	else:
		if _skeleton != null:
			_skeleton.reset_bone_poses()
		if _anim_player != null:
			_anim_player.advance(delta)
		if _skeleton != null and (is_sit or show_gun):
			AvatarHelper.apply_pose_overrides(_skeleton, is_sit, show_gun, _target_pitch)

	# Postura de nado no pivot (sentado usa dobramento real dos ossos sem afundar no chão!)
	if _avatar_pivot != null:
		var target_tilt := 0.0
		var target_y := 0.0
		if is_swim:
			target_tilt = deg_to_rad(-62.0) + clampf(_target_pitch * 0.35, -0.3, 0.3)
			_swim_time += delta * 3.4
			target_y = 0.95 + sin(_swim_time) * 0.06
		_avatar_pivot.rotation.x = lerpf(_avatar_pivot.rotation.x, target_tilt, clampf(8.0 * delta, 0.0, 1.0))
		_avatar_pivot.position.y = lerpf(_avatar_pivot.position.y, target_y, clampf(8.0 * delta, 0.0, 1.0))

	# Alinha a espingarda exatamente entre as duas mãos (em pé ou sentado) acompanhando o pitch
	if _remote_shotgun != null and _remote_shotgun.visible:
		var gun_y := 0.77 if is_sit else 1.27
		var pitch_clamped := clampf(_target_pitch, -0.65, 0.65)
		var target_gun_pos := Vector3(0.13, gun_y + sin(pitch_clamped) * 0.06, -0.26)
		_remote_shotgun.position = _remote_shotgun.position.lerp(target_gun_pos, clampf(16.0 * delta, 0.0, 1.0))
		_remote_shotgun.rotation.x = lerpf(_remote_shotgun.rotation.x, pitch_clamped, clampf(14.0 * delta, 0.0, 1.0))

	# Abaixa as hitboxes regionais quando o jogador está sentado para manter precisão de tiro na cabeça
	if _hitboxes_root != null:
		var target_hb_y := -0.50 if is_sit else 0.0
		_hitboxes_root.position.y = lerpf(_hitboxes_root.position.y, target_hb_y, clampf(14.0 * delta, 0.0, 1.0))

	if _name_label != null:
		var label_y := 2.08
		if is_swim:
			label_y = 1.65
		elif is_sit:
			label_y = 1.56
		_name_label.position.y = lerpf(_name_label.position.y, label_y, clampf(10.0 * delta, 0.0, 1.0))


func _setup_remote_shotgun(vis_end: float) -> void:
	if _avatar_pivot == null:
		return
	_remote_shotgun = Node3D.new()
	_remote_shotgun.name = "RemoteShotgun"
	_remote_shotgun.position = Vector3(0.13, 1.27, -0.26)
	_remote_shotgun.visible = false
	_avatar_pivot.add_child(_remote_shotgun)

	var packed := ResourceLoader.load(ShotgunWeapon.SHOTGUN_SCENE_PATH) as PackedScene
	if packed != null:
		var model := packed.instantiate() as Node3D
		model.name = "ShotgunMesh"
		model.scale = Vector3(0.19, 0.19, 0.19)
		model.rotation_degrees = Vector3(0.0, 90.0, 0.0)
		_configure_remote_gun_meshes(model, vis_end)
		_remote_shotgun.add_child(model)

	_remote_flash = MeshInstance3D.new()
	_remote_flash.name = "RemoteMuzzleFlash"
	_remote_flash.position = Vector3(0.0, 0.04, -0.70)
	var sph := SphereMesh.new()
	sph.radius = 0.09
	sph.height = 0.18
	sph.radial_segments = 8
	sph.rings = 4
	_remote_flash.mesh = sph
	var fmat := StandardMaterial3D.new()
	fmat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	fmat.albedo_color = Color(1.0, 0.84, 0.32, 1.0)
	_remote_flash.material_override = fmat
	_remote_flash.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_remote_flash.visible = false
	_remote_shotgun.add_child(_remote_flash)


func _configure_remote_gun_meshes(node: Node, vis_end: float) -> void:
	if node is GeometryInstance3D:
		var gi := node as GeometryInstance3D
		gi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		gi.visibility_range_end = vis_end
		gi.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_DISABLED
	for c in node.get_children():
		_configure_remote_gun_meshes(c, vis_end)


func _apply_static_pose_mesh() -> void:
	if _static_mesh_inst == null:
		return
	var xform := AvatarHelper.get_static_pose_transform()
	if xform != Transform3D.IDENTITY:
		_static_mesh_inst.transform = xform
	var pose_mesh := AvatarHelper.get_cached_pose_mesh(_static_pose_key, _static_anim_time)
	if pose_mesh != null and _static_mesh_inst.mesh != pose_mesh:
		_static_mesh_inst.mesh = pose_mesh


func _play_anim_for_state(state: int) -> void:
	var target_name := "Idle"
	var pose_key := "Idle"
	var speed := 1.0
	var gun := has_shotgun and state != AvatarHelper.AnimState.SWIM and not _is_driving_vehicle()
	match state:
		AvatarHelper.AnimState.WALK:
			target_name = "Walk"
			pose_key = "WalkGun" if gun else "Walk"
			speed = 1.0
		AvatarHelper.AnimState.RUN:
			target_name = "Run"
			pose_key = "RunGun" if gun else "Run"
			speed = 1.05
		AvatarHelper.AnimState.SWIM:
			target_name = "Walk"
			pose_key = "Walk"
			speed = 0.82
		AvatarHelper.AnimState.SIT:
			target_name = "Idle"
			pose_key = "SitGun" if gun else "Sit"
			speed = 0.65
		_:
			target_name = "Idle"
			pose_key = "IdleGun" if gun else "Idle"
			speed = 1.0

	if _use_static_cache:
		if _static_pose_key != pose_key:
			_static_pose_key = pose_key
			_static_anim_time = 0.0
		_static_anim_speed = speed
		_apply_static_pose_mesh()
		return

	if _anim_player == null:
		return
	if not _anim_player.has_animation(target_name):
		return
	if _current_anim != target_name:
		_current_anim = target_name
		_anim_player.play(target_name, 0.18, speed)
	else:
		_anim_player.speed_scale = speed
