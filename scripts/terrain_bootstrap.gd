extends Terrain3D
## Configura o terreno e ambiente procedural da Galego's Farm:
## - Importa heightmap_512.r16 (platôs ampliados, escavação real da piscina, rodovia e leito do rio)
## - Gera color map leve para demarcar rodovia, estradinhas, leito do rio e platôs
## - Cria plano de água do rio + volume Area3D "water" (y = 3.2 m) para física de nado
## - Instancia árvores 3D leves (.glb) via MultiMesh em alta densidade na mata ciliar e bosques
## - Gera malha 3D dedicada da rodovia com asfalto PBR 1K + faixas brasileiras e placas de sinalização.

const HEIGHTMAP_R16 := "res://terrain/heightmap_512.r16"
const HEIGHTMAP_SIZE := Vector2i(512, 512)
const HEIGHTMAP_RANGE := Vector2(0.0, 90.0)
const WATER_LEVEL := 3.2
const LIGHTWEIGHT_SHADER_PATH := "res://assets/shaders/terrain_lightweight.gdshader"
const HIGHWAY_SHADER_PATH := "res://assets/shaders/highway_asphalt.gdshader"

const ASPHALT_DIFF_TEX := "res://assets/textures/asfalto/asphalt_02/asphalt_02_diff_1k.jpg"
const ASPHALT_NOR_TEX := "res://assets/textures/asfalto/asphalt_02/asphalt_02_nor_gl_1k.jpg"
const ASPHALT_ROUGH_TEX := "res://assets/textures/asfalto/asphalt_02/asphalt_02_rough_1k.jpg"

const BUILDING_CLEAR_ZONES: Array = [
	[Vector2(-53.0, -156.0), 34.0],  # Galego's Farm (sede 20x22 + churrasqueira + piscina + cerca)
	[Vector2(20.0, -142.0), 17.0],   # Capela (~11x16 m)
	[Vector2(38.0, -118.0), 16.0],   # Casa próxima 1 (~12x13 m)
	[Vector2(52.0, -42.0), 16.0],    # Casa próxima 2 (~12x13 m)
	[Vector2(135.0, 130.0), 15.0],   # Casa distante 1
	[Vector2(-140.0, 125.0), 15.0],  # Casa distante 2
	[Vector2(140.0, -125.0), 15.0],  # Casa distante 3
	[Vector2(-155.0, 15.0), 15.0],   # Casa distante 4
]

const GRASS_BLADE_TEX := "res://assets/textures/foliage/grass_blades_albedo.png"
const BARK_TEX := "res://assets/textures/foliage/bark_albedo.png"
const BERMUDA_GLTF := "res://assets/models/grass_bermuda_01/grass_bermuda_01_1k.gltf"
const FERN_GLTF := "res://assets/models/fern_02/fern_02_1k.gltf"

const TREE_SPECIES: Array = [
	{
		"name": "CommonTree1",
		"path": "res://assets/models/arvores/CommonTree_1.glb",
		"scale_min": 2.4,
		"scale_max": 3.7,
	},
	{
		"name": "CommonTree3",
		"path": "res://assets/models/arvores/CommonTree_3.glb",
		"scale_min": 2.1,
		"scale_max": 3.2,
	},
	{
		"name": "CommonTree5",
		"path": "res://assets/models/arvores/CommonTree_5.glb",
		"scale_min": 2.3,
		"scale_max": 3.5,
	},
]

var _is_mobile: bool = false
var _grass_ma: Terrain3DMeshAsset = null
var _bermuda_mmi: MultiMeshInstance3D = null
var _ferns_mmi: MultiMeshInstance3D = null
var _delineators_mmi: MultiMeshInstance3D = null
var _tree_species_mmis: Array[MultiMeshInstance3D] = []
var _tree_collider_entries: Array[Dictionary] = []
var _signage_meshes: Array[Dictionary] = []


func _ready() -> void:
	add_to_group("quality_responsive")
	_is_mobile = EnvironmentSkyLoader.is_mobile_profile()
	free_editor_textures = false
	collision_mode = Terrain3DCollision.DYNAMIC_GAME
	tessellation_level = 0
	cast_shadows = RenderingServer.SHADOW_CASTING_SETTING_OFF

	if material != null:
		material.max_regions = Terrain3DMaterial.MAX_REGIONS_64
		material.displacement_scale = 0.0
		material.show_checkered = false
		material.auto_shader_enabled = true
		material.set_shader_param("auto_slope", 1.5)
		material.set_shader_param("blend_sharpness", 0.85)
		var lw_shader := ResourceLoader.load(LIGHTWEIGHT_SHADER_PATH) as Shader
		if lw_shader != null:
			material.shader_override = lw_shader
			material.shader_override_enabled = true

	_import_stage1_terrain()
	_setup_river_water()
	_setup_highway_mesh()
	_setup_highway_signage()

	if assets != null and assets.get_texture_count() == 0:
		await _setup_placeholder_textures()

	_setup_grass_cards()
	_setup_gltf_foliage()
	_setup_forest_and_riparian_trees()
	apply_quality_mode(EnvironmentSkyLoader.get_quality_mode())


