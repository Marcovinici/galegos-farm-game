extends Node3D
## Otimiza props e cercas das construções para WebGL2/Mobile:
## - Desativa sombras em props pequenos e cercas
## - Aplica visibility_range_end para reduzir draw calls à distância
## - Aplica variação simples de reboco na CasaProxima2.

const PROP_VISIBILITY_END := 85.0
const ALT_PLASTER_MAT := "res://assets/materials/mat_reboco_bege.tres"


func _ready() -> void:
	for building in get_children():
		for child in building.get_children():
			if child.name == "Props" or child.name == "Fences":
				_optimize_prop_subtree(child)

	var casa2 := get_node_or_null("CasaProxima2/Structure")
	if casa2 != null:
		var alt_mat := ResourceLoader.load(ALT_PLASTER_MAT) as Material
		if alt_mat != null:
			for part_name in ["WallBack", "WallLeft", "WallRight", "WallFrontL", "WallFrontR", "DoorLintel"]:
				var mesh_node := casa2.get_node_or_null(part_name) as MeshInstance3D
				if mesh_node != null:
					mesh_node.material_override = alt_mat


func _optimize_prop_subtree(node: Node) -> void:
	if node is GeometryInstance3D:
		var gi := node as GeometryInstance3D
		gi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		gi.visibility_range_end = PROP_VISIBILITY_END
		gi.visibility_range_end_margin = 10.0
		gi.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
	for child in node.get_children():
		_optimize_prop_subtree(child)
