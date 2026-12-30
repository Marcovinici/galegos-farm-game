class_name AvatarHelper
extends RefCounted
## Utilitários compartilhados para o avatar 3D (assets/models/player_avatar/player_avatar.glb):
## - Desativa normal_enabled nos StandardMaterial3D para evitar artefatos em GL Compatibility
## - Poses procedurais de Skeleton3D (2-bone IK): sentado real nos bancos (joelhos 90°)
##   e segurando a espingarda com as duas mãos (em pé, andando, correndo ou sentado)
## - Em Mobile WebGL2 (Android/iOS), pré-assenta poses estáticas (inclusive sentado e armado)
##   em ArrayMesh compartilhados sem Skeleton3D na GPU para garantir visibilidade e alto FPS.

const AVATAR_SCENE_PATH := "res://assets/models/player_avatar/player_avatar.glb"

enum AnimState { IDLE = 0, WALK = 1, RUN = 2, SWIM = 3, SIT = 4 }

const POSE_SPECS := {
	"Idle": {"src": "Idle", "count": 4, "fps": 2.2, "sit": false, "gun": false},
	"Walk": {"src": "Walk", "count": 8, "fps": 8.0, "sit": false, "gun": false},
	"Run": {"src": "Run", "count": 8, "fps": 11.4, "sit": false, "gun": false},
	"Sit": {"src": "Idle", "count": 1, "fps": 1.0, "sit": true, "gun": false},
	"IdleGun": {"src": "Idle", "count": 2, "fps": 1.6, "sit": false, "gun": true},
	"WalkGun": {"src": "Walk", "count": 8, "fps": 8.0, "sit": false, "gun": true},
	"RunGun": {"src": "Run", "count": 6, "fps": 9.0, "sit": false, "gun": true},
	"SitGun": {"src": "Idle", "count": 1, "fps": 1.0, "sit": true, "gun": true},
}

static var _pose_frames: Dictionary = {} # pose_key -> Array[ArrayMesh]
static var _pose_transform: Transform3D = Transform3D.IDENTITY
static var _pose_cache_started: bool = false
static var _pose_cache_ready: bool = false
static var _pose_cache_failed: bool = false
static var _baker_node: Node = null


static func should_use_static_pose_cache() -> bool:
	if OS.has_feature("web") and EnvironmentSkyLoader.is_mobile_profile():
		return true
	for arg in OS.get_cmdline_user_args():
		if arg == "--force-static-avatar":
			return true
	return false


static func is_static_pose_cache_failed() -> bool:
	return _pose_cache_failed


static func get_static_pose_transform() -> Transform3D:
	return _pose_transform