func apply_quality_mode(mode: String) -> void:
	var low := (mode == EnvironmentSkyLoader.QUALITY_LOW)

	# 1. Grama instanciada do Terrain3D (lod0_range + distance fade)
	if _grass_ma != null:
		var target_lod0 := 28.0 if low else 96.0
		var changed_lod := not is_equal_approx(_grass_ma.lod0_range, target_lod0)
		if changed_lod:
			_grass_ma.lod0_range = target_lod0
		var gmat := _grass_ma.material_override as StandardMaterial3D
		if gmat != null and gmat.distance_fade_mode != BaseMaterial3D.DISTANCE_FADE_DISABLED:
			if low:
				gmat.distance_fade_max_distance = 22.0
				gmat.distance_fade_min_distance = 30.0
			else:
				gmat.distance_fade_max_distance = 96.0
				gmat.distance_fade_min_distance = 128.0
		if changed_lod and instancer != null:
			instancer.update_mmis(0)

	# 2. Folhagens 3D (grama bermuda e samambaias)
	if _bermuda_mmi != null and is_instance_valid(_bermuda_mmi):
		_bermuda_mmi.visibility_range_end = 34.0 if low else 75.0
		_bermuda_mmi.visibility_range_end_margin = 6.0 if low else 14.0
		if _bermuda_mmi.multimesh != null:
			var total_b := _bermuda_mmi.multimesh.instance_count
			_bermuda_mmi.multimesh.visible_instance_count = maxi(1, int(total_b * 0.42)) if low else -1

	if _ferns_mmi != null and is_instance_valid(_ferns_mmi):
		_ferns_mmi.visibility_range_end = 36.0 if low else 95.0
		_ferns_mmi.visibility_range_end_margin = 6.0 if low else 16.0
		if _ferns_mmi.multimesh != null:
			var total_f := _ferns_mmi.multimesh.instance_count
			_ferns_mmi.multimesh.visible_instance_count = maxi(1, int(total_f * 0.42)) if low else -1

	# 3. Árvores 3D (MultiMesh por espécie + colisores de tronco sincronizados)
	var tree_vis_end := 90.0 if low else 260.0
	var tree_vis_margin := 12.0 if low else 18.0
	var tree_shadow := GeometryInstance3D.SHADOW_CASTING_SETTING_OFF if (low or _is_mobile) else GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	var species_vis_limits: Array[int] = []
	for sp_idx in range(_tree_species_mmis.size()):
		var mmi := _tree_species_mmis[sp_idx]
		if mmi == null or not is_instance_valid(mmi) or mmi.multimesh == null:
			species_vis_limits.push_back(0)
			continue
		var total_t := mmi.multimesh.instance_count
		var vis_t := maxi(1, int(total_t * 0.62)) if low else total_t
		mmi.multimesh.visible_instance_count = vis_t if low else -1
		mmi.visibility_range_end = tree_vis_end
		mmi.visibility_range_end_margin = tree_vis_margin
		mmi.cast_shadow = tree_shadow
		species_vis_limits.push_back(vis_t)

	for entry in _tree_collider_entries:
		var col: CollisionShape3D = entry["shape"] as CollisionShape3D
		if col == null or not is_instance_valid(col):
			continue
		var sp_idx: int = int(entry["species_idx"])
		var inst_idx: int = int(entry["inst_idx"])
		var limit: int = species_vis_limits[sp_idx] if sp_idx < species_vis_limits.size() else 0
		col.disabled = low and (inst_idx >= limit)

	# 4. Placas da rodovia e balizadores
	var sign_vis := 65.0 if low else 160.0
	var sign_shadow := GeometryInstance3D.SHADOW_CASTING_SETTING_OFF if (low or _is_mobile) else GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	for s_entry in _signage_meshes:
		var smi: MeshInstance3D = s_entry["mesh"] as MeshInstance3D
		if smi == null or not is_instance_valid(smi):
			continue
		smi.visibility_range_end = sign_vis
		if bool(s_entry["allow_shadow"]):
			smi.cast_shadow = sign_shadow

	if _delineators_mmi != null and is_instance_valid(_delineators_mmi):
		_delineators_mmi.visibility_range_end = 70.0 if low else 185.0
		_delineators_mmi.visibility_range_end_margin = 8.0 if low else 18.0
		if _delineators_mmi.multimesh != null:
			var total_d := _delineators_mmi.multimesh.instance_count
			_delineators_mmi.multimesh.visible_instance_count = maxi(1, int(total_d * 0.55)) if low else -1


func _import_stage1_terrain() -> void:
	if data == null or not FileAccess.file_exists(HEIGHTMAP_R16):
		return

	var height_img := Terrain3DUtil.load_image(
		HEIGHTMAP_R16,
		ResourceLoader.CACHE_MODE_IGNORE,
		HEIGHTMAP_RANGE,
		HEIGHTMAP_SIZE
	)
	if height_img == null:
		push_warning("Falha ao carregar heightmap: " + HEIGHTMAP_R16)
		return

	var color_img := _build_stage1_colormap(HEIGHTMAP_SIZE.x, HEIGHTMAP_SIZE.y)
	var origin := Vector3(-HEIGHTMAP_SIZE.x * 0.5, 0.0, -HEIGHTMAP_SIZE.y * 0.5)
	data.import_images([height_img, null, color_img], origin, 0.0, 1.0)
	if OS.has_feature("editor") and not OS.has_feature("web"):
		data.save_directory("res://terrain")


func _build_stage1_colormap(width: int, height: int) -> Image:
	var img := Image.create_empty(width, height, false, Image.FORMAT_RGB8)
	var half_w := width * 0.5
	var half_h := height * 0.5
	var grass_tint := Color(0.92, 1.0, 0.88)
	var road_tint := Color(0.24, 0.25, 0.27)
	var shoulder_tint := Color(0.55, 0.45, 0.34)
	var farm_tint := Color(0.76, 0.68, 0.54)
	var bank_tint := Color(0.66, 0.58, 0.44)

	for pz in range(height):
		var wz := float(pz) - half_h
		for px in range(width):
			var wx := float(px) - half_w
			var c := grass_tint

			# Platô ampliado da Galego's Farm em (-53, -156)
			var farm_dist := Vector2(wx + 53.0, wz + 156.0).length()
			if farm_dist < 35.0:
				var t := clampf((farm_dist - 27.0) / 8.0, 0.0, 1.0)
				c = farm_tint.lerp(c, t)

			# Estrada de terra da porteira (-53, -131.5) até a rodovia (-53, -23.14)
			if wz >= -133.0 and wz <= -22.0:
				var dirt_dist := absf(wx + 53.0)
				if dirt_dist < 8.5:
					var t := clampf((dirt_dist - 3.8) / 4.7, 0.0, 1.0)
					c = shoulder_tint.lerp(c, t)

			# Estradinha da Casa Próxima 1 (38, -106) até a rodovia (38, -10.6)
			if wz >= -107.0 and wz <= -10.0:
				var dirt2_dist := absf(wx - 38.0)
				if dirt2_dist < 6.5:
					var t := clampf((dirt2_dist - 2.8) / 3.7, 0.0, 1.0)
					c = shoulder_tint.lerp(c, t)

			# Platôs da vizinhança e casas distantes
			for zone in BUILDING_CLEAR_ZONES:
				var z_pos: Vector2 = zone[0]
				if z_pos.is_equal_approx(Vector2(-53.0, -156.0)):
					continue
				var b_dist := Vector2(wx - z_pos.x, wz - z_pos.y).length()
				if b_dist < 16.0:
					var t := clampf((b_dist - 11.0) / 5.0, 0.0, 1.0)
					c = farm_tint.lerp(c, t)

			# Acostamento e base da Rodovia
			var road_dist := absf(wz - _road_center_z(wx))
			if road_dist < 10.5:
				if road_dist < 5.0:
					c = road_tint
				else:
					var t := clampf((road_dist - 5.0) / 5.5, 0.0, 1.0)
					c = shoulder_tint.lerp(c, t)

			# Leito e margens do Rio
			var river_dist := absf(wz - _river_center_z(wx))
			if river_dist < 18.0:
				var t := clampf((river_dist - 10.0) / 8.0, 0.0, 1.0)
				c = bank_tint.lerp(c, t)

			img.set_pixel(px, pz, c)
	return img


func _setup_river_water() -> void:
	if get_node_or_null("RiverWater") != null:
		return
	var plane := PlaneMesh.new()
	plane.size = Vector2(512.0, 512.0)
	plane.subdivide_width = 1
	plane.subdivide_depth = 1

	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.09, 0.34, 0.42, 0.78)
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.roughness = 0.12
	mat.metallic = 0.06
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED

	var water := MeshInstance3D.new()
	water.name = "RiverWater"
	water.mesh = plane
	water.material_override = mat
	water.position = Vector3(0.0, WATER_LEVEL, 0.0)
	water.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(water)

	# Volume Area3D abaixo de WATER_LEVEL para ativar física de nado no rio
	var area := Area3D.new()
	area.name = "RiverWaterVolume"
	area.add_to_group("water")
	area.monitoring = true
	area.monitorable = true
	area.position = Vector3(0.0, WATER_LEVEL - 3.0, 0.0)
	area.set_meta("water_surface_local_y", 3.0)

	var col := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(512.0, 6.0, 512.0)
	col.shape = box
	area.add_child(col)
	add_child(area)


