extends Terrain3D
## Configura o terreno da Etapa 1 (Galego's Farm):
## - Importa heightmap_512.r16 (platô da fazenda, traçado da rodovia e leito do rio)
## - Gera color map leve para demarcar rodovia, leito do rio e platô
## - Cria plano de água do rio (y = 3.2 m) compatível com GL Compatibility / WebGL2
## - Habilita colisão dinâmica e instancia vegetação leve fora das áreas demarcadas.

const HEIGHTMAP_R16 := "res://terrain/heightmap_512.r16"
const HEIGHTMAP_SIZE := Vector2i(512, 512)
const HEIGHTMAP_RANGE := Vector2(0.0, 90.0)
const WATER_LEVEL := 3.2
const LIGHTWEIGHT_SHADER_PATH := "res://assets/shaders/terrain_lightweight.gdshader"

const BUILDING_CLEAR_ZONES: Array = [
	[Vector2(-53.0, -156.0), 27.0],  # Galego's Farm
	[Vector2(20.0, -142.0), 14.0],   # Capela
	[Vector2(38.0, -118.0), 13.0],   # Casa próxima 1
	[Vector2(52.0, -42.0), 14.0],    # Casa próxima 2
	[Vector2(135.0, 130.0), 13.0],   # Casa distante 1
	[Vector2(-140.0, 125.0), 13.0],  # Casa distante 2
	[Vector2(140.0, -125.0), 13.0],  # Casa distante 3
	[Vector2(-155.0, 15.0), 13.0],   # Casa distante 4
]

const GRASS_BLADE_TEX := "res://assets/textures/foliage/grass_blades_albedo.png"
const LEAF_CLUSTER_TEX := "res://assets/textures/foliage/leaf_cluster_albedo.png"
const BARK_TEX := "res://assets/textures/foliage/bark_albedo.png"
const BERMUDA_GLTF := "res://assets/models/grass_bermuda_01/grass_bermuda_01_1k.gltf"
const FERN_GLTF := "res://assets/models/fern_02/fern_02_1k.gltf"


func _ready() -> void:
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

	if assets != null and assets.get_texture_count() == 0:
		await _setup_placeholder_textures()

	_setup_grass_cards()
	_setup_gltf_foliage()
	_setup_realistic_trees()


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

			# Platô da Galego's Farm em (-53, -156)
			var farm_dist := Vector2(wx + 53.0, wz + 156.0).length()
			if farm_dist < 28.0:
				var t := clampf((farm_dist - 20.0) / 8.0, 0.0, 1.0)
				c = farm_tint.lerp(c, t)

			# Estrada de terra da porteira (-53, -134) até a rodovia (-53, -23.14)
			if wz >= -135.0 and wz <= -22.0:
				var dirt_dist := absf(wx + 53.0)
				if dirt_dist < 8.5:
					var t := clampf((dirt_dist - 3.8) / 4.7, 0.0, 1.0)
					c = shoulder_tint.lerp(c, t)

			# Estradinha da Casa Próxima 1 (38, -108) até a rodovia (38, -10.6)
			if wz >= -109.0 and wz <= -10.0:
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
				if b_dist < 13.0:
					var t := clampf((b_dist - 8.0) / 5.0, 0.0, 1.0)
					c = farm_tint.lerp(c, t)

			# Traçado da Rodovia
			var road_dist := absf(wz - _road_center_z(wx))
			if road_dist < 10.5:
				if road_dist < 5.2:
					c = road_tint
				else:
					var t := clampf((road_dist - 5.2) / 5.3, 0.0, 1.0)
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
	mat.albedo_color = Color(0.11, 0.33, 0.38, 0.76)
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.roughness = 0.14
	mat.metallic = 0.08
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED

	var water := MeshInstance3D.new()
	water.name = "RiverWater"
	water.mesh = plane
	water.material_override = mat
	water.position = Vector3(0.0, WATER_LEVEL, 0.0)
	water.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(water)


func _road_center_z(wx: float) -> float:
	return -16.0 + 10.0 * sin(wx * 0.015)


func _river_center_z(wx: float) -> float:
	return 68.0 + 18.0 * sin(wx * 0.022 + 0.6)