static func attach_region_hitboxes(parent: Node3D, owner_node: Node, peer_id: int) -> Array[PlayerHitbox]:
	var out: Array[PlayerHitbox] = []
	if parent == null:
		return out
	var existing := parent.get_node_or_null("Hitboxes")
	if existing != null:
		for child in existing.get_children():
			if child is PlayerHitbox:
				var hb := child as PlayerHitbox
				hb.owner_player = owner_node
				hb.set_owner_peer_id(peer_id)
				out.append(hb)
		return out

	var root := Node3D.new()
	root.name = "Hitboxes"
	parent.add_child(root)

	# Mapeamento anatômico sobre avatar de 1,83m:
	# head = 100%, chest = 50%, torso = 25%, limbs = 10%
	var specs := [
		{"name": "HitboxHead", "region": "head", "pct": 1.0, "type": "sphere", "pos": Vector3(0.0, 1.62, 0.0), "r": 0.19},
		{"name": "HitboxChest", "region": "chest", "pct": 0.50, "type": "box", "pos": Vector3(0.0, 1.24, 0.0), "size": Vector3(0.42, 0.36, 0.28)},
		{"name": "HitboxTorso", "region": "torso", "pct": 0.25, "type": "box", "pos": Vector3(0.0, 0.92, 0.0), "size": Vector3(0.38, 0.28, 0.26)},
		{"name": "HitboxLeftArm", "region": "limbs", "pct": 0.10, "type": "capsule", "pos": Vector3(-0.31, 1.12, 0.0), "r": 0.09, "h": 0.62},
		{"name": "HitboxRightArm", "region": "limbs", "pct": 0.10, "type": "capsule", "pos": Vector3(0.31, 1.12, 0.0), "r": 0.09, "h": 0.62},
		{"name": "HitboxLeftLeg", "region": "limbs", "pct": 0.10, "type": "capsule", "pos": Vector3(-0.13, 0.40, 0.0), "r": 0.11, "h": 0.78},
		{"name": "HitboxRightLeg", "region": "limbs", "pct": 0.10, "type": "capsule", "pos": Vector3(0.13, 0.40, 0.0), "r": 0.11, "h": 0.78},
	]

	for spec in specs:
		var area := PlayerHitbox.new()
		area.name = str(spec["name"])
		area.hit_region = str(spec["region"])
		area.damage_percent = float(spec["pct"])
		area.owner_peer_id = peer_id
		area.owner_player = owner_node
		area.position = spec["pos"]

		var col := CollisionShape3D.new()
		col.name = "Shape"
		match str(spec["type"]):
			"sphere":
				var sph := SphereShape3D.new()
				sph.radius = float(spec["r"])
				col.shape = sph
			"box":
				var bx := BoxShape3D.new()
				bx.size = spec["size"]
				col.shape = bx
			_:
				var cap := CapsuleShape3D.new()
				cap.radius = float(spec["r"])
				cap.height = float(spec["h"])
				col.shape = cap
		area.add_child(col)
		root.add_child(area)
		out.append(area)
	return out


# ==============================================================================
# POSES PROCEDURAIS (SENTADO NOS BANCOS + SEGURANDO A ESPINGARDA COM AS DUAS MÃOS)
# ==============================================================================

static func apply_pose_overrides(skel: Skeleton3D, seated: bool, holding_gun: bool, pitch: float = 0.0) -> void:
	if skel == null:
		return
	if not seated and not holding_gun:
		return

	if seated:
		var hips := skel.find_bone("mixamorig_Hips")
		var l_up := skel.find_bone("mixamorig_LeftUpLeg")
		var l_leg := skel.find_bone("mixamorig_LeftLeg")
		var l_foot := skel.find_bone("mixamorig_LeftFoot")
		var r_up := skel.find_bone("mixamorig_RightUpLeg")
		var r_leg := skel.find_bone("mixamorig_RightLeg")
		var r_foot := skel.find_bone("mixamorig_RightFoot")

		if hips >= 0:
			var hpos := skel.get_bone_pose_position(hips)
			# Abaixa o quadril para a altura do assento (~56 cm no espaço do esqueleto Mixamo)
			skel.set_bone_pose_position(hips, Vector3(hpos.x, hpos.y - 4.0, 56.0))
		if l_up >= 0 and l_leg >= 0 and l_foot >= 0:
			_aim_bone_to(skel, l_up, l_leg, Vector3(-0.08, 1.0, -0.06))
			_aim_bone_to(skel, l_leg, l_foot, Vector3(-0.04, 0.12, -1.0))
		if r_up >= 0 and r_leg >= 0 and r_foot >= 0:
			_aim_bone_to(skel, r_up, r_leg, Vector3(0.08, 1.0, -0.06))
			_aim_bone_to(skel, r_leg, r_foot, Vector3(0.04, 0.12, -1.0))

		if not holding_gun:
			var l_arm := skel.find_bone("mixamorig_LeftArm")
			var l_fore := skel.find_bone("mixamorig_LeftForeArm")
			var l_hand := skel.find_bone("mixamorig_LeftHand")
			var r_arm := skel.find_bone("mixamorig_RightArm")
			var r_fore := skel.find_bone("mixamorig_RightForeArm")
			var r_hand := skel.find_bone("mixamorig_RightHand")
			if l_arm >= 0 and l_fore >= 0 and l_hand >= 0:
				_solve_two_bone_ik(skel, l_arm, l_fore, l_hand, Vector3(-16.0, 26.0, 62.0), Vector3(-0.8, -0.3, -0.5))
			if r_arm >= 0 and r_fore >= 0 and r_hand >= 0:
				_solve_two_bone_ik(skel, r_arm, r_fore, r_hand, Vector3(16.0, 26.0, 62.0), Vector3(0.8, -0.3, -0.5))

	if holding_gun:
		var l_arm := skel.find_bone("mixamorig_LeftArm")
		var l_fore := skel.find_bone("mixamorig_LeftForeArm")
		var l_hand := skel.find_bone("mixamorig_LeftHand")
		var r_arm := skel.find_bone("mixamorig_RightArm")
		var r_fore := skel.find_bone("mixamorig_RightForeArm")
		var r_hand := skel.find_bone("mixamorig_RightHand")
		var z_base := 78.0 if seated else 128.0
		var pitch_clamped := clampf(pitch, -0.65, 0.65)
		var pitch_z := sin(pitch_clamped) * 18.0
		# Mão direita na coronha/gatilho e mão esquerda apoiando o guarda-mão da espingarda
		var grip_target := Vector3(15.0, 20.0, z_base + pitch_z * 0.25)
		var forend_target := Vector3(9.0, 44.0, z_base + 2.0 + pitch_z)
		if r_arm >= 0 and r_fore >= 0 and r_hand >= 0:
			_solve_two_bone_ik(skel, r_arm, r_fore, r_hand, grip_target, Vector3(0.9, -0.2, -0.7))
		if l_arm >= 0 and l_fore >= 0 and l_hand >= 0:
			_solve_two_bone_ik(skel, l_arm, l_fore, l_hand, forend_target, Vector3(-0.7, 0.1, -0.9))