func _road_center_z(wx: float) -> float:
	return -16.0 + 10.0 * sin(wx * 0.015)


func _road_dz_dx(wx: float) -> float:
	return 10.0 * 0.015 * cos(wx * 0.015)


func _river_center_z(wx: float) -> float:
	return 68.0 + 18.0 * sin(wx * 0.022 + 0.6)


func _is_blocked_by_buildings_or_roads(wx: float, wz: float, margin: float = 0.0) -> bool:
	for zone in BUILDING_CLEAR_ZONES:
		var z_pos: Vector2 = zone[0]
		var z_radius: float = zone[1]
		if Vector2(wx - z_pos.x, wz - z_pos.y).length() < (z_radius + margin):
			return true
	if wz >= -134.0 and wz <= -22.0 and absf(wx + 53.0) < (6.8 + margin):
		return true
	if wz >= -108.0 and wz <= -10.0 and absf(wx - 38.0) < (5.8 + margin):
		return true
	if absf(wz - _road_center_z(wx)) < (11.5 + margin):
		return true
	return false


func _is_cleared_zone(wx: float, wz: float, margin: float = 0.0) -> bool:
	if _is_blocked_by_buildings_or_roads(wx, wz, margin):
		return true
	if absf(wz - _river_center_z(wx)) < (19.0 + margin):
		return true
	return false


# ==============================================================================
# RODOVIA DEDICADA (MALHA 3D PBR + FAIXAS BRASILEIRAS) E SINALIZAÇÃO
# ==============================================================================

func _setup_highway_mesh() -> void:
	if data == null or get_node_or_null("HighwayMesh") != null:
		return

	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)

	# 5 pontos transversais: saia norte, borda norte, coroa central, borda sul, saia sul
	var cross_offsets: Array[float] = [-5.4, -4.6, 0.0, 4.6, 5.4]
	var cross_vs: Array[float] = [-0.10, 0.0, 0.5, 1.0, 1.10]
	var cross_y_bias: Array[float] = [-0.16, 0.07, 0.11, 0.07, -0.16]

	var x_start := -252.0
	var x_end := 252.0
	var x_step := 2.0
	var stations: Array = []
	var accum_dist := 0.0
	var prev_center := Vector2(x_start, _road_center_z(x_start))

	var wx := x_start
	while wx <= x_end + 0.001:
		var cz := _road_center_z(wx)
		var cur_center := Vector2(wx, cz)
		if stations.size() > 0:
			accum_dist += cur_center.distance_to(prev_center)
		prev_center = cur_center

		var slope := _road_dz_dx(wx)
		var tangent := Vector2(1.0, slope).normalized()
		var perp := Vector2(-tangent.y, tangent.x) # aponta para +Z (sul)
		var u := accum_dist / 6.0

		var row_verts: Array[Vector3] = []
		var row_uvs: Array[Vector2] = []
		for k in range(cross_offsets.size()):
			var p2 := cur_center + perp * cross_offsets[k]
			var h: float = data.get_height(Vector3(p2.x, 0.0, p2.y))
			if is_nan(h):
				h = 6.0
			row_verts.push_back(Vector3(p2.x, h + cross_y_bias[k], p2.y))
			row_uvs.push_back(Vector2(u, cross_vs[k]))
		stations.push_back([row_verts, row_uvs])
		wx += x_step

	for i in range(stations.size() - 1):
		var v0: Array[Vector3] = stations[i][0]
		var uv0: Array[Vector2] = stations[i][1]
		var v1: Array[Vector3] = stations[i + 1][0]
		var uv1: Array[Vector2] = stations[i + 1][1]
		for k in range(cross_offsets.size() - 1):
			# Winding CCW vista de cima (+Y)
			st.set_uv(uv0[k]); st.add_vertex(v0[k])
			st.set_uv(uv1[k]); st.add_vertex(v1[k])
			st.set_uv(uv1[k + 1]); st.add_vertex(v1[k + 1])

			st.set_uv(uv0[k]); st.add_vertex(v0[k])
			st.set_uv(uv1[k + 1]); st.add_vertex(v1[k + 1])
			st.set_uv(uv0[k + 1]); st.add_vertex(v0[k + 1])

	st.generate_normals()
	st.generate_tangents()
	var road_mesh := st.commit()

	var road_mat := _create_highway_material()
	if road_mat != null:
		road_mesh.surface_set_material(0, road_mat)

	var mi := MeshInstance3D.new()
	mi.name = "HighwayMesh"
	mi.mesh = road_mesh
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mi)
	mi.create_trimesh_collision()


func _create_highway_material() -> Material:
	var shader := ResourceLoader.load(HIGHWAY_SHADER_PATH) as Shader
	var diff_tex := ResourceLoader.load(ASPHALT_DIFF_TEX) as Texture2D
	var nor_tex := ResourceLoader.load(ASPHALT_NOR_TEX) as Texture2D
	var rough_tex := ResourceLoader.load(ASPHALT_ROUGH_TEX) as Texture2D
	if shader != null and diff_tex != null:
		var sm := ShaderMaterial.new()
		sm.shader = shader
		sm.set_shader_parameter("albedo_tex", diff_tex)
		if nor_tex != null:
			sm.set_shader_parameter("normal_tex", nor_tex)
		if rough_tex != null:
			sm.set_shader_parameter("roughness_tex", rough_tex)
		return sm

	var fallback := StandardMaterial3D.new()
	fallback.albedo_color = Color(0.22, 0.23, 0.25)
	fallback.roughness = 0.88
	return fallback


