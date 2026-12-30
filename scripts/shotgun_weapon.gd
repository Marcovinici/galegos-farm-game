class_name ShotgunWeapon
extends Node3D
## Espingarda em primeira pessoa (Subetapa 5A):
## - Usa assets/models/espingarda/espingarda.glb (cano apontando para -Z)
## - Munição infinita com cadência/recarga curta (0.85s), recuo e flash de disparo leves
## - Raycast com oclusão de paredes (Layer 1) + hitboxes regionais (Layer 8: 100/50/25/10%).

signal fired(hit_region: String)

const SHOTGUN_SCENE_PATH := "res://assets/models/espingarda/espingarda.glb"
const BASE_POS := Vector3(0.25, -0.21, -0.44)
const FIRE_COOLDOWN := 0.85
const MAX_RANGE := 65.0

var _model_pivot: Node3D = null
var _muzzle_point: Node3D = null
var _muzzle_flash: MeshInstance3D = null
var _cooldown: float = 0.0
var _recoil: float = 0.0
var _flash_timer: float = 0.0
var _sway_time: float = 0.0
var _equipped: bool = false
var _holstered: bool = false


func _ready() -> void:
	position = BASE_POS
	visible = false
	_build_weapon_view()


func set_equipped(equipped: bool) -> void:
	_equipped = equipped
	if not equipped:
		_cooldown = 0.0
		_recoil = 0.0
		_flash_timer = 0.0
		if _muzzle_flash != null:
			_muzzle_flash.visible = false
	_update_visibility()


func set_holstered(holstered: bool) -> void:
	_holstered = holstered
	_update_visibility()


func is_equipped() -> bool:
	return _equipped


func can_fire() -> bool:
	return _equipped and not _holstered and _cooldown <= 0.0


func _update_visibility() -> void:
	visible = _equipped and not _holstered


func _process(delta: float) -> void:
	if _cooldown > 0.0:
		_cooldown = maxf(0.0, _cooldown - delta)
	if _flash_timer > 0.0:
		_flash_timer -= delta
		if _flash_timer <= 0.0 and _muzzle_flash != null:
			_muzzle_flash.visible = false

	if not visible or _model_pivot == null:
		return

	_recoil = lerpf(_recoil, 0.0, clampf(10.0 * delta, 0.0, 1.0))

	# Inclinação breve de recarga entre 0.18s e 0.65s do cooldown
	var reload_tilt := 0.0
	if _cooldown > 0.12 and _cooldown < (FIRE_COOLDOWN - 0.14):
		var phase := (_cooldown - 0.12) / (FIRE_COOLDOWN - 0.26)
		reload_tilt = sin(phase * PI) * 0.28

	# Balanço sutil ao andar
	var sway_offset := Vector3.ZERO
	var parent_player := get_parent().get_parent().get_parent() if get_parent() != null and get_parent().get_parent() != null else null
	if parent_player is CharacterBody3D:
		var vel := (parent_player as CharacterBody3D).velocity
		var speed := Vector2(vel.x, vel.z).length()
		if speed > 0.5:
			_sway_time += delta * clampf(speed * 1.15, 5.0, 11.0)
			sway_offset.x = cos(_sway_time) * 0.012
			sway_offset.y = absf(sin(_sway_time)) * -0.012

	_model_pivot.position = Vector3(
		sway_offset.x,
		sway_offset.y - reload_tilt * 0.08,
		_recoil * 0.11
	)
	_model_pivot.rotation = Vector3(
		_recoil * 0.22 - reload_tilt * 0.45,
		0.0,
		reload_tilt * 0.32
	)


