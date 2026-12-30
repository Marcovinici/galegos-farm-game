class_name ShotgunPickup
extends Interactable
## Ponto de pegar a espingarda dentro da casa próxima à capela (CasaProxima1).
## Disponível para múltiplos jogadores na sala (e após morte/respawn).

const SHOTGUN_SCENE_PATH := "res://assets/models/espingarda/espingarda.glb"


func _ready() -> void:
	super._ready()
	if interact_id.is_empty():
		interact_id = "pickup_shotgun_capela"
	action_label = "Pegar espingarda"
	max_distance = 3.2
	add_to_group("shotgun_pickup")
	_build_visual()


func can_interact(player: Node) -> bool:
	if player == null:
		return false
	if player.has_method("has_shotgun_equipped") and player.has_shotgun_equipped():
		return false
	return true


func get_action_text(_player: Node) -> String:
	return "Pegar espingarda"


func interact(player: Node, net: NetworkManager) -> void:
	if player == null:
		return
	if player.has_method("equip_shotgun"):
		player.equip_shotgun(true)
	if net != null:
		net.notify_local_equipment(true)


func _build_visual() -> void:
	var packed := ResourceLoader.load(SHOTGUN_SCENE_PATH) as PackedScene
	if packed != null:
		var model := packed.instantiate() as Node3D
		model.name = "ShotgunDisplay"
		# Modelo nativo tem ~5.2m ao longo de +X; escala 0.20 = ~1.04m realista apoiada sobre a mesa
		model.scale = Vector3(0.20, 0.20, 0.20)
		model.position = Vector3(-0.12, 0.11, 0.0)
		model.rotation_degrees = Vector3(0.0, 12.0, 0.0)
		_disable_shadows_recursive(model)
		add_child(model)

	var lbl := Label3D.new()
	lbl.name = "PickupLabel"
	lbl.text = "Espingarda"
	lbl.position = Vector3(0.0, 0.56, 0.0)
	lbl.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	lbl.font_size = 24
	lbl.outline_size = 8
	lbl.pixel_size = 0.004
	lbl.modulate = Color(1.0, 0.92, 0.68, 0.95)
	lbl.outline_modulate = Color(0.08, 0.06, 0.04, 0.92)
	lbl.visibility_range_end = 14.0
	lbl.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_DISABLED
	add_child(lbl)


func _disable_shadows_recursive(node: Node) -> void:
	if node is GeometryInstance3D:
		(node as GeometryInstance3D).cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	for c in node.get_children():
		_disable_shadows_recursive(c)