func _setup_highway_signage() -> void:
	if data == null or get_node_or_null("HighwaySignage") != null:
		return

	var signage_root := Node3D.new()
	signage_root.name = "HighwaySignage"
	add_child(signage_root)

	var sign_vis := 90.0 if _is_mobile else 160.0
	var post_mat := StandardMaterial3D.new()
	post_mat.albedo_color = Color(0.68, 0.70, 0.73)
	post_mat.metallic = 0.35
	post_mat.roughness = 0.55

	var back_mat := StandardMaterial3D.new()
	back_mat.albedo_color = Color(0.45, 0.47, 0.50)
	back_mat.roughness = 0.75

	var mat_speed60 := _make_sign_material(_build_speed_limit_texture())
	var mat_curve := _make_sign_material(_build_warning_curve_texture())
	var mat_junction := _make_sign_material(_build_warning_junction_texture())
	var mat_farm_right := _make_sign_material(_build_farm_direction_texture(true))
	var mat_farm_left := _make_sign_material(_build_farm_direction_texture(false))

	var post_mesh := CylinderMesh.new()
	post_mesh.top_radius = 0.045
	post_mesh.bottom_radius = 0.05
	post_mesh.height = 2.7
	post_mesh.radial_segments = 8
	post_mesh.surface_set_material(0, post_mat)

	var speed_mesh := CylinderMesh.new()
	speed_mesh.top_radius = 0.42
	speed_mesh.bottom_radius = 0.42
	speed_mesh.height = 0.04
	speed_mesh.radial_segments = 16
	speed_mesh.surface_set_material(0, back_mat)

	var square_mesh := BoxMesh.new()
	square_mesh.size = Vector3(0.72, 0.72, 0.04)
	square_mesh.surface_set_material(0, back_mat)

	var dir_mesh := BoxMesh.new()
	dir_mesh.size = Vector3(2.2, 0.95, 0.05)
	dir_mesh.surface_set_material(0, back_mat)

	var face_speed := QuadMesh.new()
	face_speed.size = Vector2(0.82, 0.82)
	var face_warn := QuadMesh.new()
	face_warn.size = Vector2(0.70, 0.70)
	var face_dir := QuadMesh.new()
	face_dir.size = Vector2(2.14, 0.90)

	# Definição de placas ao longo da pista: [wx, side (-1 norte / +1 sul), kind, face_east]
	var placements := [
		[-145.0, 1.0, "speed60", true],
		[-102.0, 1.0, "curve", true],
		[-76.0, -1.0, "farm_left", true],    # Chegando do oeste para a estradinha (-53)
		[-62.0, -1.0, "junction", true],
		[-34.0, -1.0, "farm_right", false],  # Chegando do leste para a estradinha (-53)
		[-18.0, 1.0, "speed60", false],
		[22.0, -1.0, "junction", true],      # Entrada da estradinha da Casa 1 (38)
		[62.0, 1.0, "curve", false],
		[118.0, -1.0, "speed60", false],
		[155.0, 1.0, "curve", true],
	]

	for idx in range(placements.size()):
		var p = placements[idx]
		var wx: float = p[0]
		var side: float = p[1]
		var kind: String = p[2]
		var face_east: bool = p[3]

		var cz := _road_center_z(wx)
		var slope := _road_dz_dx(wx)
		var tangent := Vector2(1.0, slope).normalized()
		var perp := Vector2(-tangent.y, tangent.x)
		var offset_dist := 6.6 if kind.begins_with("farm_") else 6.0
		var pos2 := Vector2(wx, cz) + perp * (side * offset_dist)
		var h: float = data.get_height(Vector3(pos2.x, 0.0, pos2.y))
		if is_nan(h):
			h = 6.0

		var sign_node := Node3D.new()
		sign_node.name = "RoadSign_%d_%s" % [idx + 1, kind]
		sign_node.position = Vector3(pos2.x, h, pos2.y)
		# Orienta a face da placa (+Z local) voltada para o tráfego que se aproxima
		var look_dir := Vector3(-tangent.x, 0.0, -tangent.y) if face_east else Vector3(tangent.x, 0.0, tangent.y)
		sign_node.rotation.y = atan2(look_dir.x, look_dir.z)

		var cast_mode := GeometryInstance3D.SHADOW_CASTING_SETTING_OFF if _is_mobile else GeometryInstance3D.SHADOW_CASTING_SETTING_ON

		if kind.begins_with("farm_"):
			# Placa grande de rodovia verde com dois postes
			for px in [-0.72, 0.72]:
				var post := MeshInstance3D.new()
				post.mesh = post_mesh
				post.position = Vector3(px, 1.35, 0.0)
				post.cast_shadow = cast_mode
				post.visibility_range_end = sign_vis
				sign_node.add_child(post)
				_signage_meshes.push_back({"mesh": post, "allow_shadow": true})

			var board := MeshInstance3D.new()
			board.mesh = dir_mesh
			board.position = Vector3(0.0, 2.55, 0.03)
			board.cast_shadow = cast_mode
			board.visibility_range_end = sign_vis
			sign_node.add_child(board)
			_signage_meshes.push_back({"mesh": board, "allow_shadow": true})

			var face := MeshInstance3D.new()
			face.mesh = face_dir
			face.material_override = mat_farm_right if kind == "farm_right" else mat_farm_left
			face.position = Vector3(0.0, 2.55, 0.062)
			face.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			face.visibility_range_end = sign_vis
			sign_node.add_child(face)
			_signage_meshes.push_back({"mesh": face, "allow_shadow": false})
		elif kind == "speed60":
			var post := MeshInstance3D.new()
			post.mesh = post_mesh
			post.position = Vector3(0.0, 1.35, 0.0)
			post.cast_shadow = cast_mode
			post.visibility_range_end = sign_vis
			sign_node.add_child(post)
			_signage_meshes.push_back({"mesh": post, "allow_shadow": true})

			var disc := MeshInstance3D.new()
			disc.mesh = speed_mesh
			disc.position = Vector3(0.0, 2.55, 0.03)
			disc.rotation_degrees = Vector3(90.0, 0.0, 0.0)
			disc.cast_shadow = cast_mode
			disc.visibility_range_end = sign_vis
			sign_node.add_child(disc)
			_signage_meshes.push_back({"mesh": disc, "allow_shadow": true})

			var face := MeshInstance3D.new()
			face.mesh = face_speed
			face.material_override = mat_speed60
			face.position = Vector3(0.0, 2.55, 0.056)
			face.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			face.visibility_range_end = sign_vis
			sign_node.add_child(face)
			_signage_meshes.push_back({"mesh": face, "allow_shadow": false})
		else:
			var post := MeshInstance3D.new()
			post.mesh = post_mesh
			post.position = Vector3(0.0, 1.35, 0.0)
			post.cast_shadow = cast_mode
			post.visibility_range_end = sign_vis
			sign_node.add_child(post)
			_signage_meshes.push_back({"mesh": post, "allow_shadow": true})

			var plate := MeshInstance3D.new()
			plate.mesh = square_mesh
			plate.position = Vector3(0.0, 2.55, 0.03)
			plate.rotation_degrees = Vector3(0.0, 0.0, 45.0)
			plate.cast_shadow = cast_mode
			plate.visibility_range_end = sign_vis
			sign_node.add_child(plate)
			_signage_meshes.push_back({"mesh": plate, "allow_shadow": true})

			var face := MeshInstance3D.new()
			face.mesh = face_warn
			face.material_override = mat_curve if kind == "curve" else mat_junction
			face.position = Vector3(0.0, 2.55, 0.056)
			face.rotation_degrees = Vector3(0.0, 0.0, 45.0)
			face.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			face.visibility_range_end = sign_vis
			sign_node.add_child(face)
			_signage_meshes.push_back({"mesh": face, "allow_shadow": false})

		signage_root.add_child(sign_node)

	# Balizadores refletivos ao longo das bordas da pista em um único MultiMesh (1 draw call!)
	var delin_xforms: Array[Transform3D] = []
	var dx := -225.0
	while dx <= 225.0:
		var cz := _road_center_z(dx)
		var slope := _road_dz_dx(dx)
		var tangent := Vector2(1.0, slope).normalized()
		var perp := Vector2(-tangent.y, tangent.x)
		for side: float in [-1.0, 1.0]:
			var pos2: Vector2 = Vector2(dx, cz) + perp * (side * 5.25)
			# Não coloca balizador na boca das estradinhas de terra
			if side < 0.0 and (absf(pos2.x + 53.0) < 9.5 or absf(pos2.x - 38.0) < 8.0):
				continue
			var h: float = data.get_height(Vector3(pos2.x, 0.0, pos2.y))
			if is_nan(h):
				continue
			var yaw := atan2(tangent.x, tangent.y)
			delin_xforms.push_back(Transform3D(Basis(Vector3.UP, yaw), Vector3(pos2.x, h + 0.42, pos2.y)))
		dx += 28.0

	if not delin_xforms.is_empty():
		var delin_mesh := BoxMesh.new()
		delin_mesh.size = Vector3(0.11, 0.88, 0.05)
		var delin_mat := _make_sign_material(_build_delineator_texture())
		delin_mesh.surface_set_material(0, delin_mat)
		_delineators_mmi = _add_multimesh_child("HighwayDelineators", delin_mesh, delin_xforms, 110.0 if _is_mobile else 185.0, false)