static func _aim_bone_to(skel: Skeleton3D, bone_idx: int, child_idx: int, target_dir_skel: Vector3) -> void:
	var gpose := skel.get_bone_global_pose(bone_idx)
	var child_gpose := skel.get_bone_global_pose(child_idx)
	var cur_dir := (child_gpose.origin - gpose.origin).normalized()
	var want_dir := target_dir_skel.normalized()
	if cur_dir.length_squared() < 0.001 or want_dir.length_squared() < 0.001:
		return
	var delta_q := Quaternion(cur_dir, want_dir)
	var new_basis := Basis(delta_q) * gpose.basis
	var parent_idx := skel.get_bone_parent(bone_idx)
	var parent_basis := skel.get_bone_global_pose(parent_idx).basis if parent_idx >= 0 else Basis.IDENTITY
	var local_q := (parent_basis.inverse() * new_basis).get_rotation_quaternion()
	skel.set_bone_pose_rotation(bone_idx, local_q)


static func _solve_two_bone_ik(skel: Skeleton3D, upper_idx: int, lower_idx: int, tip_idx: int, target_pos: Vector3, pole_dir: Vector3) -> void:
	var p0 := skel.get_bone_global_pose(upper_idx).origin
	var p1 := skel.get_bone_global_pose(lower_idx).origin
	var p2 := skel.get_bone_global_pose(tip_idx).origin
	var l1 := p0.distance_to(p1)
	var l2 := p1.distance_to(p2)
	if l1 < 0.1 or l2 < 0.1:
		return
	var to_t := target_pos - p0
	var d := clampf(to_t.length(), absf(l1 - l2) + 0.5, (l1 + l2) - 0.5)
	var dir := to_t.normalized()
	var cos_a := clampf((l1 * l1 + d * d - l2 * l2) / (2.0 * l1 * d), -1.0, 1.0)
	var sin_a := sqrt(maxf(0.0, 1.0 - cos_a * cos_a))
	var bend_axis := pole_dir - dir * pole_dir.dot(dir)
	if bend_axis.length_squared() < 0.0001:
		bend_axis = Vector3(0.0, 0.0, -1.0)
	bend_axis = bend_axis.normalized()
	var joint_pos := p0 + (dir * cos_a + bend_axis * sin_a) * l1
	_aim_bone_to(skel, upper_idx, lower_idx, joint_pos - p0)
	_aim_bone_to(skel, lower_idx, tip_idx, target_pos - joint_pos)


