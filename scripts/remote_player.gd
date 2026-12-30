extends Node3D
## Representação visual 3D de um jogador remoto na sala multiplayer:
## - Interpolação suave de posição, rotação (corpo/olhar) e estado de movimento/nado
## - Modelo humanoide realista animado (Idle, Walk, Run e postura de Swim)
## - Em Mobile WebGL2, usa cache compartilhado de poses estáticas (sem Skeleton3D na GPU)
##   para garantir visibilidade 100% em Android/iOS com máximo FPS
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

var _target_pos: Vector3 = Vector3.ZERO
var _target_yaw: float = 0.0
var _target_pitch: float = 0.0
var _anim_state: int = AvatarHelper.AnimState.IDLE
var _current_anim: String = ""
var _anim_player: AnimationPlayer = null
var _initialized: bool = false
var _swim_time: float = 0.0

var _use_static_cache: bool = false
var _static_mesh_inst: MeshInstance3D = null
var _static_anim_time: float = 0.0
var _static_anim_name: String = "Idle"
var _static_anim_speed: float = 1.0
var _hitboxes: Array[PlayerHitbox] = []


func _ready() -> void:
	var mobile := EnvironmentSkyLoader.is_mobile_profile()
	var vis_end := 110.0 if mobile else 200.0
	_use_static_cache = AvatarHelper.should_use_static_pose_cache() and not AvatarHelper.is_static_pose_cache_failed()

	if _use_static_cache:
		AvatarHelper.ensure_static_pose_cache(get_tree())
		# Remove o rig Skeleton3D deste jogador remoto no mobile (economiza CPU/GPU e evita bug WebGL2)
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
		_anim_player = AvatarHelper.configure_avatar_instance(_avatar_model, not mobile, vis_end)

	# Hitboxes por região corporal em layer separado (Layer 8) sem afetar movimento ou câmera
	_hitboxes = AvatarHelper.attach_region_hitboxes(_avatar_pivot, self, peer_id)

	if _name_label != null:
		_name_label.visibility_range_end = 55.0 if mobile else 90.0
		_name_label.visibility_range_end_margin = 0.0
		_name_label.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_DISABLED
	_refresh_name_label()
	_play_anim_for_state(AvatarHelper.AnimState.IDLE)


func setup(p_peer_id: int, p_nickname: String, spawn_pos: Vector3, p_level: int = 1, p_alive: bool = true) -> void:
	peer_id = p_peer_id
	nickname = p_nickname
	level = maxi(p_level, 1)
	_target_pos = spawn_pos
	global_position = spawn_pos
	_initialized = true
	for hb in _hitboxes:
		if is_instance_valid(hb):
			hb.set_owner_peer_id(peer_id)
	set_alive(p_alive)
	_refresh_name_label()


func set_level(new_level: int) -> void:
	level = maxi(new_level, 1)
	_refresh_name_label()


func set_alive(alive: bool) -> void:
	is_alive = alive
	if _avatar_pivot != null:
		_avatar_pivot.visible = alive
	if _name_label != null:
		_name_label.visible = alive
	for hb in _hitboxes:
		if is_instance_valid(hb):
			hb.monitorable = alive


func _refresh_name_label() -> void:
	if _name_label != null:
		_name_label.text = "Nv. %d • %s" % [level, nickname]


func apply_network_state(pos: Vector3, yaw: float, pitch: float, anim_state: int) -> void:
	_target_pos = pos
	_target_yaw = yaw
	_target_pitch = pitch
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


func _process(delta: float) -> void:
	if not _initialized:
		return

	var pos_t := clampf(position_lerp_speed * delta, 0.0, 1.0)
	var rot_t := clampf(rotation_lerp_speed * delta, 0.0, 1.0)
	global_position = global_position.lerp(_target_pos, pos_t)
	rotation.y = lerp_angle(rotation.y, _target_yaw, rot_t)

	if not is_alive:
		return

	if _use_static_cache and _static_mesh_inst != null:
		_static_anim_time += delta * _static_anim_speed
		_apply_static_pose_mesh()

	# Postura suave de nado (inclina o corpo na horizontal na água e retorna em pé em terra)
	if _avatar_pivot != null:
		var is_swim := (_anim_state == AvatarHelper.AnimState.SWIM)
		var target_tilt := deg_to_rad(-62.0) + clampf(_target_pitch * 0.35, -0.3, 0.3) if is_swim else 0.0
		var target_y := 0.95 if is_swim else 0.0
		if is_swim:
			_swim_time += delta * 3.4
			target_y += sin(_swim_time) * 0.06
		_avatar_pivot.rotation.x = lerpf(_avatar_pivot.rotation.x, target_tilt, clampf(8.0 * delta, 0.0, 1.0))
		_avatar_pivot.position.y = lerpf(_avatar_pivot.position.y, target_y, clampf(8.0 * delta, 0.0, 1.0))

	if _name_label != null:
		var label_y := 1.65 if _anim_state == AvatarHelper.AnimState.SWIM else 2.08
		_name_label.position.y = lerpf(_name_label.position.y, label_y, clampf(8.0 * delta, 0.0, 1.0))


func _apply_static_pose_mesh() -> void:
	if _static_mesh_inst == null:
		return
	var xform := AvatarHelper.get_static_pose_transform()
	if xform != Transform3D.IDENTITY:
		_static_mesh_inst.transform = xform
	var pose_mesh := AvatarHelper.get_cached_pose_mesh(_static_anim_name, _static_anim_time)
	if pose_mesh != null and _static_mesh_inst.mesh != pose_mesh:
		_static_mesh_inst.mesh = pose_mesh


func _play_anim_for_state(state: int) -> void:
	var target_name := "Idle"
	var speed := 1.0
	match state:
		AvatarHelper.AnimState.WALK:
			target_name = "Walk"
			speed = 1.0
		AvatarHelper.AnimState.RUN:
			target_name = "Run"
			speed = 1.05
		AvatarHelper.AnimState.SWIM:
			target_name = "Walk"
			speed = 0.82
		_:
			target_name = "Idle"
			speed = 1.0

	if _use_static_cache:
		if _static_anim_name != target_name:
			_static_anim_name = target_name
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