func _make_sign_material(tex: Texture2D) -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.albedo_texture = tex
	mat.roughness = 0.45
	mat.metallic = 0.05
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR
	mat.alpha_scissor_threshold = 0.5
	return mat


func _build_speed_limit_texture() -> ImageTexture:
	var sz := 128
	var img := Image.create_empty(sz, sz, false, Image.FORMAT_RGBA8)
	img.fill(Color(0, 0, 0, 0))
	var c := Vector2(sz * 0.5, sz * 0.5)
	for y in range(sz):
		for x in range(sz):
			var d := Vector2(x + 0.5, y + 0.5).distance_to(c)
			if d <= 61.0:
				if d >= 47.0:
					img.set_pixel(x, y, Color(0.84, 0.11, 0.11, 1.0))
				else:
					img.set_pixel(x, y, Color(0.96, 0.96, 0.94, 1.0))
	# Desenha "60" em preto nítido (bitmap 5x7 ampliado)
	_draw_text_pixels(img, "60", 30, 38, 6, Color(0.08, 0.08, 0.08, 1.0))
	_draw_text_pixels(img, "KM/H", 38, 86, 2, Color(0.15, 0.15, 0.15, 1.0))
	img.generate_mipmaps()
	return ImageTexture.create_from_image(img)


func _build_warning_curve_texture() -> ImageTexture:
	var sz := 128
	var img := Image.create_empty(sz, sz, false, Image.FORMAT_RGBA8)
	img.fill(Color(0.96, 0.77, 0.07, 1.0))
	var black := Color(0.07, 0.07, 0.07, 1.0)
	_draw_rect_border(img, 8, 8, sz - 16, sz - 16, 5, black)
	# Seta de curva suave desenhada em coordenadas da placa (rotacionada 45 graus na cena)
	_draw_filled_rect(img, 54, 48, 18, 48, black)
	_draw_filled_rect(img, 54, 48, 38, 18, black)
	for i in range(18):
		_draw_filled_rect(img, 82 + i, 40 + i, 2, 34 - i * 2, black)
	img.generate_mipmaps()
	return ImageTexture.create_from_image(img)


func _build_warning_junction_texture() -> ImageTexture:
	var sz := 128
	var img := Image.create_empty(sz, sz, false, Image.FORMAT_RGBA8)
	img.fill(Color(0.96, 0.77, 0.07, 1.0))
	var black := Color(0.07, 0.07, 0.07, 1.0)
	_draw_rect_border(img, 8, 8, sz - 16, sz - 16, 5, black)
	# Símbolo de entroncamento em T
	_draw_filled_rect(img, 55, 24, 18, 80, black)
	_draw_filled_rect(img, 55, 55, 46, 18, black)
	img.generate_mipmaps()
	return ImageTexture.create_from_image(img)


func _build_farm_direction_texture(arrow_right: bool) -> ImageTexture:
	var w := 256
	var h := 112
	var img := Image.create_empty(w, h, false, Image.FORMAT_RGBA8)
	var green := Color(0.04, 0.42, 0.18, 1.0)
	var white := Color(0.96, 0.97, 0.95, 1.0)
	img.fill(green)
	_draw_rect_border(img, 6, 6, w - 12, h - 12, 4, white)
	_draw_text_pixels(img, "GALEGO'S FARM", 22, 22, 3, white)
	_draw_text_pixels(img, "ENTRADA 120M", 34, 58, 2, white)
	# Seta direcional inferior
	_draw_filled_rect(img, 64, 84, 128, 8, white)
	if arrow_right:
		for i in range(14):
			_draw_filled_rect(img, 184 + i, 76 + i, 2, 24 - i * 2, white)
	else:
		for i in range(14):
			_draw_filled_rect(img, 70 - i, 76 + i, 2, 24 - i * 2, white)
	img.generate_mipmaps()
	return ImageTexture.create_from_image(img)


func _build_delineator_texture() -> ImageTexture:
	var img := Image.create_empty(32, 128, false, Image.FORMAT_RGBA8)
	img.fill(Color(0.92, 0.93, 0.90, 1.0))
	_draw_filled_rect(img, 0, 12, 32, 22, Color(0.86, 0.14, 0.12, 1.0))
	_draw_filled_rect(img, 0, 106, 32, 22, Color(0.20, 0.20, 0.22, 1.0))
	img.generate_mipmaps()
	return ImageTexture.create_from_image(img)


func _draw_filled_rect(img: Image, x0: int, y0: int, rw: int, rh: int, col: Color) -> void:
	var iw := img.get_width()
	var ih := img.get_height()
	for y in range(maxi(y0, 0), mini(y0 + rh, ih)):
		for x in range(maxi(x0, 0), mini(x0 + rw, iw)):
			img.set_pixel(x, y, col)


func _draw_rect_border(img: Image, x0: int, y0: int, rw: int, rh: int, thick: int, col: Color) -> void:
	_draw_filled_rect(img, x0, y0, rw, thick, col)
	_draw_filled_rect(img, x0, y0 + rh - thick, rw, thick, col)
	_draw_filled_rect(img, x0, y0, thick, rh, col)
	_draw_filled_rect(img, x0 + rw - thick, y0, thick, rh, col)