# ==============================================================================
# CACHE DE POSES ESTÁTICAS PARA MOBILE WEBGL2 (SEM SKELETON3D NA GPU)
# ==============================================================================

static func ensure_static_pose_cache(tree: SceneTree) -> void:
	if _pose_cache_started or _pose_cache_ready or _pose_cache_failed:
		return
	if tree == null or tree.root == null:
		return
	_pose_cache_started = true
	for pose_key in POSE_SPECS.keys():
		var arr: Array[ArrayMesh] = []
		arr.resize(int(POSE_SPECS[pose_key]["count"]))
		_pose_frames[pose_key] = arr

	var baker := _AvatarPoseBaker.new()
	baker.name = "AvatarStaticPoseBaker"
	_baker_node = baker
	tree.root.call_deferred("add_child", baker)


static func get_cached_pose_mesh(pose_key: String, time_sec: float) -> ArrayMesh:
	if not _pose_frames.has(pose_key):
		pose_key = "Idle"
	var frames: Array = _pose_frames.get(pose_key, [])
	if not frames.is_empty():
		var fps := float(POSE_SPECS.get(pose_key, {}).get("fps", 8.0))
		var count := frames.size()
		var idx := int(floor(time_sec * fps)) % count
		if idx < 0:
			idx += count
		var candidate = frames[idx]
		if candidate is ArrayMesh:
			return candidate as ArrayMesh
		for f in frames:
			if f is ArrayMesh:
				return f as ArrayMesh

	# Fallback para Idle[0] enquanto outras poses terminam de assar nos primeiros frames
	var idle_frames: Array = _pose_frames.get("Idle", [])
	for f in idle_frames:
		if f is ArrayMesh:
			return f as ArrayMesh
	return null


static func configure_avatar_instance(root: Node, cast_shadows: bool, vis_range_end: float) -> AnimationPlayer:
	if root == null:
		return null
	_configure_meshes_recursive(root, cast_shadows, vis_range_end)
	var anim_player := _find_animation_player(root)
	if anim_player != null:
		for anim_name in ["Idle", "Walk", "Run"]:
			if anim_player.has_animation(anim_name):
				var anim := anim_player.get_animation(anim_name)
				if anim != null:
					anim.loop_mode = Animation.LOOP_LINEAR
	return anim_player


static func _configure_meshes_recursive(node: Node, cast_shadows: bool, vis_range_end: float) -> void:
	if node is MeshInstance3D:
		var mi := node as MeshInstance3D
		mi.cast_shadow = (
			GeometryInstance3D.SHADOW_CASTING_SETTING_ON
			if cast_shadows
			else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		)
		if vis_range_end > 0.0:
			mi.visibility_range_end = vis_range_end
			mi.visibility_range_end_margin = 0.0
			mi.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_DISABLED

		if mi.mesh != null:
			for i in range(mi.mesh.get_surface_count()):
				var mat := sanitize_material(mi.get_active_material(i))
				if mat != null:
					mi.set_surface_override_material(i, mat)
	for child in node.get_children():
		_configure_meshes_recursive(child, cast_shadows, vis_range_end)


static func sanitize_material(mat: Material) -> Material:
	if mat is StandardMaterial3D:
		var sm := mat as StandardMaterial3D
		if sm.normal_enabled:
			var dup := sm.duplicate(false) as StandardMaterial3D
			dup.normal_enabled = false
			return dup
	return mat


