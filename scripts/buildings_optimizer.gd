extends Node3D
## Otimiza props, móveis e cercas das construções com perfil adaptativo Desktop vs. Mobile:
## - Desktop: maior alcance de visibilidade e sombras limpas nas estruturas principais
## - Mobile: alcance reduzido e sombras desativadas em props/cercas/móveis
## - Sanitiza normal_enabled nos materiais importados (.gltf) para evitar listras/artefatos
##   de normal map do Godot 4.8 em GL Compatibility (WebGL2), mantendo compartilhamento de materiais
## - Aplica variação simples de reboco na CasaProxima2.

const PROP_VISIBILITY_DESKTOP := 95.0
const PROP_VISIBILITY_MOBILE := 48.0
const ALT_PLASTER_MAT := "res://assets/materials/mat_reboco_bege.tres"

var _sanitized_mat_cache: Dictionary = {}


func _ready() -> void:
	var mobile := EnvironmentSkyLoader.is_mobile_profile()
	var prop_vis := PROP_VISIBILITY_MOBILE if mobile else PROP_VISIBILITY_DESKTOP

	for building in get_children():
		for child in building.get_children():
			if child.name == "Props" or child.name == "Fences":
				_optimize_prop_subtree(child, prop_vis, mobile, child.name == "Fences")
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

	# Registra objetos interativos da Subetapa 5A (bancos, churrasqueira e espingarda na casa da capela)
	WorldInteractions.setup_for_buildings(self)


func _configure_structure_shadows(node: Node) -> void:
	for child in node.get_children():
		if child is MeshInstance3D:
			var mi := child as MeshInstance3D
			# BoxMesh sólidos devem usar SHADOW_CASTING_SETTING_ON (back-face culling no shadow pass)
			# para evitar auto-sombreamento (shadow acne) em GL Compatibility.
			mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON


func _optimize_prop_subtree(node: Node, vis_end: float, mobile: bool, is_fence: bool) -> void:
	# Em GL Compatibility (WebGL2), sombras em móveis internos multi-malha (ex.: fogão com 19 sub-malhas)
	# multiplicam draw calls nos splits de sombra; mantemos sombras nas estruturas principais, árvores e placas.
	var disable_shadow := true
	if not mobile and not is_fence and (node.name.contains("PicnicTable") or node.name.contains("AltarTable")):
		disable_shadow = false
	_apply_prop_settings(node, vis_end, disable_shadow)


func _apply_prop_settings(node: Node, vis_end: float, disable_shadow: bool) -> void:
	if node is GeometryInstance3D:
		var gi := node as GeometryInstance3D
		if disable_shadow:
			gi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		else:
			gi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		gi.visibility_range_end = vis_end
		gi.visibility_range_end_margin = 10.0
		gi.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
	if node is MeshInstance3D:
		_sanitize_gl_compat_materials(node as MeshInstance3D)
	for child in node.get_children():
		_apply_prop_settings(child, vis_end, disable_shadow)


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