func _draw_text_pixels(img: Image, text: String, x0: int, y0: int, px_scale: int, col: Color) -> void:
	const GLYPHS := {
		"0": ["01110", "10001", "10011", "10101", "11001", "10001", "01110"],
		"1": ["00100", "01100", "00100", "00100", "00100", "00100", "01110"],
		"2": ["01110", "10001", "00001", "00110", "01000", "10000", "11111"],
		"6": ["01110", "10000", "10000", "11110", "10001", "10001", "01110"],
		"A": ["01110", "10001", "10001", "11111", "10001", "10001", "10001"],
		"D": ["11110", "10001", "10001", "10001", "10001", "10001", "11110"],
		"E": ["11111", "10000", "10000", "11110", "10000", "10000", "11111"],
		"F": ["11111", "10000", "10000", "11110", "10000", "10000", "10000"],
		"G": ["01110", "10001", "10000", "10111", "10001", "10001", "01110"],
		"H": ["10001", "10001", "10001", "11111", "10001", "10001", "10001"],
		"K": ["10001", "10010", "10100", "11000", "10100", "10010", "10001"],
		"L": ["10000", "10000", "10000", "10000", "10000", "10000", "11111"],
		"M": ["10001", "11011", "10101", "10001", "10001", "10001", "10001"],
		"N": ["10001", "11001", "10101", "10011", "10001", "10001", "10001"],
		"O": ["01110", "10001", "10001", "10001", "10001", "10001", "01110"],
		"R": ["11110", "10001", "10001", "11110", "10100", "10010", "10001"],
		"S": ["01111", "10000", "10000", "01110", "00001", "00001", "11110"],
		"T": ["11111", "00100", "00100", "00100", "00100", "00100", "00100"],
		"/": ["00001", "00010", "00010", "00100", "01000", "01000", "10000"],
		"'": ["00100", "00100", "00000", "00000", "00000", "00000", "00000"],
		" ": ["00000", "00000", "00000", "00000", "00000", "00000", "00000"],
	}
	var cx := x0
	for i in range(text.length()):
		var ch := text.substr(i, 1).to_upper()
		var rows: Array = GLYPHS.get(ch, GLYPHS[" "])
		for r in range(rows.size()):
			var row_str: String = rows[r]
			for c in range(row_str.length()):
				if row_str.substr(c, 1) == "1":
					_draw_filled_rect(img, cx + c * px_scale, y0 + r * px_scale, px_scale, px_scale, col)
		cx += 6 * px_scale


# ==============================================================================
# VEGETAÇÃO, GRAMA E ÁRVORES 3D LEVES (MATA CILIAR + BOSQUES)
# ==============================================================================

func _setup_grass_cards() -> void:
	if assets == null or instancer == null or data == null:
		return

	var grass_ma: Terrain3DMeshAsset
	if assets.get_mesh_count() > 0:
		grass_ma = assets.get_mesh_asset(0)
	else:
		grass_ma = Terrain3DMeshAsset.new()
		grass_ma.name = "Grass"
		grass_ma.set_generated_type(Terrain3DMeshAsset.TYPE_TEXTURE_CARD)
		grass_ma.height_offset = 0.5
		grass_ma.density = 10.0
		assets.set_mesh_asset(0, grass_ma)

	_grass_ma = grass_ma
	grass_ma.lod0_range = 28.0 if EnvironmentSkyLoader.is_low_quality() else 96.0
	grass_ma.cast_shadows = RenderingServer.SHADOW_CASTING_SETTING_OFF

	var mat := grass_ma.material_override as StandardMaterial3D
	if mat != null:
		var blade_tex := ResourceLoader.load(GRASS_BLADE_TEX) as Texture2D
		if blade_tex != null:
			mat.albedo_texture = blade_tex
			mat.albedo_color = Color(0.92, 0.96, 0.85)
		else:
			mat.albedo_color = Color(0.32, 0.50, 0.18)
		mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR
		mat.alpha_scissor_threshold = 0.45
		mat.cull_mode = BaseMaterial3D.CULL_DISABLED

	var rng := RandomNumberGenerator.new()
	rng.seed = 42
	var xforms: Array[Transform3D] = []
	var half_extent: float = 128.0
	var step: float = 6.5

	var x: float = -half_extent
	while x <= half_extent:
		var z: float = -half_extent
		while z <= half_extent:
			var px := x + rng.randf_range(-2.2, 2.2)
			var pz := z + rng.randf_range(-2.2, 2.2)
			if not _is_cleared_zone(px, pz, 0.0):
				var pos := Vector3(px, 0.0, pz)
				var h: float = data.get_height(pos)
				if not is_nan(h) and h > WATER_LEVEL + 0.5 and h < 22.0:
					var n: Vector3 = data.get_normal(pos)
					if n.y >= 0.88:
						pos.y = h
						var yaw := rng.randf_range(0.0, TAU)
						var s := rng.randf_range(0.85, 1.35)
						var xform_basis := Basis(Vector3.UP, yaw).scaled(Vector3(s, s, s))
						xforms.push_back(Transform3D(xform_basis, pos))
			z += step
		x += step

	if xforms.size() > 0:
		instancer.add_transforms(0, xforms)


func _setup_gltf_foliage() -> void:
	if data == null:
		return

	var bermuda_info := _extract_mesh_and_transform(BERMUDA_GLTF)
	if not bermuda_info.is_empty():
		var bermuda_mesh: Mesh = _sanitize_mesh_normals(bermuda_info["mesh"] as Mesh)
		var bermuda_local: Transform3D = bermuda_info["transform"]
		var rng := RandomNumberGenerator.new()
		rng.seed = 2026
		var xforms: Array[Transform3D] = []
		var count := 140
		for _i in range(count):
			var px := rng.randf_range(-110.0, 110.0)
			var pz := rng.randf_range(-110.0, 110.0)
			if _is_cleared_zone(px, pz, 1.0):
				continue
			var pos := Vector3(px, 0.0, pz)
			var h: float = data.get_height(pos)
			if is_nan(h) or h <= WATER_LEVEL + 0.5 or h >= 18.0:
				continue
			var n: Vector3 = data.get_normal(pos)
			if n.y < 0.90:
				continue
			var s := rng.randf_range(1.2, 2.0)
			var yaw := rng.randf_range(0.0, TAU)
			var world_xf := Transform3D(Basis(Vector3.UP, yaw).scaled(Vector3(s, s, s)), Vector3(px, h, pz))
			xforms.push_back(world_xf * bermuda_local)
		if not xforms.is_empty():
			_bermuda_mmi = _add_multimesh_child("BermudaGrassTufts", bermuda_mesh, xforms, 75.0, false)

	var fern_info := _extract_mesh_and_transform(FERN_GLTF)
	if not fern_info.is_empty():
		var fern_mesh: Mesh = _sanitize_mesh_normals(fern_info["mesh"] as Mesh)
		var fern_local: Transform3D = fern_info["transform"]
		var rng_f := RandomNumberGenerator.new()
		rng_f.seed = 777
		var fern_xforms: Array[Transform3D] = []
		var fcount := 110
		for _i in range(fcount):
			var px := rng_f.randf_range(-180.0, 180.0)
			var pz := rng_f.randf_range(-180.0, 180.0)
			if _is_blocked_by_buildings_or_roads(px, pz, 2.5):
				continue
			if absf(pz - _river_center_z(px)) < 11.0:
				continue
			var pos := Vector3(px, 0.0, pz)
			var h: float = data.get_height(pos)
			if is_nan(h) or h <= WATER_LEVEL + 0.45 or h > 26.0:
				continue
			var n: Vector3 = data.get_normal(pos)
			if n.y < 0.80:
				continue
			var s := rng_f.randf_range(1.1, 1.8)
			var yaw := rng_f.randf_range(0.0, TAU)
			var world_xf := Transform3D(Basis(Vector3.UP, yaw).scaled(Vector3(s, s, s)), Vector3(px, h, pz))
			fern_xforms.push_back(world_xf * fern_local)
		if not fern_xforms.is_empty():
			_ferns_mmi = _add_multimesh_child("ForestFerns", fern_mesh, fern_xforms, 95.0, false)