static func _find_animation_player(node: Node) -> AnimationPlayer:
	if node is AnimationPlayer:
		return node as AnimationPlayer
	for child in node.get_children():
		var found := _find_animation_player(child)
		if found != null:
			return found
	return null


static func _find_skeleton(node: Node) -> Skeleton3D:
	if node is Skeleton3D:
		return node as Skeleton3D
	for child in node.get_children():
		var found := _find_skeleton(child)
		if found != null:
			return found
	return null


static func _collect_mesh_instances(node: Node, out: Array[MeshInstance3D]) -> void:
	if node is MeshInstance3D:
		out.append(node as MeshInstance3D)
	for child in node.get_children():
		_collect_mesh_instances(child, out)


static func _get_relative_transform(root: Node, target: Node3D) -> Transform3D:
	var xform := Transform3D.IDENTITY
	var cur: Node = target
	while cur != null and cur != root:
		if cur is Node3D:
			xform = (cur as Node3D).transform * xform
		cur = cur.get_parent()
	return xform


static func _build_clean_mesh_from_sources(mesh_entries: Array[Dictionary], use_skeleton_bake: bool) -> ArrayMesh:
	var combined := ArrayMesh.new()
	for entry in mesh_entries:
		var mi: MeshInstance3D = entry["node"]
		var mats: Array = entry["materials"]
		var src_mesh: Mesh = null
		if use_skeleton_bake:
			src_mesh = mi.bake_mesh_from_current_skeleton_pose()
		else:
			src_mesh = mi.mesh
		if src_mesh == null or src_mesh.get_surface_count() == 0:
			continue
		for s in range(src_mesh.get_surface_count()):
			var raw := src_mesh.surface_get_arrays(s)
			if raw.is_empty() or raw[Mesh.ARRAY_VERTEX] == null:
				continue
			# Mantém apenas VERTEX, NORMAL, UV e INDEX (remove BONES, WEIGHTS, TANGENT, UV2 e CUSTOM0..2)
			var clean := []
			clean.resize(Mesh.ARRAY_MAX)
			clean[Mesh.ARRAY_VERTEX] = raw[Mesh.ARRAY_VERTEX]
			if raw[Mesh.ARRAY_NORMAL] != null:
				clean[Mesh.ARRAY_NORMAL] = raw[Mesh.ARRAY_NORMAL]
			if raw[Mesh.ARRAY_TEX_UV] != null:
				clean[Mesh.ARRAY_TEX_UV] = raw[Mesh.ARRAY_TEX_UV]
			if raw[Mesh.ARRAY_INDEX] != null:
				clean[Mesh.ARRAY_INDEX] = raw[Mesh.ARRAY_INDEX]
			combined.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, clean)
			var surf_idx := combined.get_surface_count() - 1
			if surf_idx >= 0 and s < mats.size() and mats[s] != null:
				combined.surface_set_material(surf_idx, mats[s])
	return combined


