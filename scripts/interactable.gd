class_name Interactable
extends Area3D
## Base para todos os objetos interativos do cenário (bancos, churrasqueira, espingarda e futuros veículos).
## Opera em Layer 7 (bit 64), separado da física de movimento (Layer 1) e das hitboxes (Layer 8).

const INTERACTABLE_COLLISION_LAYER := 64

@export var interact_id: String = ""
@export var action_label: String = "Interagir"
@export var max_distance: float = 3.2


func _ready() -> void:
	collision_layer = INTERACTABLE_COLLISION_LAYER
	collision_mask = 0
	monitoring = false
	monitorable = true
	add_to_group("interactable")


func can_interact(_player: Node) -> bool:
	return true


func get_action_text(_player: Node) -> String:
	return action_label


func interact(_player: Node, _net: NetworkManager) -> void:
	pass