func try_fire(camera: Camera3D, shooter: PhysicsBody3D, net: NetworkManager) -> Dictionary:
	if not can_fire() or camera == null:
		return {"fired": false}

	_cooldown = FIRE_COOLDOWN
	_recoil = 1.0
	_flash_timer = 0.06
	if _muzzle_flash != null:
		_muzzle_flash.visible = true

	var cam_origin := camera.global_position
	var cam_fwd := -camera.global_transform.basis.z.normalized()
	var cam_right := camera.global_transform.basis.x.normalized()
	var cam_up := camera.global_transform.basis.y.normalized()

	var space := camera.get_world_3d().direct_space_state
	var exclude: Array[RID] = []
	if shooter != null:
		exclude.append(shooter.get_rid())

	# 1. Oclusão contra cenário/paredes/terreno (Layer 1)
	var world_q := PhysicsRayQueryParameters3D.create(cam_origin, cam_origin + cam_fwd * MAX_RANGE, 1, exclude)
	world_q.collide_with_bodies = true
	world_q.collide_with_areas = false
	var world_hit := space.intersect_ray(world_q)
	var max_hit_dist := MAX_RANGE
	var end_pos := cam_origin + cam_fwd * MAX_RANGE
	if not world_hit.is_empty():
		end_pos = world_hit["position"]
		max_hit_dist = cam_origin.distance_to(end_pos)

	# 2. Dispersão fechada de espingarda contra hitboxes regionais (Layer 8 = 128)
	#    No máximo 1 acerto por jogador alvo (escolhendo a região prioritária atingida)
	var spread := 0.018
	var dirs: Array[Vector3] = [
		cam_fwd,
		(cam_fwd + cam_right * spread).normalized(),
		(cam_fwd - cam_right * spread).normalized(),
		(cam_fwd + cam_up * spread).normalized(),
		(cam_fwd - cam_up * spread).normalized(),
	]

	var best_hits_by_peer: Dictionary = {} # peer_id -> {"region": String, "dmg": float, "pos": Vector3}
	var closest_hb_dist := max_hit_dist
	for d in dirs:
		var hb_q := PhysicsRayQueryParameters3D.create(
			cam_origin,
			cam_origin + d * max_hit_dist,
			PlayerSurvival.HITBOX_COLLISION_LAYER,
			exclude
		)
		hb_q.collide_with_bodies = false
		hb_q.collide_with_areas = true
		var hb_hit := space.intersect_ray(hb_q)
		if hb_hit.is_empty():
			continue
		var collider = hb_hit.get("collider")
		if collider is PlayerHitbox:
			var hb := collider as PlayerHitbox
			var pid := hb.owner_peer_id
			var dmg := hb.get_damage_amount()
			var hpos: Vector3 = hb_hit["position"]
			var hdist := cam_origin.distance_to(hpos)
			if hdist < closest_hb_dist:
				closest_hb_dist = hdist
				end_pos = hpos
			if not best_hits_by_peer.has(pid) or dmg > float(best_hits_by_peer[pid]["dmg"]):
				best_hits_by_peer[pid] = {"region": hb.hit_region, "dmg": dmg, "pos": hpos}

	var top_region := ""
	var top_dmg := -1.0
	for pid_variant in best_hits_by_peer.keys():
		var pid := int(pid_variant)
		var info: Dictionary = best_hits_by_peer[pid_variant]
		var reg := str(info["region"])
		var dmg := float(info["dmg"])
		if dmg > top_dmg:
			top_dmg = dmg
			top_region = reg
		if net != null:
			net.request_hit_peer(pid, reg, "Espingarda")

	var muzzle_world := _muzzle_point.global_position if _muzzle_point != null else (cam_origin + cam_fwd * 0.6)
	spawn_tracer_effect(get_tree(), muzzle_world, end_pos)
	if net != null:
		net.notify_local_shot(muzzle_world, end_pos)

	fired.emit(top_region)
	return {"fired": true, "hit_region": top_region, "hits": best_hits_by_peer, "end_pos": end_pos}


static func spawn_tracer_effect(tree: SceneTree, from_pos: Vector3, to_pos: Vector3) -> void:
	if tree == null or tree.root == null:
		return
	var dist := from_pos.distance_to(to_pos)
	if dist < 0.25:
		return
	var tracer := _ShotTracer.new()
	tree.root.add_child(tracer)
	tracer.setup(from_pos, to_pos)


func _build_weapon_view() -> void:
	_model_pivot = Node3D.new()
	_model_pivot.name = "ModelPivot"
	add_child(_model_pivot)

	var packed := ResourceLoader.load(SHOTGUN_SCENE_PATH) as PackedScene
	if packed != null:
		var inst := packed.instantiate() as Node3D
		inst.name = "ShotgunMesh"
		# Modelo nativo tem ~5.2m ao longo de +X; rot Y +90° aponta o cano para -Z
		inst.scale = Vector3(0.18, 0.18, 0.18)
		inst.rotation_degrees = Vector3(0.0, 90.0, 0.0)
		_disable_shadows_recursive(inst)
		_model_pivot.add_child(inst)

	_muzzle_point = Node3D.new()
	_muzzle_point.name = "MuzzlePoint"
	_muzzle_point.position = Vector3(0.0, 0.04, -0.68)
	_model_pivot.add_child(_muzzle_point)

	_muzzle_flash = MeshInstance3D.new()
	_muzzle_flash.name = "MuzzleFlash"
	var sph := SphereMesh.new()
	sph.radius = 0.075
	sph.height = 0.15
	sph.radial_segments = 8
	sph.rings = 4
	_muzzle_flash.mesh = sph
	var fmat := StandardMaterial3D.new()
	fmat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	fmat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	fmat.albedo_color = Color(1.0, 0.86, 0.36, 0.92)
	_muzzle_flash.material_override = fmat
	_muzzle_flash.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_muzzle_flash.visible = false
	_muzzle_point.add_child(_muzzle_flash)


func _disable_shadows_recursive(node: Node) -> void:
	if node is GeometryInstance3D:
		(node as GeometryInstance3D).cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	for c in node.get_children():
		_disable_shadows_recursive(c)


class _ShotTracer extends MeshInstance3D:
	var _life: float = 0.09
	var _mat: StandardMaterial3D = null

	func setup(from_pos: Vector3, to_pos: Vector3) -> void:
		var dist := clampf(from_pos.distance_to(to_pos), 0.2, 65.0)
		var bm := BoxMesh.new()
		bm.size = Vector3(0.018, 0.018, dist)
		mesh = bm
		cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		_mat = StandardMaterial3D.new()
		_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		_mat.albedo_color = Color(1.0, 0.92, 0.56, 0.78)
		material_override = _mat
		global_position = from_pos.lerp(to_pos, 0.5)
		look_at(to_pos, Vector3.UP if absf((to_pos - from_pos).normalized().y) < 0.95 else Vector3.RIGHT)

	func _process(delta: float) -> void:
		_life -= delta
		if _life <= 0.0:
			queue_free()
			return
		if _mat != null:
			_mat.albedo_color.a = clampf((_life / 0.09) * 0.78, 0.0, 0.78)