class _AvatarPoseBaker extends Node:
	var _rig: Node = null
	var _ap: AnimationPlayer = null
	var _skel: Skeleton3D = null
	var _mesh_entries: Array[Dictionary] = []
	var _queue: Array[Dictionary] = []
	var _pending: Dictionary = {}
	var _warmup_frames: int = 2
	var _baked_count: int = 0

	func _ready() -> void:
		var packed := ResourceLoader.load(AVATAR_SCENE_PATH) as PackedScene
		if packed == null:
			AvatarHelper._pose_cache_failed = true
			queue_free()
			return
		_rig = packed.instantiate()
		add_child(_rig)

		var meshes: Array[MeshInstance3D] = []
		AvatarHelper._collect_mesh_instances(_rig, meshes)
		if meshes.is_empty():
			AvatarHelper._pose_cache_failed = true
			queue_free()
			return

		AvatarHelper._pose_transform = AvatarHelper._get_relative_transform(_rig, meshes[0])
		for mi in meshes:
			# layers=0 oculta da câmera sem desativar a atualização do Skeleton3D
			mi.layers = 0
			mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			var mats: Array = []
			if mi.mesh != null:
				for s in range(mi.mesh.get_surface_count()):
					mats.append(AvatarHelper.sanitize_material(mi.get_active_material(s)))
			_mesh_entries.append({"node": mi, "materials": mats})

		_ap = AvatarHelper._find_animation_player(_rig)
		_skel = AvatarHelper._find_skeleton(_rig)
		if _ap == null or _skel == null:
			_fill_fallback_bind_pose()
			_finish()
			return

		# Prioriza frame 0 de cada estado (em pé, sentado, armado) para resposta imediata
		for pose_key in ["Idle", "Walk", "Run", "Sit", "IdleGun", "WalkGun", "RunGun", "SitGun"]:
			var spec: Dictionary = AvatarHelper.POSE_SPECS[pose_key]
			var src_anim: String = str(spec["src"])
			if _ap.has_animation(src_anim):
				_queue.append({
					"key": pose_key,
					"src": src_anim,
					"idx": 0,
					"time": 0.0,
					"sit": bool(spec["sit"]),
					"gun": bool(spec["gun"]),
				})

		for pose_key in AvatarHelper.POSE_SPECS.keys():
			var spec: Dictionary = AvatarHelper.POSE_SPECS[pose_key]
			var src_anim: String = str(spec["src"])
			if not _ap.has_animation(src_anim):
				continue
			var anim := _ap.get_animation(src_anim)
			var length := anim.length if anim != null and anim.length > 0.01 else 1.0
			var count := int(spec["count"])
			for idx in range(1, count):
				var t := (float(idx) / float(count)) * length
				_queue.append({
					"key": pose_key,
					"src": src_anim,
					"idx": idx,
					"time": t,
					"sit": bool(spec["sit"]),
					"gun": bool(spec["gun"]),
				})

		if _queue.is_empty():
			_fill_fallback_bind_pose()
			_finish()

	func _process(_delta: float) -> void:
		if _warmup_frames > 0:
			_warmup_frames -= 1
			if _warmup_frames == 0:
				_seek_next_task()
			return

		if not _pending.is_empty():
			var mesh := AvatarHelper._build_clean_mesh_from_sources(_mesh_entries, true)
			if mesh.get_surface_count() > 0:
				var pose_key: String = _pending["key"]
				var idx: int = int(_pending["idx"])
				var frames: Array = AvatarHelper._pose_frames[pose_key]
				frames[idx] = mesh
				_baked_count += 1
			elif _baked_count == 0:
				_fill_fallback_bind_pose()
				_finish()
				return
			_pending.clear()

		if not _queue.is_empty():
			_seek_next_task()
		else:
			_finish()

	func _seek_next_task() -> void:
		if _queue.is_empty():
			return
		_pending = _queue.pop_front()
		var src_anim: String = _pending["src"]
		var t: float = float(_pending["time"])
		_skel.reset_bone_poses()
		_ap.play(src_anim)
		_ap.seek(t, true)
		_ap.pause()
		AvatarHelper.apply_pose_overrides(_skel, bool(_pending["sit"]), bool(_pending["gun"]), 0.0)
		_skel.force_update_all_bone_transforms()

	func _fill_fallback_bind_pose() -> void:
		var bind_mesh := AvatarHelper._build_clean_mesh_from_sources(_mesh_entries, false)
		if bind_mesh.get_surface_count() == 0:
			AvatarHelper._pose_cache_failed = true
			return
		for pose_key in AvatarHelper._pose_frames.keys():
			var frames: Array = AvatarHelper._pose_frames[pose_key]
			for i in range(frames.size()):
				frames[i] = bind_mesh
			_baked_count += 1

	func _finish() -> void:
		AvatarHelper._pose_cache_ready = (_baked_count > 0)
		AvatarHelper._baker_node = null
		print("[AvatarHelper] Cache de poses estáticas pronto (%d poses, incluindo sentado e armado)." % _baked_count)
		queue_free()