func _setup_forest_and_riparian_trees() -> void:
	if data == null:
		return

	var loaded_species: Array = []
	for spec in TREE_SPECIES:
		var info := _extract_mesh_and_transform(spec["path"])
		if info.is_empty():
			push_warning("Modelo de árvore não encontrado: " + str(spec["path"]))
			continue
		var fixed_mesh := _prepare_tree_mesh(info["mesh"] as Mesh)
		loaded_species.push_back({
			"name": spec["name"],
			"mesh": fixed_mesh,
			"local_xform": info["transform"],
			"scale_min": spec["scale_min"],
			"scale_max": spec["scale_max"],
			"items": [] as Array[Dictionary],
		})

	if loaded_species.is_empty():
		return

	var rng := RandomNumberGenerator.new()
	rng.seed = 2505
	var placed_positions: Array[Vector2] = []

	# 1. MATA CILIAR DENSA ao longo das DUAS margens do rio (_river_center_z)
	var riparian_step := 4.8
	var bank_bands: Array[float] = [12.5, 18.5, 25.0]
	var wx := -236.0
	while wx <= 236.0:
		var rz := _river_center_z(wx)
		for side: float in [-1.0, 1.0]:
			for band_dist: float in bank_bands:
				if rng.randf() < 0.16:
					continue
				var px := wx + rng.randf_range(-2.2, 2.2)
				var pz: float = rz + side * (band_dist + rng.randf_range(-2.6, 2.6))
				if absf(px) > 244.0 or absf(pz) > 244.0:
					continue
				if _is_blocked_by_buildings_or_roads(px, pz, 4.5):
					continue
				if absf(pz - _river_center_z(px)) < 10.8:
					continue
				var pos := Vector3(px, 0.0, pz)
				var h: float = data.get_height(pos)
				if is_nan(h) or h <= WATER_LEVEL + 0.35 or h > 26.0:
					continue
				var n: Vector3 = data.get_normal(pos)
				if n.y < 0.72:
					continue
				if _too_close_to_tree(px, pz, placed_positions, 4.0):
					continue

				var sp_idx := rng.randi_range(0, loaded_species.size() - 1)
				var need_col := absf(px) < 145.0 and pz > -160.0 and pz < 125.0
				_append_tree_instance(loaded_species[sp_idx], px, h, pz, rng, 1.05, need_col)
				placed_positions.push_back(Vector2(px, pz))
		wx += riparian_step

	# 2. BOSQUES E CAPÕES ESPALHADOS PELO MAPA 512x512
	var grove_centers := [
		Vector2(-150.0, -155.0),
		Vector2(-125.0, -78.0),
		Vector2(-18.0, -82.0),
		Vector2(105.0, -78.0),
		Vector2(165.0, -35.0),
		Vector2(-185.0, -55.0),
		Vector2(-95.0, 145.0),
		Vector2(30.0, 155.0),
		Vector2(180.0, 40.0),
		Vector2(-20.0, -195.0),
		Vector2(95.0, -185.0),
	]
	var trees_per_grove := 18
	for gc in grove_centers:
		for _k in range(trees_per_grove):
			var angle := rng.randf_range(0.0, TAU)
			var rad := sqrt(rng.randf()) * 28.0
			var px: float = gc.x + cos(angle) * rad
			var pz: float = gc.y + sin(angle) * rad
			if absf(px) > 236.0 or absf(pz) > 236.0:
				continue
			if _is_cleared_zone(px, pz, 5.5):
				continue
			var pos := Vector3(px, 0.0, pz)
			var h: float = data.get_height(pos)
			if is_nan(h) or h <= WATER_LEVEL + 0.9 or h > 34.0:
				continue
			var n: Vector3 = data.get_normal(pos)
			if n.y < 0.78:
				continue
			if _too_close_to_tree(px, pz, placed_positions, 5.0):
				continue

			var sp_idx := rng.randi_range(0, loaded_species.size() - 1)
			var need_col := absf(px) < 145.0 and pz > -160.0 and pz < 125.0
			_append_tree_instance(loaded_species[sp_idx], px, h, pz, rng, 1.0, need_col)
			placed_positions.push_back(Vector2(px, pz))

	# 3. ÁRVORES ESPARSAS NAS COLINAS E PASTOS
	var scatter_attempts := 220
	for _i in range(scatter_attempts):
		var px := rng.randf_range(-225.0, 225.0)
		var pz := rng.randf_range(-225.0, 225.0)
		if _is_cleared_zone(px, pz, 6.0):
			continue
		var pos := Vector3(px, 0.0, pz)
		var h: float = data.get_height(pos)
		if is_nan(h) or h <= WATER_LEVEL + 1.0 or h > 36.0:
			continue
		var n: Vector3 = data.get_normal(pos)
		if n.y < 0.78:
			continue
		if _too_close_to_tree(px, pz, placed_positions, 6.5):
			continue

		var sp_idx := rng.randi_range(0, loaded_species.size() - 1)
		var need_col := absf(px) < 145.0 and pz > -160.0 and pz < 125.0
		_append_tree_instance(loaded_species[sp_idx], px, h, pz, rng, 0.95, need_col)
		placed_positions.push_back(Vector2(px, pz))

	# Embaralha deterministicamente cada espécie para que visible_instance_count no modo Baixa
	# reduza a densidade de forma uniforme pelo mapa todo (e desabilite exatamente os colisores ocultos).
	var body := StaticBody3D.new()
	body.name = "TreeTrunkColliders"
	var trunk_shape := CylinderShape3D.new()
	trunk_shape.radius = 0.35
	trunk_shape.height = 3.2
	_tree_species_mmis.clear()
	_tree_collider_entries.clear()

	var total_trees := 0
	for sp_idx in range(loaded_species.size()):
		var sp: Dictionary = loaded_species[sp_idx]
		var items: Array[Dictionary] = sp["items"]
		if items.is_empty():
			continue
		# Fisher-Yates determinístico
		for k in range(items.size() - 1, 0, -1):
			var j := rng.randi_range(0, k)
			var tmp: Dictionary = items[k]
			items[k] = items[j]
			items[j] = tmp

		var xforms: Array[Transform3D] = []
		xforms.resize(items.size())
		var mmi_species_idx := _tree_species_mmis.size()
		for idx in range(items.size()):
			var it: Dictionary = items[idx]
			xforms[idx] = it["xform"] as Transform3D
			if bool(it["has_col"]):
				var col := CollisionShape3D.new()
				col.shape = trunk_shape
				col.position = (it["pos"] as Vector3) + Vector3(0.0, 1.5, 0.0)
				body.add_child(col)
				_tree_collider_entries.push_back({
					"shape": col,
					"species_idx": mmi_species_idx,
					"inst_idx": idx,
				})

		total_trees += xforms.size()
		var tree_mmi := _add_multimesh_child("Trees_" + str(sp["name"]), sp["mesh"], xforms, 260.0, not _is_mobile)
		_tree_species_mmis.push_back(tree_mmi)

	if not _tree_collider_entries.is_empty():
		add_child(body)
	else:
		body.queue_free()
	print("Galego's Farm: %d árvores 3D instanciadas (%d colisores de tronco)." % [total_trees, _tree_collider_entries.size()])


