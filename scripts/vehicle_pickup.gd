class_name VehiclePickup
extends Interactable
## Ponto de pegar veículo (Bicicleta fora da Galego's Farm / Caiaque atrás da Galego's Farm).
## Ao interagir, o jogador entra em modo de preview para escolher onde spawnar o veículo.

const BIKE_SCENE_PATH := "res://assets/models/bicicleta/bicicleta.glb"
const KAYAK_SCENE_PATH := "res://assets/models/caiaque/caiaque.glb"
const PADDLE_SCENE_PATH := "res://assets/models/caiaque/remo.glb"

@export var vehicle_type: String = "bike" # "bike" ou "kayak"


func _ready() -> void:
	super._ready()
	max_distance = 3.5
	add_to_group("vehicle_pickup")
	_build_display_visual()


func can_interact(player: Node) -> bool:
	if player == null:
		return false
	if player.has_method("is_seated") and player.is_seated():
		return false
	if player.has_method("is_in_vehicle") and player.is_in_vehicle():
		return false
	if player.has_method("is_carrying_vehicle") and player.is_carrying_vehicle():
		return false
	return true


func get_action_text(_player: Node) -> String:
	return "Pegar bicicleta" if vehicle_type == "bike" else "Pegar caiaque"


func interact(player: Node, _net: NetworkManager) -> void:
	if player != null and player.has_method("start_carrying_vehicle"):
		player.start_carrying_vehicle(vehicle_type)


func _build_display_visual() -> void:
	if vehicle_type == "bike":
		var packed := ResourceLoader.load(BIKE_SCENE_PATH) as PackedScene
		if packed != null:
			var model := packed.instantiate() as Node3D
			model.name = "BikeDisplay"
			model.scale = Vector3(3.0, 3.0, 3.0)
			sanitize_vehicle_meshes(model, false)
			add_child(model)
		_add_label("Bicicleta", Vector3(0.0, 1.45, 0.0))
	else:
		var packed := ResourceLoader.load(KAYAK_SCENE_PATH) as PackedScene
		if packed != null:
			var model := packed.instantiate() as Node3D
			model.name = "KayakDisplay"
			model.scale = Vector3(2.7, 2.7, 2.7)
			model.position = Vector3(0.0, 0.16, 0.0)
			sanitize_vehicle_meshes(model, false)
			add_child(model)
		var p_packed := ResourceLoader.load(PADDLE_SCENE_PATH) as PackedScene
		if p_packed != null:
			var paddle := p_packed.instantiate() as Node3D
			paddle.name = "PaddleDisplay"
			paddle.scale = Vector3(2.8, 2.8, 2.8)
			paddle.position = Vector3(0.0, 0.42, 0.0)
			paddle.rotation_degrees = Vector3(0.0, 18.0, 0.0)
			sanitize_vehicle_meshes(paddle, false)
			add_child(paddle)
		_add_label("Caiaque", Vector3(0.0, 1.25, 0.0))


func _add_label(text_str: String, pos: Vector3) -> void:
	var lbl := Label3D.new()
	lbl.name = "PickupLabel"
	lbl.text = text_str
	lbl.position = pos
	lbl.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	lbl.font_size = 24
	lbl.outline_size = 8
	lbl.pixel_size = 0.004
	lbl.modulate = Color(0.84, 0.96, 1.0, 0.95)
	lbl.outline_modulate = Color(0.05, 0.08, 0.12, 0.92)
	lbl.visibility_range_end = 18.0
	lbl.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_DISABLED
	add_child(lbl)


static func sanitize_vehicle_meshes(node: Node, cast_shadows: bool) -> void:
	if node is GeometryInstance3D:
		var gi := node as GeometryInstance3D
		gi.cast_shadow = (
			GeometryInstance3D.SHADOW_CASTING_SETTING_ON
			if cast_shadows
			else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		)
		gi.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_DISABLED
	if node is MeshInstance3D:
		var mi := node as MeshInstance3D
		if mi.mesh != null:
			for i in range(mi.mesh.get_surface_count()):
				var mat := mi.get_active_material(i)
				if mat is StandardMaterial3D and (mat as StandardMaterial3D).normal_enabled:
					var dup := (mat as StandardMaterial3D).duplicate(false) as StandardMaterial3D
					dup.normal_enabled = false
					mi.set_surface_override_material(i, dup)
	for c in node.get_children():
		sanitize_vehicle_meshes(c, cast_shadows)
