class_name AvatarHelper
extends RefCounted
## Utilitários compartilhados para o avatar 3D (assets/models/player_avatar/player_avatar.glb):
## - Desativa normal_enabled nos StandardMaterial3D para evitar artefatos em GL Compatibility
## - Configura shadows e visibility_range adaptativos (desktop vs. mobile)
## - Ativa loop contínuo em Idle, Walk e Run no AnimationPlayer
## - Em Mobile WebGL2 (Android/iOS), pré-assenta poses em ArrayMesh estáticos compartilhados
##   (sem Skeleton3D/skinning na GPU) para contornar bug do GL Compatibility WebGL2 onde
##   malhas com Skeleton3D ficam invisíveis em navegadores mobile (Firefox/Chrome Android).

const AVATAR_SCENE_PATH := "res://assets/models/player_avatar/player_avatar.glb"

enum AnimState { IDLE = 0, WALK = 1, RUN = 2, SWIM = 3 }

const POSE_SPECS := {
	"Idle": {"count": 4, "fps": 2.2},
	"Walk": {"count": 10, "fps": 9.8},
	"Run": {"count": 8, "fps": 11.4},
}

static var _pose_frames: Dictionary = {} # anim_name -> Array[ArrayMesh] (podem conter null enquanto assa)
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


static func ensure_static_pose_cache(tree: SceneTree) -> void:
	if _pose_cache_started or _pose_cache_ready or _pose_cache_failed:
		return
	if tree == null or tree.root == null:
		return
	_pose_cache_started = true
	for anim_name in POSE_SPECS.keys():
		var arr: Array[ArrayMesh] = []
		arr.resize(int(POSE_SPECS[anim_name]["count"]))
		_pose_frames[anim_name] = arr

	var baker := _AvatarPoseBaker.new()
	baker.name = "AvatarStaticPoseBaker"
	_baker_node = baker
	tree.root.call_deferred("add_child", baker)


static func get_cached_pose_mesh(anim_name: String, time_sec: float) -> ArrayMesh:
	if not _pose_frames.has(anim_name):
		anim_name = "Idle"
	var frames: Array = _pose_frames.get(anim_name, [])
	if not frames.is_empty():
		var fps := float(POSE_SPECS.get(anim_name, {}).get("fps", 8.0))
		var count := frames.size()
		var idx := int(floor(time_sec * fps)) % count
		if idx < 0:
			idx += count
		var candidate = frames[idx]
		if candidate is ArrayMesh:
			return candidate as ArrayMesh
		# Enquanto o frame exato ainda está assando, usa o primeiro frame pronto da animação
		for f in frames:
			if f is ArrayMesh:
				return f as ArrayMesh

	# Fallback para Idle[0] enquanto Walk/Run terminam de assar nos primeiros frames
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

		# Prioriza o primeiro frame de cada estado para aparição imediata em ~3 frames
		for anim_name in ["Idle", "Walk", "Run"]:
			if _ap.has_animation(anim_name):
				_queue.append({"anim": anim_name, "idx": 0, "time": 0.0})

		for anim_name in ["Idle", "Walk", "Run"]:
			if not _ap.has_animation(anim_name):
				continue
			var anim := _ap.get_animation(anim_name)
			var length := anim.length if anim != null and anim.length > 0.01 else 1.0
			var count := int(AvatarHelper.POSE_SPECS[anim_name]["count"])
			for idx in range(1, count):
				var t := (float(idx) / float(count)) * length
				_queue.append({"anim": anim_name, "idx": idx, "time": t})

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
				var anim_name: String = _pending["anim"]
				var idx: int = int(_pending["idx"])
				var frames: Array = AvatarHelper._pose_frames[anim_name]
				frames[idx] = mesh
				_baked_count += 1
			elif _baked_count == 0:
				# Fallback garantido se bake_mesh_from_current_skeleton_pose falhar (ex.: headless)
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
		var anim_name: String = _pending["anim"]
		var t: float = float(_pending["time"])
		_ap.play(anim_name)
		_ap.seek(t, true)
		_ap.pause()
		_skel.force_update_all_bone_transforms()

	func _fill_fallback_bind_pose() -> void:
		var bind_mesh := AvatarHelper._build_clean_mesh_from_sources(_mesh_entries, false)
		if bind_mesh.get_surface_count() == 0:
			AvatarHelper._pose_cache_failed = true
			return
		for anim_name in AvatarHelper._pose_frames.keys():
			var frames: Array = AvatarHelper._pose_frames[anim_name]
			for i in range(frames.size()):
				frames[i] = bind_mesh
			_baked_count += 1

	func _finish() -> void:
		AvatarHelper._pose_cache_ready = (_baked_count > 0)
		AvatarHelper._baker_node = null
		print("[AvatarHelper] Cache de poses estáticas pronto (%d poses, sem Skeleton3D na GPU)." % _baked_count)
		queue_free()