func _is_cleared_zone(wx: float, wz: float, margin: float = 0.0) -> bool:
	for zone in BUILDING_CLEAR_ZONES:
		var z_pos: Vector2 = zone[0]
		var z_radius: float = zone[1]
		if Vector2(wx - z_pos.x, wz - z_pos.y).length() < (z_radius + margin):
			return true
	if wz >= -136.0 and wz <= -22.0 and absf(wx + 53.0) < (6.5 + margin):
		return true
	if wz >= -110.0 and wz <= -10.0 and absf(wx - 38.0) < (5.5 + margin):
		return true
	if absf(wz - _road_center_z(wx)) < (11.0 + margin):
		return true
	if absf(wz - _river_center_z(wx)) < (19.0 + margin):
		return true
	return false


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
		grass_ma.lod0_range = 96.0
		grass_ma.density = 10.0
		assets.set_mesh_asset(0, grass_ma)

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
	var half_extent: float = 135.0
	var step: float = 6.0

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

	var bermuda_mesh := _extract_mesh_from_scene(BERMUDA_GLTF)
	if bermuda_mesh != null:
		var rng := RandomNumberGenerator.new()
		rng.seed = 2026
		var xforms: Array[Transform3D] = []
		for _i in range(140):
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
			xforms.push_back(Transform3D(Basis(Vector3.UP, yaw).scaled(Vector3(s, s, s)), Vector3(px, h, pz)))
		if not xforms.is_empty():
			_add_multimesh_child("BermudaGrassTufts", bermuda_mesh, xforms, 75.0, false)

	var fern_mesh := _extract_mesh_from_scene(FERN_GLTF)
	if fern_mesh != null:
		var rng_f := RandomNumberGenerator.new()
		rng_f.seed = 777
		var fern_xforms: Array[Transform3D] = []
		for _i in range(95):
			var px := rng_f.randf_range(-175.0, 175.0)
			var pz := rng_f.randf_range(-175.0, 175.0)
			if _is_cleared_zone(px, pz, 3.0):
				continue
			var pos := Vector3(px, 0.0, pz)
			var h: float = data.get_height(pos)
			if is_nan(h) or h <= WATER_LEVEL + 0.8 or h > 26.0:
				continue
			var n: Vector3 = data.get_normal(pos)
			if n.y < 0.84:
				continue
			var s := rng_f.randf_range(1.1, 1.8)
			var yaw := rng_f.randf_range(0.0, TAU)
			fern_xforms.push_back(Transform3D(Basis(Vector3.UP, yaw).scaled(Vector3(s, s, s)), Vector3(px, h, pz)))
		if not fern_xforms.is_empty():
			_add_multimesh_child("ForestFerns", fern_mesh, fern_xforms, 95.0, false)


func _setup_realistic_trees() -> void:
	if data == null:
		return

	var rng := RandomNumberGenerator.new()
	rng.seed = 1337
	var tree_xforms: Array[Transform3D] = []

	for _i in range(260):
		var px := rng.randf_range(-210.0, 210.0)
		var pz := rng.randf_range(-210.0, 210.0)
		if _is_cleared_zone(px, pz, 6.0):
			continue
		var pos := Vector3(px, 0.0, pz)
		var h: float = data.get_height(pos)
		if is_nan(h) or h <= WATER_LEVEL + 1.0 or h > 30.0:
			continue
		var n: Vector3 = data.get_normal(pos)
		if n.y < 0.80:
			continue

		var scale_f := rng.randf_range(0.85, 1.50)
		var yaw := rng.randf_range(0.0, TAU)
		var tilt_x := rng.randf_range(-0.04, 0.04)
		var tilt_z := rng.randf_range(-0.04, 0.04)
		var tree_basis := Basis.from_euler(Vector3(tilt_x, yaw, tilt_z)).scaled(Vector3(scale_f, scale_f, scale_f))
		tree_xforms.push_back(Transform3D(tree_basis, Vector3(px, h - 0.15, pz)))

	if tree_xforms.is_empty():
		return

	var trunk_mesh := _build_tree_trunk_mesh()
	var canopy_mesh := _build_tree_canopy_mesh()
	_add_multimesh_child("TreeTrunks", trunk_mesh, tree_xforms, 260.0, true)
	_add_multimesh_child("TreeCanopies", canopy_mesh, tree_xforms, 260.0, false)


func _build_tree_trunk_mesh() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)

	_append_cylinder(st, Vector3(0.0, 0.0, 0.0), Vector3(0.0, 4.4, 0.0), 0.34, 0.16, 8)
	var branches := [
		[Vector3(0.0, 2.9, 0.0), Vector3(1.5, 4.7, 0.8), 0.14, 0.05],
		[Vector3(0.0, 3.2, 0.0), Vector3(-1.4, 5.0, 0.9), 0.13, 0.05],
		[Vector3(0.0, 3.1, 0.0), Vector3(0.6, 4.9, -1.5), 0.13, 0.05],
		[Vector3(0.0, 3.4, 0.0), Vector3(-0.9, 5.2, -1.1), 0.12, 0.04],
	]
	for b in branches:
		_append_cylinder(st, b[0], b[1], b[2], b[3], 6)

	st.generate_normals()
	var mesh := st.commit()
	var mat := StandardMaterial3D.new()
	var bark_tex := ResourceLoader.load(BARK_TEX) as Texture2D
	if bark_tex != null:
		mat.albedo_texture = bark_tex
		mat.uv1_scale = Vector3(2.0, 3.0, 1.0)
	else:
		mat.albedo_color = Color(0.28, 0.19, 0.12)
	mat.roughness = 0.95
	mesh.surface_set_material(0, mat)
	return mesh


