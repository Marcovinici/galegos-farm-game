extends Node3D
## Otimiza props, móveis e cercas das construções com adaptação dinâmica de qualidade ("low" / "normal"):
## - Normal: maior alcance de visibilidade e sombras limpas nas estruturas principais
## - Baixa: alcance reduzido (~35m) e sombras desativadas em props/cercas/móveis
## - Sanitiza normal_enabled nos materiais importados (.gltf) para evitar listras/artefatos
##   de normal map do Godot 4.8 em GL Compatibility (WebGL2), mantendo compartilhamento de materiais
## - Aplica variação simples de reboco na CasaProxima2.

const PROP_VISIBILITY_NORMAL := 95.0
const PROP_VISIBILITY_LOW := 35.0
const ALT_PLASTER_MAT := "res://assets/materials/mat_reboco_bege.tres"

var _sanitized_mat_cache: Dictionary = {}
var _tracked_props: Array[Dictionary] = []


func _ready() -> void:
	add_to_group("quality_responsive")
	_tracked_props.clear()

	for building in get_children():
		for child in building.get_children():
			if child.name == "Props" or child.name == "Fences":
				_collect_and_sanitize_props(child, child.name == "Fences")
			elif child.name == "Structure":
				_configure_structure_shadows(child)

	var casa2 := get_node_or_null("CasaProxima2/Structure")
	if casa2 != null:
		var alt_mat := ResourceLoader.load(ALT_PLASTER_MAT) as Material
		if alt_mat != null:
			for child in casa2.get_children():
				if child is MeshInstance3D:
					var n := child.name
					if n.begins_with("Wall") or n.begins_with("Win") or n.begins_with("Door") or n.begins_with("Inner") or n.begins_with("PorchParapet"):
						(child as MeshInstance3D).material_override = alt_mat

	apply_quality_mode(EnvironmentSkyLoader.get_quality_mode())

	# Registra objetos interativos da Subetapa 5A (bancos, churrasqueira e espingarda na casa da capela)
	WorldInteractions.setup_for_buildings(self)


func apply_quality_mode(mode: String) -> void:
	var low := (mode == EnvironmentSkyLoader.QUALITY_LOW)
	var mobile := EnvironmentSkyLoader.is_mobile_profile()
	var vis_end := PROP_VISIBILITY_LOW if low else PROP_VISIBILITY_NORMAL
	var vis_margin := 6.0 if low else 10.0

	for entry in _tracked_props:
		var gi: GeometryInstance3D = entry["node"] as GeometryInstance3D
		if gi == null or not is_instance_valid(gi):
			continue
		var allow_shadow: bool = bool(entry["allow_shadow"]) and not low and not mobile
		gi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if allow_shadow else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		gi.visibility_range_end = vis_end
		gi.visibility_range_end_margin = vis_margin
		gi.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF


func _configure_structure_shadows(node: Node) -> void:
	for child in node.get_children():
		if child is MeshInstance3D:
			var mi := child as MeshInstance3D
			# BoxMesh sólidos devem usar SHADOW_CASTING_SETTING_ON (back-face culling no shadow pass)
			# para evitar auto-sombreamento (shadow acne) em GL Compatibility.
			mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON


func _collect_and_sanitize_props(node: Node, is_fence: bool) -> void:
	var allow_shadow := (not is_fence) and (node.name.contains("PicnicTable") or node.name.contains("AltarTable"))
	_register_prop_subtree(node, allow_shadow)


func _register_prop_subtree(node: Node, allow_shadow: bool) -> void:
	var node_allow_shadow := allow_shadow or node.name.contains("PicnicTable") or node.name.contains("AltarTable")
	if node is GeometryInstance3D:
		_tracked_props.push_back({
			"node": node as GeometryInstance3D,
			"allow_shadow": node_allow_shadow,
		})
	if node is MeshInstance3D:
		_sanitize_gl_compat_materials(node as MeshInstance3D)
	for child in node.get_children():
		_register_prop_subtree(child, node_allow_shadow)


func _sanitize_gl_compat_materials(mi: MeshInstance3D) -> void:
	if mi.material_override is StandardMaterial3D:
		var m := mi.material_override as StandardMaterial3D
		if m.normal_enabled:
			mi.material_override = _get_sanitized_material(m)
	if mi.mesh == null:
		return
	var surf_count := mi.mesh.get_surface_count()
	for i in range(surf_count):
		var mat := mi.get_active_material(i)
		if mat is StandardMaterial3D and (mat as StandardMaterial3D).normal_enabled:
			mi.set_surface_override_material(i, _get_sanitized_material(mat as StandardMaterial3D))


func _get_sanitized_material(src: StandardMaterial3D) -> StandardMaterial3D:
	var key := src.get_instance_id()
	if _sanitized_mat_cache.has(key):
		return _sanitized_mat_cache[key]
	var dup := src.duplicate(false) as StandardMaterial3D
	dup.normal_enabled = false
	_sanitized_mat_cache[key] = dup
	return dup