func _append_tree_instance(
	sp: Dictionary,
	px: float,
	h: float,
	pz: float,
	rng: RandomNumberGenerator,
	size_mult: float,
	has_collider: bool
) -> void:
	var s := rng.randf_range(sp["scale_min"], sp["scale_max"]) * size_mult
	var sy := s * rng.randf_range(0.92, 1.12)
	var yaw := rng.randf_range(0.0, TAU)
	var tilt_x := rng.randf_range(-0.045, 0.045)
	var tilt_z := rng.randf_range(-0.045, 0.045)
	var world_basis := Basis.from_euler(Vector3(tilt_x, yaw, tilt_z)).scaled(Vector3(s, sy, s))
	var world_xf := Transform3D(world_basis, Vector3(px, h - 0.20, pz))
	var local_xf: Transform3D = sp["local_xform"]
	(sp["items"] as Array[Dictionary]).push_back({
		"xform": world_xf * local_xf,
		"has_col": has_collider,
		"pos": Vector3(px, h, pz),
	})


func _too_close_to_tree(px: float, pz: float, placed: Array[Vector2], min_dist: float) -> bool:
	var min_sq := min_dist * min_dist
	for p in placed:
		var dx := px - p.x
		var dz := pz - p.y
		if dx * dx + dz * dz < min_sq:
			return true
	return false


func _prepare_tree_mesh(src_mesh: Mesh) -> Mesh:
	if src_mesh == null:
		return null
	var mesh := src_mesh.duplicate(false) as Mesh
	var bark_tex := ResourceLoader.load(BARK_TEX) as Texture2D
	for surf_i in range(mesh.get_surface_count()):
		var orig_mat := mesh.surface_get_material(surf_i)
		var mat_name := orig_mat.resource_name.to_lower() if orig_mat != null else ""
		var mat := StandardMaterial3D.new()
		mat.metallic = 0.0
		if mat_name.contains("wood") or surf_i == 0:
			if bark_tex != null:
				mat.albedo_texture = bark_tex
				mat.albedo_color = Color(0.78, 0.68, 0.56)
			else:
				mat.albedo_color = Color(0.32, 0.22, 0.14)
			mat.roughness = 0.94
		elif mat_name.contains("dark"):
			mat.albedo_color = Color(0.14, 0.30, 0.11)
			mat.roughness = 0.88
			mat.backlight_enabled = true
			mat.backlight = Color(0.18, 0.28, 0.10)
		else:
			mat.albedo_color = Color(0.21, 0.42, 0.14)
			mat.roughness = 0.84
			mat.backlight_enabled = true
			mat.backlight = Color(0.24, 0.35, 0.12)
		mesh.surface_set_material(surf_i, mat)
	return mesh


func _sanitize_mesh_normals(src_mesh: Mesh) -> Mesh:
	if src_mesh == null:
		return null
	var mesh := src_mesh.duplicate(false) as Mesh
	for i in range(mesh.get_surface_count()):
		var mat := mesh.surface_get_material(i)
		if mat is StandardMaterial3D and (mat as StandardMaterial3D).normal_enabled:
			var dup := mat.duplicate(false) as StandardMaterial3D
			dup.normal_enabled = false
			mesh.surface_set_material(i, dup)
	return mesh


func _extract_mesh_and_transform(scene_path: String) -> Dictionary:
	var packed := ResourceLoader.load(scene_path) as PackedScene
	if packed == null:
		return {}
	var root := packed.instantiate()
	var result := _find_first_mesh_with_transform(root, Transform3D.IDENTITY)
	root.queue_free()
	return result


func _find_first_mesh_with_transform(node: Node, parent_xf: Transform3D) -> Dictionary:
	var cur_xf := parent_xf
	if node is Node3D:
		cur_xf = parent_xf * (node as Node3D).transform
	if node is MeshInstance3D and (node as MeshInstance3D).mesh != null:
		return {"mesh": (node as MeshInstance3D).mesh, "transform": cur_xf}
	for child in node.get_children():
		var found := _find_first_mesh_with_transform(child, cur_xf)
		if not found.is_empty():
			return found
	return {}


func _add_multimesh_child(
	node_name: String,
	mesh: Mesh,
	xforms: Array[Transform3D],
	vis_range_end: float = 0.0,
	enable_shadows: bool = false
) -> MultiMeshInstance3D:
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = mesh
	mm.instance_count = xforms.size()
	for i in range(xforms.size()):
		mm.set_instance_transform(i, xforms[i])

	var mmi := MultiMeshInstance3D.new()
	mmi.name = node_name
	mmi.multimesh = mm
	if not enable_shadows:
		mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	else:
		mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	if vis_range_end > 0.0:
		mmi.visibility_range_end = vis_range_end
		mmi.visibility_range_end_margin = 18.0
		mmi.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
	add_child(mmi)
	return mmi


func _setup_placeholder_textures() -> void:
	var grass_grad := Gradient.new()
	grass_grad.set_color(0, Color(0.16, 0.30, 0.11))
	grass_grad.set_color(1, Color(0.24, 0.42, 0.16))
	var grass_asset := await _make_placeholder_asset("Grass (Placeholder)", grass_grad, 0.04)

	var rock_grad := Gradient.new()
	rock_grad.set_color(0, Color(0.25, 0.23, 0.21))
	rock_grad.set_color(1, Color(0.38, 0.35, 0.32))
	var rock_asset := await _make_placeholder_asset("Rock (Placeholder)", rock_grad, 0.03)

	assets.set_texture_asset(0, grass_asset)
	assets.set_texture_asset(1, rock_asset)


func _make_placeholder_asset(asset_name: String, gradient: Gradient, uv_scale: float) -> Terrain3DTextureAsset:
	var fnl := FastNoiseLite.new()
	fnl.frequency = 0.015

	var alb_tex := NoiseTexture2D.new()
	alb_tex.width = 256
	alb_tex.height = 256
	alb_tex.seamless = true
	alb_tex.noise = fnl
	alb_tex.color_ramp = gradient
	await alb_tex.changed
	var alb_img: Image = alb_tex.get_image()
	if alb_img.get_format() != Image.FORMAT_RGBA8:
		alb_img.convert(Image.FORMAT_RGBA8)
	alb_img.generate_mipmaps()

	var nrm_tex := NoiseTexture2D.new()
	nrm_tex.width = 256
	nrm_tex.height = 256
	nrm_tex.as_normal_map = true
	nrm_tex.seamless = true
	nrm_tex.noise = fnl
	await nrm_tex.changed
	var nrm_img: Image = nrm_tex.get_image()
	if nrm_img.get_format() != Image.FORMAT_RGBA8:
		nrm_img.convert(Image.FORMAT_RGBA8)
	nrm_img.generate_mipmaps()

	var asset := Terrain3DTextureAsset.new()
	asset.name = asset_name
	asset.albedo_texture = ImageTexture.create_from_image(alb_img)
	asset.normal_texture = ImageTexture.create_from_image(nrm_img)
	asset.uv_scale = uv_scale
	return asset