func _append_cylinder(
	st: SurfaceTool,
	p0: Vector3,
	p1: Vector3,
	r0: float,
	r1: float,
	segments: int
) -> void:
	var axis := p1 - p0
	var dir := axis.normalized()
	var up := Vector3.FORWARD if abs(dir.dot(Vector3.UP)) > 0.95 else Vector3.UP
	var tangent := dir.cross(up).normalized()
	var bitangent := dir.cross(tangent).normalized()

	for i in range(segments):
		var a0 := (float(i) / segments) * TAU
		var a1 := (float(i + 1) / segments) * TAU
		var n0 := tangent * cos(a0) + bitangent * sin(a0)
		var n1 := tangent * cos(a1) + bitangent * sin(a1)

		var b0 := p0 + n0 * r0
		var b1 := p0 + n1 * r0
		var t0 := p1 + n0 * r1
		var t1 := p1 + n1 * r1

		var u0 := float(i) / segments
		var u1 := float(i + 1) / segments

		st.set_uv(Vector2(u0, 0.0)); st.add_vertex(b0)
		st.set_uv(Vector2(u0, 1.0)); st.add_vertex(t0)
		st.set_uv(Vector2(u1, 1.0)); st.add_vertex(t1)

		st.set_uv(Vector2(u0, 0.0)); st.add_vertex(b0)
		st.set_uv(Vector2(u1, 1.0)); st.add_vertex(t1)
		st.set_uv(Vector2(u1, 0.0)); st.add_vertex(b1)


func _build_tree_canopy_mesh() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var rng := RandomNumberGenerator.new()
	rng.seed = 909

	var clusters := [
		Vector3(0.0, 5.6, 0.0),
		Vector3(1.4, 4.7, 0.7),
		Vector3(-1.3, 4.9, 0.8),
		Vector3(0.5, 4.8, -1.4),
		Vector3(-0.9, 5.1, -1.0),
		Vector3(0.0, 4.3, 1.3),
	]
	for center in clusters:
		for _j in range(4):
			var rot := Basis.from_euler(Vector3(
				rng.randf_range(-0.9, 0.9),
				rng.randf_range(0.0, TAU),
				rng.randf_range(-0.7, 0.7)
			))
			var half_s := rng.randf_range(1.3, 1.85)
			var offset := Vector3(
				rng.randf_range(-0.4, 0.4),
				rng.randf_range(-0.3, 0.4),
				rng.randf_range(-0.4, 0.4)
			)
			_append_quad(st, center + offset, rot, half_s)

	st.generate_normals()
	var mesh := st.commit()
	var mat := StandardMaterial3D.new()
	var leaf_tex := ResourceLoader.load(LEAF_CLUSTER_TEX) as Texture2D
	if leaf_tex != null:
		mat.albedo_texture = leaf_tex
	else:
		mat.albedo_color = Color(0.18, 0.36, 0.14)
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR
	mat.alpha_scissor_threshold = 0.45
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mat.roughness = 0.85
	mat.backlight_enabled = true
	mat.backlight = Color(0.28, 0.36, 0.15)
	mesh.surface_set_material(0, mat)
	return mesh


func _append_quad(st: SurfaceTool, center: Vector3, rot: Basis, half_size: float) -> void:
	var v0 := center + rot * Vector3(-half_size, -half_size, 0.0)
	var v1 := center + rot * Vector3(half_size, -half_size, 0.0)
	var v2 := center + rot * Vector3(half_size, half_size, 0.0)
	var v3 := center + rot * Vector3(-half_size, half_size, 0.0)

	st.set_uv(Vector2(0.0, 1.0)); st.add_vertex(v0)
	st.set_uv(Vector2(1.0, 1.0)); st.add_vertex(v1)
	st.set_uv(Vector2(1.0, 0.0)); st.add_vertex(v2)

	st.set_uv(Vector2(0.0, 1.0)); st.add_vertex(v0)
	st.set_uv(Vector2(1.0, 0.0)); st.add_vertex(v2)
	st.set_uv(Vector2(0.0, 0.0)); st.add_vertex(v3)


func _extract_mesh_from_scene(scene_path: String) -> Mesh:
	var packed := ResourceLoader.load(scene_path) as PackedScene
	if packed == null:
		return null
	var root := packed.instantiate()
	var found := _find_first_mesh(root)
	root.queue_free()
	return found


func _find_first_mesh(node: Node) -> Mesh:
	if node is MeshInstance3D and (node as MeshInstance3D).mesh != null:
		return (node as MeshInstance3D).mesh
	for child in node.get_children():
		var m := _find_first_mesh(child)
		if m != null:
			return m
	return null


func _add_multimesh_child(
	node_name: String,
	mesh: Mesh,
	xforms: Array[Transform3D],
	vis_range_end: float = 0.0,
	enable_shadows: bool = false
) -> void:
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
	if vis_range_end > 0.0:
		mmi.visibility_range_end = vis_range_end
		mmi.visibility_range_end_margin = 15.0
		mmi.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
	add_child(mmi)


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
